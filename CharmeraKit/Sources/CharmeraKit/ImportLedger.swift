import Foundation

/// Record of what has already been imported, stored as a JSON file.
public struct ImportLedger: Sendable {
    public private(set) var keys: Set<String>
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String].self, from: data) {
            keys = Set(saved)
        } else {
            keys = []
        }
    }

    public func contains(_ item: MediaItem) -> Bool {
        keys.contains(item.id)
    }

    public mutating func insert(_ item: MediaItem) throws {
        guard keys.insert(item.id).inserted else { return }
        try save()
    }

    /// Forgets every import, so everything on the card counts as new again.
    public mutating func removeAll() throws {
        keys = []
        try save()
    }

    private func save() throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(keys.sorted()).write(to: fileURL, options: .atomic)
    }
}
