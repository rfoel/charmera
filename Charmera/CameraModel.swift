import CharmeraKit
import Observation
import SwiftUI

@MainActor
@Observable
final class CameraModel {
    enum State {
        /// Nenhuma pasta foi escolhida ainda.
        case noFolder
        /// Há uma pasta salva, mas ela não está acessível (câmera desconectada).
        case unavailable
        case loading
        case loaded
    }

    struct Progress {
        var done: Int
        var total: Int
    }

    /// As fotos e os vídeos de um mesmo dia, na ordem da grade.
    struct Day: Identifiable {
        let date: Date
        let items: [MediaItem]
        var id: Date { date }
    }

    private(set) var state: State = .noFolder
    private(set) var items: [MediaItem] = []
    private(set) var days: [Day] = []
    private(set) var ledger: ImportLedger
    private(set) var progress: Progress?
    var alertMessage: String?

    private var folder: URL?
    private var importTask: Task<Void, Never>?
    private let bookmarkKey = "cameraFolderBookmark"

    init() {
        let support = URL.applicationSupportDirectory
        ledger = ImportLedger(fileURL: support.appendingPathComponent("imported.json"))
        if UserDefaults.standard.data(forKey: bookmarkKey) != nil {
            state = .loading
        }
        #if targetEnvironment(simulator)
        // O simulador não enxerga a câmera: CHARMERA_FOLDER aponta para uma pasta de teste no Mac.
        if let path = ProcessInfo.processInfo.environment["CHARMERA_FOLDER"] {
            folder = URL(fileURLWithPath: path)
            state = .loading
        }
        #endif
    }

    var newItems: [MediaItem] {
        items.filter { !ledger.contains($0) }
    }

    var isImporting: Bool {
        progress != nil
    }

    func isImported(_ item: MediaItem) -> Bool {
        ledger.contains(item)
    }

    /// Guarda a pasta que a pessoa escolheu e lista o conteúdo.
    func chooseFolder(_ url: URL) async {
        releaseFolder()
        guard url.startAccessingSecurityScopedResource() else {
            alertMessage = "O iPhone não liberou o acesso a essa pasta."
            return
        }
        folder = url
        if let bookmark = try? url.bookmarkData() {
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        }
        state = .loading
        await refresh()
    }

    /// Relê a pasta da câmera. Se a pasta atual parou de responder (a câmera foi desconectada
    /// e ligada de novo), tenta reabrir a partir do marcador salvo.
    func refresh() async {
        guard !isImporting else { return }
        if let folder, let scanned = await Self.scan(folder) {
            show(scanned)
            return
        }
        if let reopened = reopenSavedFolder(), let scanned = await Self.scan(reopened) {
            show(scanned)
            return
        }
        items = []
        days = []
        state = (folder != nil || UserDefaults.standard.data(forKey: bookmarkKey) != nil) ? .unavailable : .noFolder
    }

    private func show(_ scanned: [MediaItem]) {
        if scanned != items {
            items = scanned
            let calendar = Calendar.current
            days = Dictionary(grouping: scanned) { calendar.startOfDay(for: $0.date) }
                .map { Day(date: $0.key, items: $0.value) }
                .sorted { $0.date > $1.date }
        }
        state = .loaded
        Task { await VideoCache.shared.prune(keeping: scanned) }
    }

    func importNew() {
        let pending = newItems
        guard !pending.isEmpty, importTask == nil else { return }
        importTask = Task {
            await runImport(pending)
            importTask = nil
        }
    }

    func cancelImport() {
        importTask?.cancel()
    }

    private func runImport(_ pending: [MediaItem]) async {
        guard await PhotoSaver.requestAccess() else {
            alertMessage = "Para importar, permita que o Charmera adicione fotos em Ajustes › Apps › Charmera › Fotos."
            return
        }
        progress = Progress(done: 0, total: pending.count)
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            progress = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }

        var failures: [String] = []
        for (index, item) in pending.enumerated() {
            if Task.isCancelled { break }
            progress?.done = index
            do {
                try await PhotoSaver.save(item)
                try ledger.insert(item)
            } catch is CancellationError {
                break
            } catch {
                failures.append("\(item.name): \(error.localizedDescription)")
            }
        }

        if let first = failures.first {
            alertMessage = failures.count == 1
                ? "Um arquivo não foi importado.\n\(first)"
                : "\(failures.count) arquivos não foram importados. O primeiro erro:\n\(first)"
        }
    }

    private func reopenSavedFolder() -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        releaseFolder()
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return nil }
        if stale, let renewed = try? url.bookmarkData() {
            UserDefaults.standard.set(renewed, forKey: bookmarkKey)
        }
        folder = url
        return url
    }

    private func releaseFolder() {
        folder?.stopAccessingSecurityScopedResource()
        folder = nil
    }

    private nonisolated static func scan(_ folder: URL) async -> [MediaItem]? {
        await Task.detached {
            var result: [MediaItem]?
            // Pastas em drives externos chegam por um provedor de arquivos; a leitura é coordenada.
            NSFileCoordinator().coordinate(readingItemAt: folder, error: nil) { url in
                result = try? CameraFolder.scan(url)
            }
            return result
        }.value
    }
}
