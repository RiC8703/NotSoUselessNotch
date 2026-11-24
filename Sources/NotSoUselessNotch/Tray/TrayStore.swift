import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers
import Combine

struct TrayItem: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    /// Bookmark to the file: survives renames and moves.
    var bookmark: Data
    /// True when the tray made this file (a copy, a promised file, saved text…) and owns it.
    var owned: Bool
    var addedAt: Date
}

/// The files held in the notch tray.
///
/// Dropped Finder files are kept by reference (bookmark); the original is never moved or
/// deleted. Anything that isn't already a file (browser images, Mail attachments, links,
/// text), or a file dropped with ⌘, becomes a file the tray owns under Caches/…/Tray.
/// The list is saved to Application Support and items expire after the chosen time (a day by default).
final class TrayStore: ObservableObject {
    @Published private(set) var items: [TrayItem] = []
    @Published private(set) var thumbnails: [UUID: NSImage] = [:]
    /// True while the user drags an item *out* of the tray (the island stays open meanwhile).
    @Published var isDraggingOut = false

    static let maxItems = 50
    static var lifetime: TimeInterval { AppSettings.shared.trayLifetime.seconds }

    private let fm = FileManager.default
    private lazy var ownedRoot: URL = {
        let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.notsouseless.notch/Tray", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private lazy var listURL: URL = {
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.notsouseless.notch", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("tray.json")
    }()
    private var expiryTimer: Timer?
    private var lifetimeObserver: AnyCancellable?

    init() {
        load()
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.expire() }
        // A shorter lifetime chosen in Settings applies right away.
        lifetimeObserver = AppSettings.shared.$trayLifetime.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.expire() }
    }

    // MARK: Reading items

    func url(for item: TrayItem) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: item.bookmark, options: [], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        return url
    }

    // MARK: Adding

    /// Takes whatever was dropped. Returns true if anything was added.
    @discardableResult
    func add(from pasteboard: NSPasteboard, copy: Bool) -> Bool {
        var added = 0

        // 1. Real files.
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            for url in urls { if addFile(url, copy: copy) { added += 1 } }
            return added > 0
        }

        // 2. Promised files (Safari/Photos images, Mail attachments…): written asynchronously.
        if let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            for receiver in receivers {
                let dir = newOwnedDir()
                receiver.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: .main) { [weak self] url, error in
                    if let error { Log.write("tray: promised file failed: \(error.localizedDescription)"); return }
                    self?.insert(url, owned: true)
                }
            }
            return true
        }

        // 3. Raw image data.
        if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            return saveOwned(png, name: "Image \(Self.stamp()).png")
        }

        // 4. A web link → .webloc.
        if let link = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first, !link.isFileURL {
            let plist: [String: String] = ["URL": link.absoluteString]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                let base = (link.host ?? "Link").replacingOccurrences(of: "/", with: "-")
                return saveOwned(data, name: "\(base).webloc")
            }
        }

        // 5. Text → .txt.
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Text"
            let title = String(firstLine.prefix(40)).replacingOccurrences(of: "/", with: "-")
            return saveOwned(Data(text.utf8), name: "\(title).txt")
        }
        return false
    }

    private func addFile(_ url: URL, copy: Bool) -> Bool {
        guard !copy else {
            let dest = newOwnedDir().appendingPathComponent(url.lastPathComponent)
            do {
                try fm.copyItem(at: url, to: dest)
                return insert(dest, owned: true)
            } catch {
                Log.write("tray: copy failed: \(error.localizedDescription)")
                return false
            }
        }
        // Same file twice: ignore.
        if items.contains(where: { !$0.owned && self.url(for: $0)?.standardizedFileURL == url.standardizedFileURL }) {
            return false
        }
        return insert(url, owned: false)
    }

    private func saveOwned(_ data: Data, name: String) -> Bool {
        let dest = newOwnedDir().appendingPathComponent(name)
        do {
            try data.write(to: dest)
            return insert(dest, owned: true)
        } catch {
            Log.write("tray: save failed: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    private func insert(_ url: URL, owned: Bool) -> Bool {
        guard items.count < Self.maxItems,
              let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return false
        }
        let item = TrayItem(id: UUID(), name: url.lastPathComponent, bookmark: bookmark, owned: owned, addedAt: Date())
        items.append(item)
        Log.write("tray: added \(item.name)\(owned ? " (owned)" : "")")
        loadThumbnail(for: item, url: url)
        save()
        return true
    }

    // MARK: Removing

    func remove(_ item: TrayItem) {
        guard let index = items.firstIndex(of: item) else { return }
        items.remove(at: index)
        thumbnails[item.id] = nil
        if item.owned, let url = url(for: item) {
            // A drop elsewhere may still be copying from this file; delete it later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [fm] in
                try? fm.removeItem(at: url.deletingLastPathComponent())
            }
        }
        save()
    }

    func clear() {
        for item in items { remove(item) }
    }

    // MARK: Thumbnails

    private func loadThumbnail(for item: TrayItem, url: URL) {
        thumbnails[item.id] = NSWorkspace.shared.icon(forFile: url.path)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 96, height: 96),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                   representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let rep else { return }
            DispatchQueue.main.async {
                guard let self, self.items.contains(where: { $0.id == item.id }) else { return }
                self.thumbnails[item.id] = rep.nsImage
            }
        }
    }

    // MARK: Persistence

    private func save() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: listURL) }
    }

    private func load() {
        if let data = try? Data(contentsOf: listURL),
           let saved = try? JSONDecoder().decode([TrayItem].self, from: data) {
            items = saved.filter { url(for: $0).map { fm.fileExists(atPath: $0.path) } ?? false }
        }
        expire()
        cleanOrphans()
        for item in items { if let url = url(for: item) { loadThumbnail(for: item, url: url) } }
        if !items.isEmpty { Log.write("tray: restored \(items.count) item(s)") }
    }

    private func expire() {
        let old = items.filter { Date().timeIntervalSince($0.addedAt) > Self.lifetime }
        for item in old { remove(item) }
    }

    /// Owned folders nothing points at any more (e.g. the app quit before a delayed delete).
    private func cleanOrphans() {
        let kept = Set(items.filter(\.owned).compactMap { url(for: $0)?.deletingLastPathComponent().lastPathComponent })
        let dirs = (try? fm.contentsOfDirectory(at: ownedRoot, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs where !kept.contains(dir.lastPathComponent) {
            try? fm.removeItem(at: dir)
        }
    }

    private func newOwnedDir() -> URL {
        let dir = ownedRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: Date())
    }

    /// Pasteboard types the tray accepts.
    static let acceptedTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .tiff, .png, .string] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
}
