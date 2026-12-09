import CharmeraKit
import Foundation

/// Vídeos da câmera já convertidos para `.mov`, para assistir no app e importar sem converter duas vezes.
actor VideoCache {
    static let shared = VideoCache()

    private let directory = URL.cachesDirectory.appendingPathComponent("Videos", isDirectory: true)
    private var inFlight: [String: Task<URL, Error>] = [:]

    /// Devolve o `.mov` do vídeo, convertendo se ainda não existir.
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
            // Converte em um arquivo à parte: um `.mov` pela metade nunca fica com o nome final.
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

    /// Apaga as conversões de vídeos que não estão mais no cartão.
    func prune(keeping items: [MediaItem]) {
        let wanted = Set(items.filter { $0.kind == .video }.map(fileName))
        let existing = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in existing where url.pathExtension == "mov" && !wanted.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private nonisolated func fileName(for item: MediaItem) -> String {
        let stem = (item.name as NSString).deletingPathExtension
        return "\(stem)-\(item.size).mov"
    }
}
