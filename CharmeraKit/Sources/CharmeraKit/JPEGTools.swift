import CoreGraphics
import Foundation
import ImageIO

public enum JPEGTools {
    /// Grava a data de captura (e a câmera) no EXIF, sem recomprimir a imagem.
    ///
    /// A Charmera não grava EXIF. Sem isso a data existe só na biblioteca do iPhone e se perde
    /// quando a foto sai dela, por exemplo no backup do Google Fotos.
    public static func embeddingCaptureDate(
        _ date: Date,
        in jpeg: Data,
        timeZone: TimeZone = .current
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let type = CGImageSourceGetType(source) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let stamp = formatter.string(from: date)
        formatter.dateFormat = "xxx"
        let offset = formatter.string(from: date)

        let metadata = CGImageMetadataCreateMutable()
        let tags: [(CFString, CFString, String)] = [
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal, stamp),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeDigitized, stamp),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifOffsetTimeOriginal, offset),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifOffsetTimeDigitized, offset),
            (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFDateTime, stamp),
            (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFMake, "KODAK"),
            (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFModel, "CHARMERA"),
        ]
        for (dictionary, property, value) in tags {
            guard CGImageMetadataSetValueMatchingImageProperty(
                metadata, dictionary, property, value as CFString
            ) else { return nil }
        }

        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: true,
        ]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else {
            return nil
        }
        return output as Data
    }

    /// Devolve o JPEG com as tabelas de Huffman padrão inseridas, caso ele venha sem nenhuma.
    ///
    /// Quadros de AVI Motion JPEG podem omitir as tabelas (convenção "AVI1"); o decodificador
    /// do sistema não as presume.
    public static func ensuringHuffmanTables(_ jpeg: Data) -> Data {
        let insertionOffset: Int? = jpeg.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
            var index = 2
            while index + 4 <= bytes.count {
                guard bytes[index] == 0xFF else { return nil }
                let marker = bytes[index + 1]
                switch marker {
                case 0xFF:
                    index += 1
                case 0xC4:
                    return nil
                case 0xDA:
                    return index
                case 0x01, 0xD0...0xD7:
                    index += 2
                default:
                    let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
                    guard length >= 2 else { return nil }
                    index += 2 + length
                }
            }
            return nil
        }
        guard let insertionOffset else { return jpeg }

        var patched = Data(capacity: jpeg.count + standardHuffmanSegment.count)
        patched.append(jpeg.prefix(insertionOffset))
        patched.append(contentsOf: standardHuffmanSegment)
        patched.append(jpeg.dropFirst(insertionOffset))
        return patched
    }

    /// Miniatura de uma foto ou do primeiro quadro de um vídeo.
    public static func thumbnail(for item: MediaItem, maxPixelSize: Int) -> CGImage? {
        let source: CGImageSource?
        switch item.kind {
        case .photo:
            source = CGImageSourceCreateWithURL(item.url as CFURL, nil)
        case .video:
            guard let avi = try? AVIFile(url: item.url),
                  let frame = avi.chunks.first(where: { $0.kind == .video && $0.size > 0 }),
                  let handle = try? FileHandle(forReadingFrom: item.url) else { return nil }
            defer { try? handle.close() }
            guard let data = try? AVIFile.read(frame, from: handle) else { return nil }
            source = CGImageSourceCreateWithData(ensuringHuffmanTables(data) as CFData, nil)
        }
        guard let source else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Segmento DHT com as quatro tabelas do anexo K da especificação JPEG.
    private static let standardHuffmanSegment: [UInt8] = {
        let acValuesLuminance: [UInt8] = [
            0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07,
            0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08, 0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0,
            0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0A, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28,
            0x29, 0x2A, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
            0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
            0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
            0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7,
            0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
            0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2,
            0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
            0xF9, 0xFA,
        ]
        let acValuesChrominance: [UInt8] = [
            0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71,
            0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0,
            0x15, 0x62, 0x72, 0xD1, 0x0A, 0x16, 0x24, 0x34, 0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26,
            0x27, 0x28, 0x29, 0x2A, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
            0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68,
            0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
            0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5,
            0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3,
            0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA,
            0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
            0xF9, 0xFA,
        ]
        let dcValues = [UInt8](0x00...0x0B)
        // (classe e número da tabela, quantidade de códigos por comprimento, valores)
        let tables: [(UInt8, [UInt8], [UInt8])] = [
            (0x00, [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0], dcValues),
            (0x10, [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D], acValuesLuminance),
            (0x01, [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0], dcValues),
            (0x11, [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77], acValuesChrominance),
        ]
        let body = tables.flatMap { [$0.0] + $0.1 + $0.2 }
        let length = body.count + 2
        return [0xFF, 0xC4, UInt8(length >> 8), UInt8(length & 0xFF)] + body
    }()
}
