import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import CharmeraKit

private func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
}

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// The image's RGBA pixels, for comparing two decodes.
private func pixels(of jpeg: Data) -> [UInt8]? {
    guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
    }
    return drawn ? bytes : nil
}

/// Strips the DHT segments, mimicking an "AVI1" frame with no Huffman tables.
private func strippingHuffmanTables(_ jpeg: Data) -> Data {
    let bytes = [UInt8](jpeg)
    var output: [UInt8] = [0xFF, 0xD8]
    var index = 2
    while index + 4 <= bytes.count, bytes[index] == 0xFF {
        let marker = bytes[index + 1]
        if marker == 0xDA {
            output += bytes[index...]
            break
        }
        let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
        if marker != 0xC4 {
            output += bytes[index..<(index + 2 + length)]
        }
        index += 2 + length
    }
    return Data(output)
}

/// The fixture with a video header claiming `framesPerSecond`, like the Charmera's header that says
/// 30 fps for video recorded at 20.
private func misdeclaringFrameRate(_ framesPerSecond: UInt32) throws -> URL {
    var bytes = [UInt8](try Data(contentsOf: fixture("sample.avi")))
    let strh = Array("strh".utf8), vids = Array("vids".utf8)
    let start = try #require((0...(bytes.count - 12)).first {
        bytes[$0..<($0 + 4)].elementsEqual(strh) && bytes[($0 + 8)..<($0 + 12)].elementsEqual(vids)
    })
    // strh body: fccType, fccHandler, flags, priority+language, initialFrames, scale, rate.
    let body = start + 8
    for (index, value) in [UInt32(1), framesPerSecond].enumerated() {
        let offset = body + 20 + index * 4
        for byte in 0..<4 { bytes[offset + byte] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(byte))) }
    }
    let url = try temporaryDirectory().appendingPathComponent("misdeclared.avi")
    try Data(bytes).write(to: url)
    return url
}

@Suite struct AVIFileTests {
    @Test func readsFormatAndChunks() throws {
        let avi = try AVIFile(url: fixture("sample.avi"))
        #expect(avi.width == 160)
        #expect(avi.height == 120)
        #expect(avi.videoFrameCount == 150)
        #expect(abs(avi.duration - 5.0) < 0.001)
        #expect(avi.audio == AVIFile.AudioFormat(
            formatTag: 1, channels: 1, sampleRate: 16000, bitsPerSample: 16, blockAlign: 2
        ))
        let audioBytes = avi.chunks.filter { $0.kind == .audio }.reduce(0) { $0 + $1.size }
        #expect(audioBytes == 160_000)
    }

    @Test func everyVideoChunkIsAJPEG() throws {
        let url = try fixture("sample.avi")
        let avi = try AVIFile(url: url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        for chunk in avi.chunks where chunk.kind == .video {
            let data = try AVIFile.read(chunk, from: handle)
            #expect(data.prefix(2) == Data([0xFF, 0xD8]))
        }
    }

    @Test func toleratesZeroPaddingAfterTheData() throws {
        let original = try Data(contentsOf: fixture("sample.avi"))
        let padded = try temporaryDirectory().appendingPathComponent("padded.avi")
        try (original + Data(count: 512 - original.count % 512 + 4096)).write(to: padded)
        #expect(try AVIFile(url: padded).videoFrameCount == 150)
    }

    @Test func keepsTheFramesBeforeATruncation() throws {
        let original = try Data(contentsOf: fixture("sample.avi"))
        let truncated = try temporaryDirectory().appendingPathComponent("truncated.avi")
        try original.prefix(original.count / 2).write(to: truncated)
        let frames = try AVIFile(url: truncated).videoFrameCount
        #expect(frames > 5 && frames < 150)
    }

    @Test func measuresTheFrameRateAgainstTheAudio() throws {
        // 150 frames over 5 s of audio is 30 fps, whatever the header says.
        let avi = try AVIFile(url: misdeclaringFrameRate(45))
        #expect(abs(avi.duration - 5.0) < 0.05)
    }

    @Test func keepsTheDeclaredRateWhenItMatchesTheAudio() throws {
        let avi = try AVIFile(url: fixture("sample.avi"))
        #expect(avi.frameScale == 1 && avi.frameRate == 30)
    }

    @Test func rejectsFilesThatAreNotAVI() throws {
        #expect(throws: AVIFile.ParseError.self) {
            try AVIFile(url: fixture("default-huffman.jpg"))
        }
    }
}

@Suite struct AVITranscoderTests {
    @Test func producesAPlayableMovieWithAudioAndDate() async throws {
        let output = try temporaryDirectory().appendingPathComponent("out.mov")
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        try await AVITranscoder.transcode(from: fixture("sample.avi"), to: output, creationDate: date)

        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 5.0) < 0.05)

        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await video.load(.naturalSize) == CGSize(width: 160, height: 120))
        #expect(abs(try await video.load(.nominalFrameRate) - 30) < 0.5)

        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        #expect(abs(try await audio.load(.timeRange).duration.seconds - 5.0) < 0.1)

        let creation = try #require(try await asset.load(.creationDate))
        #expect(try await creation.load(.dateValue) == date)

        let metadata = try await asset.load(.metadata)
        func value(_ key: AVMetadataKey) async throws -> String? {
            let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: AVMetadataItem.identifier(
                forKey: key, keySpace: .quickTimeMetadata
            )!).first
            return try await item?.load(.stringValue)
        }
        #expect(try await value(.quickTimeMetadataKeyMake) == "KODAK")
        #expect(try await value(.quickTimeMetadataKeyModel) == "CHARMERA")
    }

    @Test func keepsAudioAndVideoInSyncWhenTheHeaderLies() async throws {
        let output = try temporaryDirectory().appendingPathComponent("out.mov")
        try await AVITranscoder.transcode(from: misdeclaringFrameRate(45), to: output)

        let asset = AVURLAsset(url: output)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let videoDuration = try await video.load(.timeRange).duration.seconds
        let audioDuration = try await audio.load(.timeRange).duration.seconds
        #expect(abs(videoDuration - audioDuration) < 0.1)
        #expect(abs(try await video.load(.nominalFrameRate) - 30) < 0.5)
    }

    @Test func decodedFramesMatchTheSource() async throws {
        let source = try fixture("sample.avi")
        let output = try temporaryDirectory().appendingPathComponent("out.mov")
        try await AVITranscoder.transcode(from: source, to: output)

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(value: 15, timescale: 30)).image
        // The test video has colored bars; a black or green frame would mean decoding failed.
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, frame, nil)
        CGImageDestinationFinalize(destination)
        let decoded = try #require(pixels(of: data as Data))
        var distinct = Set<UInt32>()
        for index in stride(from: 0, to: decoded.count, by: 4 * 97) {
            distinct.insert(UInt32(decoded[index]) << 16 | UInt32(decoded[index + 1]) << 8 | UInt32(decoded[index + 2]))
        }
        #expect(distinct.count > 50)
    }
}

@Suite struct JPEGToolsTests {
    @Test func restoresMissingHuffmanTables() throws {
        let original = try Data(contentsOf: fixture("default-huffman.jpg"))
        let stripped = strippingHuffmanTables(original)
        #expect(stripped.count < original.count)
        // Without the tables the system doesn't decode the right image; that's what the repair fixes.
        #expect(pixels(of: stripped) != pixels(of: original))

        let repaired = JPEGTools.ensuringHuffmanTables(stripped)
        #expect(try #require(pixels(of: repaired)) == (try #require(pixels(of: original))))
    }

    @Test func leavesCompleteJPEGsUntouched() throws {
        let original = try Data(contentsOf: fixture("default-huffman.jpg"))
        #expect(JPEGTools.ensuringHuffmanTables(original) == original)
    }

    @Test func embedsTheCaptureDateWithoutRecompressing() throws {
        let original = try Data(contentsOf: fixture("default-huffman.jpg"))
        let timeZone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        // 2025-06-05 14:33:19 in São Paulo.
        let date = Date(timeIntervalSince1970: 1_749_144_799)
        let tagged = try #require(JPEGTools.embeddingCaptureDate(date, in: original, timeZone: timeZone))

        #expect(try #require(pixels(of: tagged)) == (try #require(pixels(of: original))))

        let source = try #require(CGImageSourceCreateWithData(tagged as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try #require(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        let tiff = try #require(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2025:06:05 14:33:19")
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String == "-03:00")
        #expect(tiff[kCGImagePropertyTIFFModel] as? String == "CHARMERA")
    }
}

@Suite struct CameraFolderTests {
    private func makeCard() throws -> URL {
        let card = try temporaryDirectory()
        let dcim = card.appendingPathComponent("DCIM")
        let internalMemory = card.appendingPathComponent("SPIDCIM")
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: internalMemory, withIntermediateDirectories: true)

        let files: [(URL, TimeInterval)] = [
            (dcim.appendingPathComponent("PICT0000.jpg"), 1000),
            (dcim.appendingPathComponent("MOVI0001.avi"), 2000),
            (dcim.appendingPathComponent("PICT0002.jpg"), 3000),
            (dcim.appendingPathComponent("._PICT0000.jpg"), 4000),
            (dcim.appendingPathComponent("notes.txt"), 5000),
            (internalMemory.appendingPathComponent("SPI00.jpg"), 6000),
        ]
        for (url, time) in files {
            try Data(repeating: 1, count: 10).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: url.path
            )
        }
        return card
    }

    @Test func listsOnlyCameraMediaNewestFirst() throws {
        let items = try CameraFolder.scan(makeCard())
        #expect(items.map(\.name) == ["PICT0002.jpg", "MOVI0001.avi", "PICT0000.jpg"])
        #expect(items.map(\.kind) == [.photo, .video, .photo])
        #expect(items[0].date == Date(timeIntervalSince1970: 3000))
        #expect(items[0].size == 10)
    }

    @Test func acceptsTheDCIMFolderItself() throws {
        let dcim = try makeCard().appendingPathComponent("DCIM")
        #expect(try CameraFolder.scan(dcim).count == 3)
    }

    @Test func failsWhenTheFolderIsGone() throws {
        let missing = try temporaryDirectory().appendingPathComponent("unplugged")
        #expect(throws: (any Error).self) { try CameraFolder.scan(missing) }
    }
}

@Suite struct ImportLedgerTests {
    @Test func remembersImportedItemsAcrossLaunches() throws {
        let file = try temporaryDirectory().appendingPathComponent("nested/imported.json")
        let item = MediaItem(
            url: URL(fileURLWithPath: "/card/DCIM/PICT0000.jpg"), name: "PICT0000.jpg",
            kind: .photo, size: 148_165, date: .now
        )
        let sameNameOtherPhoto = MediaItem(
            url: item.url, name: item.name, kind: .photo, size: 200_000, date: .now
        )

        var ledger = ImportLedger(fileURL: file)
        #expect(!ledger.contains(item))
        try ledger.insert(item)

        let reloaded = ImportLedger(fileURL: file)
        #expect(reloaded.contains(item))
        #expect(!reloaded.contains(sameNameOtherPhoto))
    }

    @Test func forgetsOnlyTheRemovedItems() throws {
        let file = try temporaryDirectory().appendingPathComponent("imported.json")
        let video = MediaItem(
            url: URL(fileURLWithPath: "/card/DCIM/MOVI0000.avi"), name: "MOVI0000.avi",
            kind: .video, size: 1_000, date: .now
        )
        let photo = MediaItem(
            url: URL(fileURLWithPath: "/card/DCIM/PICT0001.jpg"), name: "PICT0001.jpg",
            kind: .photo, size: 2_000, date: .now
        )
        var ledger = ImportLedger(fileURL: file)
        try ledger.insert(video)
        try ledger.insert(photo)
        try ledger.remove([video])

        let reloaded = ImportLedger(fileURL: file)
        #expect(!reloaded.contains(video))
        #expect(reloaded.contains(photo))
    }
}
