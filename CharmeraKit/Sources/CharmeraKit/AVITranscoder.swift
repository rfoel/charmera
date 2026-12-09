import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Converte o AVI da câmera (Motion JPEG + PCM) em um `.mov` (HEVC + AAC) que o Fotos aceita.
public enum AVITranscoder {
    public struct Failure: LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }

    public static func transcode(
        from source: URL,
        to destination: URL,
        creationDate: Date? = nil
    ) async throws {
        let avi = try AVIFile(url: source)
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }

        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        do {
            try await write(avi, from: handle, with: writer, creationDate: creationDate)
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func write(
        _ avi: AVIFile,
        from handle: FileHandle,
        with writer: AVAssetWriter,
        creationDate: Date?
    ) async throws {
        if let creationDate {
            let item = AVMutableMetadataItem()
            item.keySpace = .common
            item.key = AVMetadataKey.commonKeyCreationDate as NSString
            item.value = ISO8601DateFormatter().string(from: creationDate) as NSString
            writer.metadata = [item]
        }

        // Vídeo: HEVC, com H.264 de reserva.
        let framesPerSecond = Double(avi.frameRate) / Double(avi.frameScale)
        let pixelsPerSecond = Double(avi.width * avi.height) * framesPerSecond
        func videoSettings(_ codec: AVVideoCodecType, bitsPerPixel: Double) -> [String: Any] {
            [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: avi.width,
                AVVideoHeightKey: avi.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: Int(pixelsPerSecond * bitsPerPixel),
                ],
            ]
        }
        var settings = videoSettings(.hevc, bitsPerPixel: 0.17)
        if !writer.canApply(outputSettings: settings, forMediaType: .video) {
            settings = videoSettings(.h264, bitsPerPixel: 0.25)
        }
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw Failure(message: "Este aparelho não consegue codificar vídeo de \(avi.width)×\(avi.height).")
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: avi.width,
                kCVPixelBufferHeightKey as String: avi.height,
            ]
        )
        writer.add(videoInput)

        // Áudio: só PCM de 16 bits. Qualquer outro formato fica de fora e o vídeo sai mudo.
        var audioInput: AVAssetWriterInput?
        var audioDescription: CMAudioFormatDescription?
        if let audio = avi.audio, audio.isPCM16 {
            var format = AudioStreamBasicDescription(
                mSampleRate: Float64(audio.sampleRate),
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                mBytesPerPacket: UInt32(audio.blockAlign),
                mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(audio.blockAlign),
                mChannelsPerFrame: UInt32(audio.channels),
                mBitsPerChannel: 16,
                mReserved: 0
            )
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault, asbd: &format, layoutSize: 0, layout: nil,
                magicCookieSize: 0, magicCookie: nil, extensions: nil,
                formatDescriptionOut: &audioDescription
            )
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: audio.sampleRate,
                AVNumberOfChannelsKey: audio.channels,
            ]
            if let audioDescription, writer.canApply(outputSettings: audioSettings, forMediaType: .audio) {
                let input = AVAssetWriterInput(
                    mediaType: .audio, outputSettings: audioSettings, sourceFormatHint: audioDescription
                )
                writer.add(input)
                audioInput = input
            }
        }

        var videoSteps: [(chunk: AVIFile.Chunk, time: CMTime)] = []
        var audioSteps: [(chunk: AVIFile.Chunk, time: CMTime)] = []
        var frameIndex: Int64 = 0
        var sampleOffset: Int64 = 0
        let blockAlign = avi.audio?.blockAlign ?? 1
        for chunk in avi.chunks {
            switch chunk.kind {
            case .video:
                // Quadro vazio: a câmera pulou um quadro e o anterior fica na tela.
                if chunk.size > 0 {
                    let time = CMTime(value: frameIndex * Int64(avi.frameScale), timescale: avi.frameRate)
                    videoSteps.append((chunk, time))
                }
                frameIndex += 1
            case .audio:
                guard audioInput != nil, let audio = avi.audio, chunk.size >= blockAlign else { continue }
                audioSteps.append((chunk, CMTime(value: sampleOffset, timescale: Int32(audio.sampleRate))))
                sampleOffset += Int64(chunk.size / blockAlign)
            }
        }

        guard writer.startWriting() else {
            throw writer.error ?? Failure(message: "Não foi possível iniciar a conversão do vídeo.")
        }
        writer.startSession(atSourceTime: .zero)
        let frameSize = CGSize(width: avi.width, height: avi.height)

        // Cada trilha recebe dados quando o gravador pede. Ele segura a trilha que está adiantada
        // até a outra alcançar; esperar por uma trilha só, na ordem do arquivo, trava as duas.
        var nextVideo = 0
        var nextAudio = 0
        var videoFinished = false
        var audioFinished = audioInput == nil
        var lastProgress = ContinuousClock.now
        while !(videoFinished && audioFinished) {
            try Task.checkCancellation()
            guard writer.status == .writing else {
                throw writer.error ?? Failure(message: "A conversão do vídeo foi interrompida.")
            }
            var progressed = false

            if !videoFinished, videoInput.isReadyForMoreMediaData {
                if nextVideo < videoSteps.count {
                    let step = videoSteps[nextVideo]
                    let data = try AVIFile.read(step.chunk, from: handle)
                    guard let pool = adaptor.pixelBufferPool,
                          let buffer = makePixelBuffer(fromJPEG: data, size: frameSize, pool: pool) else {
                        throw Failure(message: "Um quadro do vídeo está corrompido.")
                    }
                    guard adaptor.append(buffer, withPresentationTime: step.time) else {
                        throw writer.error ?? Failure(message: "Falha ao gravar um quadro do vídeo.")
                    }
                    nextVideo += 1
                } else {
                    videoInput.markAsFinished()
                    videoFinished = true
                }
                progressed = true
            }

            if !audioFinished, let audioInput, let audioDescription, audioInput.isReadyForMoreMediaData {
                if nextAudio < audioSteps.count {
                    let step = audioSteps[nextAudio]
                    let data = try AVIFile.read(step.chunk, from: handle)
                    guard let buffer = makeAudioBuffer(
                        data, format: audioDescription, blockAlign: blockAlign, time: step.time
                    ), audioInput.append(buffer) else {
                        throw writer.error ?? Failure(message: "Falha ao gravar o áudio do vídeo.")
                    }
                    nextAudio += 1
                } else {
                    audioInput.markAsFinished()
                    audioFinished = true
                }
                progressed = true
            }

            if progressed {
                lastProgress = .now
            } else {
                guard ContinuousClock.now - lastProgress < .seconds(30) else {
                    throw Failure(message: "A conversão do vídeo travou.")
                }
                try await Task.sleep(for: .milliseconds(2))
            }
        }

        writer.endSession(
            atSourceTime: CMTime(value: frameIndex * Int64(avi.frameScale), timescale: avi.frameRate)
        )
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? Failure(message: "A conversão do vídeo não terminou.")
        }
    }

    private static func makePixelBuffer(
        fromJPEG data: Data,
        size: CGSize,
        pool: CVPixelBufferPool
    ) -> CVPixelBuffer? {
        guard let source = CGImageSourceCreateWithData(JPEGTools.ensuringHuffmanTables(data) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var created: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &created)
        guard let buffer = created else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return buffer
    }

    private static func makeAudioBuffer(
        _ data: Data,
        format: CMAudioFormatDescription,
        blockAlign: Int,
        time: CMTime
    ) -> CMSampleBuffer? {
        let frames = data.count / blockAlign
        let length = frames * blockAlign
        var created: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &created
        )
        guard let block = created else { return nil }
        let copied = data.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(
                with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length
            )
        }
        guard copied == kCMBlockBufferNoErr else { return nil }

        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: frames, presentationTimeStamp: time, packetDescriptions: nil,
            sampleBufferOut: &sample
        )
        return sample
    }
}
