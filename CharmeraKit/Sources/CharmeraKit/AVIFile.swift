import Foundation

/// Index of an AVI file: its format and where each video frame and audio block sits.
///
/// iOS can't read AVI, so the app parses the container itself. The reader is tolerant on
/// purpose: the camera pads the end of the file with zeros and may leave the header sizes
/// open if a recording is cut short.
public struct AVIFile: Sendable {
    public enum ChunkKind: Sendable {
        case video
        case audio
    }

    public struct Chunk: Sendable {
        public let kind: ChunkKind
        public let offset: UInt64
        public let size: Int
    }

    public struct AudioFormat: Sendable, Equatable {
        public let formatTag: Int
        public let channels: Int
        public let sampleRate: Int
        public let bitsPerSample: Int
        public let blockAlign: Int

        /// 16-bit PCM, the only audio format the transcoder accepts.
        public var isPCM16: Bool {
            formatTag == 1 && bitsPerSample == 16 && (1...2).contains(channels)
                && sampleRate > 0 && blockAlign == channels * 2
        }
    }

    public enum ParseError: LocalizedError {
        case notAVI
        case noVideo

        public var errorDescription: String? {
            switch self {
            case .notAVI: "The file isn't a valid AVI."
            case .noVideo: "The file has no video frames."
            }
        }
    }

    public let width: Int
    public let height: Int
    /// Each frame lasts `frameScale / frameRate` seconds.
    public let frameScale: Int32
    public let frameRate: Int32
    public let audio: AudioFormat?
    /// Video frames and audio blocks, in file order.
    public let chunks: [Chunk]

    public var videoFrameCount: Int {
        chunks.count { $0.kind == .video }
    }

    public var duration: TimeInterval {
        Double(videoFrameCount) * Double(frameScale) / Double(frameRate)
    }

    public init(url: URL) throws {
        let reader = try FileReader(url: url)
        defer { reader.close() }

        guard reader.size >= 12 else { throw ParseError.notAVI }
        let riff = try reader.read(at: 0, count: 12)
        guard riff.fourCC(at: 0) == "RIFF", riff.fourCC(at: 8) == "AVI " else { throw ParseError.notAVI }

        var header = Header()
        var chunks: [Chunk] = []
        var position: UInt64 = 12
        while position + 8 <= reader.size {
            let chunkHeader = try reader.read(at: position, count: 8)
            guard let id = chunkHeader.fourCC(at: 0) else { break }
            let size = UInt64(chunkHeader.u32(at: 4))
            let body = position + 8

            if id == "LIST", body + 4 <= reader.size {
                let listType = try reader.read(at: body, count: 4).fourCC(at: 0)
                if listType == "hdrl" {
                    let available = min(size, reader.size - body, 1 << 20)
                    guard available > 4 else { throw ParseError.notAVI }
                    header = Header(try reader.read(at: body + 4, count: Int(available) - 4))
                } else if listType == "movi" {
                    // Size of zero or past the end of the file: a recording that was never finalized.
                    let declaredEnd = body + size
                    let end = (size <= 4 || declaredEnd > reader.size) ? reader.size : declaredEnd
                    chunks = try Self.walkMovi(reader, from: body + 4, to: end, header: header)
                    break
                }
            }
            position = body + size + (size & 1)
        }

        guard header.width > 0, header.height > 0, chunks.contains(where: { $0.kind == .video }) else {
            throw ParseError.noVideo
        }
        width = header.width
        height = header.height
        let declared = header.frameTiming
        (frameScale, frameRate) = Self.measuredFrameTiming(chunks, audio: header.audio, declared: declared) ?? declared
        audio = header.audio
        self.chunks = chunks
    }

    /// Frame timing measured against the audio, which is sample-accurate.
    ///
    /// The Charmera's header claims 30 fps but it records about 20, so trusting the header plays
    /// the picture 1.5× faster than the sound. Returns `nil` when there isn't enough audio to
    /// measure, or when the header is already close, so well-formed files keep their exact rate.
    static func measuredFrameTiming(
        _ chunks: [Chunk],
        audio: AudioFormat?,
        declared: (scale: Int32, rate: Int32)? = nil
    ) -> (scale: Int32, rate: Int32)? {
        guard let audio, audio.isPCM16 else { return nil }
        // Frames written up to the last audio block, against all the audio up to that point.
        var frames = 0
        var framesAtLastAudio = 0
        var audioBytes = 0
        for chunk in chunks {
            switch chunk.kind {
            case .video:
                frames += 1
            case .audio:
                audioBytes += chunk.size
                framesAtLastAudio = frames
            }
        }
        let audioSeconds = Double(audioBytes / audio.blockAlign) / Double(audio.sampleRate)
        guard audioSeconds >= 1, framesAtLastAudio > 0 else { return nil }
        let measured = Double(framesAtLastAudio) / audioSeconds
        guard (1...240).contains(measured) else { return nil }

        if let declared, declared.scale > 0, declared.rate > 0 {
            let claimed = Double(declared.rate) / Double(declared.scale)
            if abs(measured / claimed - 1) < 0.05 { return nil }
        }
        return (1000, Int32((measured * 1000).rounded()))
    }

    /// Reads the bytes of a video frame or audio block.
    public static func read(_ chunk: Chunk, from handle: FileHandle) throws -> Data {
        try handle.seek(toOffset: chunk.offset)
        guard let data = try handle.read(upToCount: chunk.size), data.count == chunk.size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }

    private static func walkMovi(
        _ reader: FileReader,
        from start: UInt64,
        to end: UInt64,
        header: Header
    ) throws -> [Chunk] {
        var chunks: [Chunk] = []
        var position = start
        while position + 8 <= end {
            let chunkHeader = try reader.read(at: position, count: 8)
            // Zeros or garbage where the identifier should be: the data has ended.
            guard let id = chunkHeader.fourCC(at: 0) else { break }
            if id == "LIST" {
                // LIST 'rec ' only groups frames; its contents follow right after the header.
                position += 12
                continue
            }
            let size = UInt64(chunkHeader.u32(at: 4))
            let body = position + 8
            // Last block cut off partway.
            guard body + size <= reader.size else { break }

            let bytes = Array(id.utf8)
            if let tens = digit(bytes[0]), let units = digit(bytes[1]) {
                let stream = tens * 10 + units
                let suffix = id.suffix(2)
                if stream == header.videoStream, suffix == "dc" || suffix == "db" {
                    chunks.append(Chunk(kind: .video, offset: body, size: Int(size)))
                } else if stream == header.audioStream, suffix == "wb" {
                    chunks.append(Chunk(kind: .audio, offset: body, size: Int(size)))
                }
            }
            position = body + size + (size & 1)
        }
        return chunks
    }

    private static func digit(_ byte: UInt8) -> Int? {
        (0x30...0x39).contains(byte) ? Int(byte) - 0x30 : nil
    }
}

/// Contents of the `hdrl` list: dimensions, frame timing and audio format.
private struct Header {
    var width = 0
    var height = 0
    var microsecondsPerFrame = 0
    var videoScale = 0
    var videoRate = 0
    var videoStream: Int?
    var audioStream: Int?
    var audio: AVIFile.AudioFormat?

    init() {}

    init(_ data: Data) {
        var streamIndex = 0
        Self.forEachChunk(in: data, from: 0, to: data.count) { id, body, size in
            if id == "avih", size >= 40 {
                microsecondsPerFrame = Int(data.u32(at: body))
                width = Int(data.u32(at: body + 32))
                height = Int(data.u32(at: body + 36))
            } else if id == "LIST", size >= 4, data.fourCC(at: body) == "strl" {
                parseStream(data, from: body + 4, to: body + size, index: streamIndex)
                streamIndex += 1
            }
        }
    }

    var frameTiming: (scale: Int32, rate: Int32) {
        if videoScale > 0, videoRate > 0, videoScale <= Int32.max, videoRate <= Int32.max {
            return (Int32(videoScale), Int32(videoRate))
        }
        if microsecondsPerFrame > 0, microsecondsPerFrame <= Int32.max {
            return (Int32(microsecondsPerFrame), 1_000_000)
        }
        return (1, 30)
    }

    private mutating func parseStream(_ data: Data, from start: Int, to end: Int, index: Int) {
        var type: String?
        Self.forEachChunk(in: data, from: start, to: end) { id, body, size in
            if id == "strh", size >= 36 {
                type = data.fourCC(at: body)
                if type == "vids", videoStream == nil {
                    videoStream = index
                    videoScale = Int(data.u32(at: body + 20))
                    videoRate = Int(data.u32(at: body + 24))
                } else if type == "auds", audioStream == nil {
                    audioStream = index
                }
            } else if id == "strf" {
                if type == "vids", videoStream == index, size >= 12 {
                    // The stream header wins over `avih`; a negative height means a flipped image.
                    let streamWidth = Int(Int32(bitPattern: data.u32(at: body + 4)))
                    let streamHeight = abs(Int(Int32(bitPattern: data.u32(at: body + 8))))
                    if streamWidth > 0, streamHeight > 0 {
                        width = streamWidth
                        height = streamHeight
                    }
                } else if type == "auds", audioStream == index, size >= 16 {
                    audio = AVIFile.AudioFormat(
                        formatTag: Int(data.u16(at: body)),
                        channels: Int(data.u16(at: body + 2)),
                        sampleRate: Int(data.u32(at: body + 4)),
                        bitsPerSample: Int(data.u16(at: body + 14)),
                        blockAlign: Int(data.u16(at: body + 12))
                    )
                }
            }
        }
    }

    private static func forEachChunk(
        in data: Data,
        from start: Int,
        to end: Int,
        _ visit: (_ id: String, _ body: Int, _ size: Int) -> Void
    ) {
        let limit = min(end, data.count)
        var position = start
        while position + 8 <= limit {
            guard let id = data.fourCC(at: position) else { return }
            let size = Int(data.u32(at: position + 4))
            let body = position + 8
            guard body + size <= limit else { return }
            visit(id, body, size)
            position = body + size + (size & 1)
        }
    }
}

private struct FileReader {
    let handle: FileHandle
    let size: UInt64

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        size = try handle.seekToEnd()
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: count), data.count == count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }

    func close() {
        try? handle.close()
    }
}

private extension Data {
    /// Four-character identifier, or `nil` if the bytes aren't printable ASCII.
    func fourCC(at offset: Int) -> String? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        let bytes = self[(startIndex + offset)..<(startIndex + offset + 4)]
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    func u16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        return UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    func u32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return UInt32(u16(at: offset)) | UInt32(u16(at: offset + 2)) << 16
    }
}
