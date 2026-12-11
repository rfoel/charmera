import CharmeraKit
import Foundation

/// Camera videos already converted to `.mov`, so watching and importing don't convert twice.
actor VideoCache {
    static let shared = VideoCache()

    private let directory = URL.cachesDirectory.appendingPathComponent("Videos", isDirectory: true)
    private var inFlight: [String: Task<URL, Error>] = [:]

    /// Returns the video's `.mov`, converting it if it doesn't exist yet.
    func movie(for item: MediaItem) async throws -> URL {
        let destination = directory.appendingPathComponent(fileName(for: item))
        if FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }
        if let running = inFlight[item.id] {
            return try await running.value
        }

        let directory = directory
        let task = Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Converts into a separate file so a half-written `.mov` never gets the final name.
            let partial = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            defer { try? FileManager.default.removeItem(at: partial) }
            try await AVITranscoder.transcode(from: item.url, to: partial, creationDate: item.date)
            try FileManager.default.moveItem(at: partial, to: destination)
            return destination
        }
        inFlight[item.id] = task
        defer { inFlight[item.id] = nil }
        return try await task.value
    }

    /// Deletes conversions of videos that are no longer on the card.
    func prune(keeping items: [MediaItem]) {
        let wanted = Set(items.filter { $0.kind == .video }.map(fileName))
        let existing = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in existing where url.pathExtension == "mov" && !wanted.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Bump when the conversion changes, so stale `.mov`s are converted again and pruned.
    /// 2: frame timing measured against the audio. 3: camera make and model.
    private static let conversionVersion = 3

    private nonisolated func fileName(for item: MediaItem) -> String {
        let stem = (item.name as NSString).deletingPathExtension
        return "\(stem)-\(item.size)-v\(Self.conversionVersion).mov"
    }
}
