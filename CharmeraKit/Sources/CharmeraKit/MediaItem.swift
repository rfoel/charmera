import Foundation

/// Uma foto ou um vídeo no cartão da câmera.
public struct MediaItem: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case photo
        case video
    }

    public let url: URL
    public let name: String
    public let kind: Kind
    public let size: Int64
    /// Data do arquivo no cartão. As fotos não têm EXIF, então esta é a única data que existe.
    public let date: Date

    /// Identifica o arquivo entre uma conexão e outra. A data fica de fora porque o exFAT guarda
    /// hora local sem fuso, e ela muda de valor quando o iPhone muda de fuso.
    public var id: String { "\(name)|\(size)" }

    public init(url: URL, name: String, kind: Kind, size: Int64, date: Date) {
        self.url = url
        self.name = name
        self.kind = kind
        self.size = size
        self.date = date
    }
}

public enum CameraFolder {
    /// Lista as fotos e os vídeos da câmera, dos mais novos para os mais antigos.
    ///
    /// Aceita tanto a raiz do cartão quanto a própria pasta `DCIM`. A pasta `SPIDCIM`
    /// (memória interna) fica de fora: os arquivos dela não têm data.
    public static func scan(_ folder: URL) throws -> [MediaItem] {
        let fileManager = FileManager.default
        let dcim = try fileManager
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .first { $0.lastPathComponent.uppercased() == "DCIM" && $0.hasDirectoryPath }
        let root = dcim ?? folder

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        // skipsHiddenFiles também descarta os `._PICT0000.jpg` que o macOS cria no cartão.
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            throw CocoaError(.fileReadNoSuchFile)
        }

        var items: [MediaItem] = []
        for case let url as URL in enumerator {
            let kind: MediaItem.Kind
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg": kind = .photo
            case "avi": kind = .video
            default: continue
            }
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, let size = values.fileSize, size > 0 else { continue }
            items.append(MediaItem(
                url: url,
                name: url.lastPathComponent,
                kind: kind,
                size: Int64(size),
                date: values.contentModificationDate ?? .distantPast
            ))
        }
        return items.sorted { ($0.date, $0.name) > ($1.date, $1.name) }
    }
}
