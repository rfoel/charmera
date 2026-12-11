import CharmeraKit
import Observation
import SwiftUI

@MainActor
@Observable
final class CameraModel {
    enum State {
        /// No folder has been chosen yet.
        case noFolder
        /// A folder is saved but can't be reached (camera unplugged).
        case unavailable
        case loading
        case loaded
    }

    struct Progress {
        var done: Int
        var total: Int
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case photos = "Photos"
        case videos = "Videos"
        var id: Self { self }

        func includes(_ item: MediaItem) -> Bool {
            switch self {
            case .all: true
            case .photos: item.kind == .photo
            case .videos: item.kind == .video
            }
        }
    }

    /// The photos and videos from one day, in grid order.
    struct Day: Identifiable {
        let date: Date
        let items: [MediaItem]
        var id: Date { date }
    }

    private(set) var state: State = .noFolder
    private(set) var items: [MediaItem] = []
    /// Days of the items the filter shows.
    private(set) var days: [Day] = []
    /// What the grid, the viewer and the import button work on.
    var filter: Filter = .all {
        didSet { if filter != oldValue { groupDays() } }
    }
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
        // The simulator can't see the camera: CHARMERA_FOLDER points at a test folder on the Mac.
        if let path = ProcessInfo.processInfo.environment["CHARMERA_FOLDER"] {
            folder = URL(fileURLWithPath: path)
            state = .loading
        }
        #endif
    }

    /// The items the filter shows.
    var visibleItems: [MediaItem] {
        filter == .all ? items : items.filter(filter.includes)
    }

    /// Shown items not imported yet: what the import button imports.
    var newItems: [MediaItem] {
        visibleItems.filter { !ledger.contains($0) }
    }

    var isImporting: Bool {
        progress != nil
    }

    func isImported(_ item: MediaItem) -> Bool {
        ledger.contains(item)
    }

    /// Saves the folder the user picked and lists its contents.
    func chooseFolder(_ url: URL) async {
        releaseFolder()
        guard url.startAccessingSecurityScopedResource() else {
            alertMessage = "iOS didn't grant access to that folder."
            return
        }
        folder = url
        if let bookmark = try? url.bookmarkData() {
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        }
        state = .loading
        await refresh()
    }

    /// Rescans the camera folder. If the current folder stopped responding (the camera was
    /// unplugged and plugged back in), tries to reopen it from the saved bookmark.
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
            // The picker hides when the card has only one kind; don't leave the grid filtered empty.
            if !scanned.contains(where: filter.includes) {
                filter = .all
            }
            groupDays()
        }
        state = .loaded
        Task { await VideoCache.shared.prune(keeping: scanned) }
    }

    private func groupDays() {
        let calendar = Calendar.current
        days = Dictionary(grouping: visibleItems) { calendar.startOfDay(for: $0.date) }
            .map { Day(date: $0.key, items: $0.value) }
            .sorted { $0.date > $1.date }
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

    /// Marks the shown items as not imported, for when the user deleted them from Photos.
    /// The app can only add to Photos, not read it, so it can't notice the deletion on its own.
    func forgetImports() {
        guard !isImporting else { return }
        do {
            try ledger.remove(visibleItems)
        } catch {
            alertMessage = "Couldn't reset the import history.\n\(error.localizedDescription)"
        }
    }

    private func runImport(_ pending: [MediaItem]) async {
        guard await PhotoSaver.requestAccess() else {
            alertMessage = "To import, allow Charmera to add photos in Settings › Apps › Charmera › Photos."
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
                ? "One file wasn't imported.\n\(first)"
                : "\(failures.count) files weren't imported. The first error:\n\(first)"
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
            // Folders on external drives come through a file provider, so the read is coordinated.
            NSFileCoordinator().coordinate(readingItemAt: folder, error: nil) { url in
                result = try? CameraFolder.scan(url)
            }
            return result
        }.value
    }
}
