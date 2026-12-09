import Foundation

/// A photo or a video on the camera's card.
public struct MediaItem: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case photo
        case video
    }

    public let url: URL
    public let name: String
    public let kind: Kind
    public let size: Int64
    /// The file's date on the card. The photos have no EXIF, so this is the only date there is.
    public let date: Date

    /// Identifies the file across connections. The date is left out because exFAT stores local
    /// time without a zone, so its value shifts when the iPhone changes time zone.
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
    /// Lists the camera's photos and videos, newest first.
    ///
    /// Accepts either the card's root or the `DCIM` folder itself. The `SPIDCIM` folder
    /// (internal memory) is left out: its files have no date.
    public static func scan(_ folder: URL) throws -> [MediaItem] {
        let fileManager = FileManager.default
        let dcim = try fileManager
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .first { $0.lastPathComponent.uppercased() == "DCIM" && $0.hasDirectoryPath }
        let root = dcim ?? folder

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        // skipsHiddenFiles also drops the `._PICT0000.jpg` files macOS creates on the card.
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
