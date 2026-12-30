import AppKit
import SwiftUI
import Combine

private struct PasteboardPiece: Equatable {
    var values: [String: Data]
    var offersTIFF = false
}

// Duplicate TIFFs can be many times larger than the original screenshot.
// Keep only PNG bytes in history and render TIFF if a receiver asks for it.
private final class TIFFRepresentation: NSObject, NSPasteboardItemDataProvider {
    private let png: Data
    init(png: Data) { self.png = png }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff, let source = CGImageSourceCreateWithData(png as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 64_000_000 / height,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation else { return }
        item.setData(tiff, forType: type)
    }
}

private struct HistoryItem: Identifiable {
    let id = UUID()
    let pieces: [PasteboardPiece]
    let title: String
    let detail: String
    let searchText: String
    let icon: String
    let thumbnail: NSImage?
    let bytes: Int
    let copiedAt: Date
}

@MainActor
private final class ClipboardStore: ObservableObject {
    @Published private(set) var items: [HistoryItem] = []
    @Published private(set) var isPaused = false
    @Published var search = ""
    @Published var filterKind = ClipKind.all
    @Published var confirmClear = false
    @Published var copiedID: UUID?
    private let board: NSPasteboard
    private(set) var lastChange: Int
    private(set) var hasRead = false
    @Published private(set) var notice: String?
    private var nextRead = Date.distantPast
    private var readAttempts = 0
    private var waitingChange: Int?
    enum Access {
        case standard, allowed, ask, denied

        @MainActor static func current(_ board: NSPasteboard) -> Self {
            if #available(macOS 15.4, *) {
                switch board.accessBehavior {
                case .alwaysDeny: return .denied
                case .ask: return .ask
                case .alwaysAllow: return .allowed
                default: break
                }
            }
            return .standard
        }
    }

    private let policyForBoard: @MainActor (NSPasteboard) -> Access
    private let readItems: @MainActor (NSPasteboard) -> [NSPasteboardItem]?
    var access: Access { policyForBoard(board) }
    private var lastPolicy: Access?
    private var fastUntil = Date.distantPast
    private var poller: Timer?
    private let maximumItems = 50
    private let maximumEntryBytes = 8 * 1024 * 1024
    private let maximumTotalBytes = 32 * 1024 * 1024

    // Capture only common, transferable formats. Password managers that mark
    // their contents as concealed or transient are intentionally excluded.
    private let allowedTypes: Set<String> = [
        "public.utf8-plain-text", "public.utf16-plain-text", "public.utf16-external-plain-text",
        "NSStringPboardType", "public.html", "public.rtf", "com.apple.flat-rtfd",
        "public.png", "public.tiff", "public.jpeg", "public.heic", "com.adobe.pdf",
        "public.file-url", "public.url", "public.url-name", "NSFilenamesPboardType"
    ]

    init(board: NSPasteboard = .general, startPolling: Bool = true,
         policy: @escaping @MainActor (NSPasteboard) -> Access = { Access.current($0) },
         read: @escaping @MainActor (NSPasteboard) -> [NSPasteboardItem]? = { $0.pasteboardItems }) {
        self.board = board
        policyForBoard = policy
        readItems = read
        // Do not import the clipboard that existed before the app was launched.
        lastChange = board.changeCount
        if startPolling { schedulePoll() }
    }

    // macOS only exposes the current item. Poll in common modes, briefly
    // tightening the interval after a change, including during menu tracking.
    private func schedulePoll() {
        let delay = isPaused ? 0.4 : Date() < fastUntil ? 0.035 : 0.12
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkClipboard()
                self?.schedulePoll()
            }
        }
        timer.tolerance = delay * 0.12
        poller = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func finishRead(_ change: Int) {
        lastChange = change
        waitingChange = nil
        readAttempts = 0
    }

    func checkClipboard() {
        let change = board.changeCount
        guard change != lastChange else { return }
        guard !isPaused else { finishRead(change); return }
        let policy = access
        let allowRetry = policy != .ask
        if waitingChange != change || lastPolicy != policy {
            waitingChange = change
            lastPolicy = policy
            readAttempts = 0
            nextRead = .distantPast
            fastUntil = Date().addingTimeInterval(1.8)
        }
        guard policy != .denied else {
            if notice == nil { notice = "Check clipboard access in Privacy & Security." }
            return
        }
        guard nextRead <= Date() else { return }
        let snapshot = readItems(board)
        guard let boardItems = snapshot, !boardItems.isEmpty else {
            // A provider can finish publishing late. Once the grace period
            // ends, acknowledge an empty board so a refreshed list can copy
            // again. A nil read can indicate missing access and stays pending.
            readAttempts += 1
            if allowRetry && readAttempts < 4 {
                nextRead = Date().addingTimeInterval(0.08 * Double(readAttempts))
            } else if snapshot != nil, board.changeCount == change {
                finishRead(change)
                notice = nil
            } else {
                nextRead = .distantFuture
            }
            return
        }
        guard board.changeCount == change else { return }
        let previouslyRead = lastChange
        let failures = readAttempts
        finishRead(change)
        if notice != nil { notice = nil }
        guard ClipboardPrivacy.allows(board, items: boardItems), board.changeCount == change else { return }

        var pieces: [PasteboardPiece] = []
        var waitingForData = false
        var size = 0
        for source in boardItems {
            var values: [String: Data] = [:]
            let hasPNG = source.types.contains(.png)
            let ordered = hasPNG ? [.png] + source.types.filter { $0 != .png } : source.types
            for type in ordered where allowedTypes.contains(type.rawValue) {
                // A SnapPaste item advertises both flavors. Never materialize
                // the much larger TIFF when PNG has already been captured.
                if type == .tiff, values[NSPasteboard.PasteboardType.png.rawValue] != nil { continue }
                guard let data = source.data(forType: type), !data.isEmpty else { continue }
                size += data.count
                // Avoid retaining large clipboard contents and unexpectedly using lots of memory.
                guard size <= maximumEntryBytes else {
                    notice = "Over 8 MiB. Paste the current item directly with ⌘V."
                    return
                }
                values[type.rawValue] = data
            }
            if values.isEmpty {
                if ordered.contains(where: { allowedTypes.contains($0.rawValue) }) { waitingForData = true }
            } else {
                let deferred = hasPNG && source.types.contains(.tiff) && values[NSPasteboard.PasteboardType.tiff.rawValue] == nil
                pieces.append(PasteboardPiece(values: values, offersTIFF: deferred))
            }
        }
        guard board.changeCount == change else { return }
        if waitingForData, allowRetry, failures < 3 {
            lastChange = previouslyRead
            waitingChange = change
            readAttempts = failures + 1
            nextRead = Date().addingTimeInterval(0.12)
            return
        }
        // A delayed provider can be just one member of a Finder selection.
        // Restoring a subset would silently lose the rest of that selection.
        guard pieces.count == boardItems.count else {
            if !pieces.isEmpty { notice = "Incomplete copy. Paste the original selection directly with ⌘V." }
            return
        }
        let presentation = describe(pieces)
        guard board.changeCount == change else { return }
        hasRead = true
        if let previous = items.firstIndex(where: { $0.pieces == pieces }) {
            items.remove(at: previous)
        }
        items.insert(HistoryItem(pieces: pieces, title: presentation.title,
                                 detail: presentation.detail, searchText: presentation.search,
                                 icon: presentation.icon, thumbnail: presentation.thumbnail,
                                 bytes: size, copiedAt: Date()), at: 0)
        while items.count > maximumItems || items.reduce(0, { $0 + $1.bytes }) > maximumTotalBytes {
            items.removeLast()
        }
    }

    // Describe the captured bytes without calling a provider a second time.
    private func describe(_ source: [PasteboardPiece]) -> (title: String, detail: String, search: String, icon: String, thumbnail: NSImage?) {
        let fileURLs = source.compactMap { $0.values[NSPasteboard.PasteboardType.fileURL.rawValue] }
            .compactMap { String(data: $0, encoding: .utf8) }.compactMap(URL.init(string:))
        if !fileURLs.isEmpty {
            let names = fileURLs.map { $0.lastPathComponent.isEmpty ? $0.path : $0.lastPathComponent }
            let title = names.count == 1 ? names[0] : "\(names.count) files"
            let detail = names.count == 1 ? fileURLs[0].deletingLastPathComponent().path : names.joined(separator: ", ")
            return (title, detail, fileURLs.map(\.path).joined(separator: " "), "doc.on.doc", nil)
        }
        for item in source {
            if let data = item.values[NSPasteboard.PasteboardType.string.rawValue],
               let value = String(data: data, encoding: .utf8), !value.isEmpty {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let firstLine = String(clean.prefix(160).prefix { !$0.isNewline })
                let length = clean.count
                let multiline = clean.rangeOfCharacter(from: .newlines) != nil
                return (firstLine, multiline ? "\(length) characters · multiple lines" : "\(length) characters", clean, "text.alignleft", nil)
            }
        }
        for item in source {
            for type in ["public.png", "public.tiff", "public.jpeg", "public.heic"] {
                if let data = item.values[type], let image = NSImage(data: data) {
                    let dimensions = image.size
                    guard dimensions.width >= 0, dimensions.width < CGFloat(Int.max),
                          dimensions.height >= 0, dimensions.height < CGFloat(Int.max) else { continue }
                    return ("Image", "\(Int(dimensions.width)) × \(Int(dimensions.height))", "image", "photo", image)
                }
            }
        }
        // Keep document-only and styled data intact. Never render clipboard
        // HTML, load its resources, or send it over the companion link.
        let formats = [("com.adobe.pdf", "PDF document"), ("public.html", "HTML"),
                       ("public.rtf", "Rich text"), ("com.apple.flat-rtfd", "Rich text with attachments"),
                       ("public.url", "Link"), ("public.utf16-plain-text", "Text")]
        for (type, label) in formats where source.contains(where: { $0.values[type] != nil }) {
            return (label, "Original format", label, "doc.richtext", nil)
        }
        return ("Clipboard item", "Original format", "Clipboard item", "doc", nil)
    }

    @discardableResult func copy(_ item: HistoryItem) -> Bool {
        let original = board.changeCount
        guard original == lastChange else { checkClipboard(); return false }
        var pasteboardItems: [NSPasteboardItem] = []
        for piece in item.pieces {
            let result = NSPasteboardItem()
            for (type, data) in piece.values {
                guard result.setData(data, forType: NSPasteboard.PasteboardType(type)) else { return false }
            }
            if piece.offersTIFF, let png = piece.values[NSPasteboard.PasteboardType.png.rawValue] {
                guard result.setDataProvider(TIFFRepresentation(png: png), forTypes: [.tiff]) else { return false }
            }
            pasteboardItems.append(result)
        }
        guard !pasteboardItems.isEmpty, board.changeCount == original else { checkClipboard(); return false }
        board.clearContents()
        let success = board.writeObjects(pasteboardItems)
        // Restoring an entry should not be recorded as a new copy.
        lastChange = board.changeCount
        return success
    }

    func remove(_ item: HistoryItem) { items.removeAll { $0.id == item.id } }
    func clear() {
        finishRead(board.changeCount)
        notice = nil
        items.removeAll()
    }

    func togglePause() {
        finishRead(board.changeCount)
        notice = nil
        isPaused.toggle()
    }
}

private enum ClipKind: String, CaseIterable {
    case all = "All", text = "Text", images = "Images", files = "Files"
}

private extension HistoryItem {
    var kind: ClipKind {
        if thumbnail != nil { return .images }
        return pieces.contains { $0.values["public.file-url"] != nil || $0.values["com.adobe.pdf"] != nil } ? .files : .text
    }
}

// Only bounded previews cross the local link. Restoring the original formats
// stays in Clipboard History, so both interfaces share one list and pause state.
struct ClipListing: Codable {
    struct Entry: Codable, Identifiable {
        let id: UUID
        let kind: String
        let title: String
        let detail: String
        let preview: Data?
    }
    let paused: Bool
    let total: Int
    let newest: UUID?
    let entries: [Entry]
    var notice: String? = nil
}

@MainActor
private final class IslandClipboard {
    private let link = NotchLink()
    private var watching = false
    private var displayedSequence: Int?
    private var filterJob: Task<Set<UUID>?, Never>?
    private var generation = UUID()
    private var subscription: AnyCancellable?
    private var thumbnails: [UUID: Data] = [:]

    func start(_ store: ClipboardStore) {
        link.disconnected = { [weak self] in self?.stopWatching() }
        link.respond = { [weak self, weak store] action, argument in
            guard let store, let self else { return Data() }
            return self.request(action, argument, in: store)
        }
        link.list = { [weak self, weak store] query, reply in
            guard let self, let store else { reply(Data()); return }
            self.list(query, in: store, reply: reply)
        }
        subscription = store.$items.dropFirst().map { _ in () }
            .merge(with: store.$isPaused.dropFirst().map { _ in () })
            .merge(with: store.$notice.dropFirst().map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self, self.watching else { return }
                self.link.changed()
            }
        link.start()
    }

    private func stopWatching() {
        watching = false
        displayedSequence = nil
        filterJob?.cancel()
        filterJob = nil
        generation = UUID()
        thumbnails.removeAll()
    }

    private func thumbnail(_ item: HistoryItem) -> Data? {
        guard item.thumbnail != nil else { return nil }
        if let existing = thumbnails[item.id] { return existing }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 72] as CFDictionary
        for piece in item.pieces {
            for type in ["public.png", "public.tiff", "public.jpeg", "public.heic"] {
                guard let data = piece.values[type], let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
                      let small = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
                      small.count < 40_000 else { continue }
                thumbnails[item.id] = small
                return small
            }
        }
        return nil
    }

    // Only immutable display/search strings leave the main actor. The worker
    // never touches pasteboards, XPC, AppKit images or the mutable store.
    func list(_ query: String, in store: ClipboardStore, reply: @escaping @Sendable (Data) -> Void) {
        filterJob?.cancel()
        let ticket = UUID()
        generation = ticket
        watching = true
        store.checkClipboard()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { reply(request("list", "", in: store)); return }
        let text = store.items.map { ($0.id, $0.searchText, $0.title) }
        let worker = Task.detached(priority: .userInitiated) { () -> Set<UUID>? in
            var found: Set<UUID> = []
            for (id, value, title) in text {
                guard !Task.isCancelled else { return nil }
                if value.localizedCaseInsensitiveContains(term) ||
                    (title != value && title.localizedCaseInsensitiveContains(term)) { found.insert(id) }
            }
            return found
        }
        filterJob = worker
        Task { [weak self, weak store] in
            guard let found = await worker.value, let self, self.generation == ticket,
                  self.watching, let store else { reply(Data()); return }
            self.filterJob = nil
            store.checkClipboard()
            // A new copy or clear can arrive while filtering a large entry.
            // Never mark the new clipboard sequence displayed with stale IDs.
            if store.items.map(\.id) != text.map({ $0.0 }) {
                self.list(query, in: store, reply: reply)
                return
            }
            reply(self.request("list", "", in: store, matching: found))
        }
    }

    func request(_ action: String, _ argument: String, in store: ClipboardStore, matching: Set<UUID>? = nil) -> Data {
        if action == "setupStatus" {
            // Checking readiness must never inspect the contents or start a listing.
            if store.isPaused { return Data("paused".utf8) }
            switch store.access {
            case .denied: return Data("denied".utf8)
            case .ask: return Data("ask".utf8)
            case .standard, .allowed: break
            }
            return Data((store.hasRead ? "running" : "firstCopy").utf8)
        }
        if action == "close" { stopWatching(); return CompanionWire.ok }
        if action == "list" {
            watching = true
            store.checkClipboard()
            displayedSequence = store.lastChange
            let ids = Set(store.items.map(\.id))
            thumbnails = thumbnails.filter { ids.contains($0.key) }
            let term = argument.trimmingCharacters(in: .whitespacesAndNewlines)
            let rows: [ClipListing.Entry] = store.items.compactMap { item in
                if let matching, !matching.contains(item.id) { return nil }
                guard term.isEmpty || item.searchText.localizedCaseInsensitiveContains(term)
                    || item.title.localizedCaseInsensitiveContains(term) else { return nil }
                return .init(id: item.id, kind: item.kind.rawValue, title: String(item.title.prefix(160)),
                             detail: String(item.detail.prefix(120)), preview: thumbnail(item))
            }
            let listing = ClipListing(paused: store.isPaused, total: store.items.count,
                                      newest: store.items.first?.id, entries: rows, notice: store.notice)
            return (try? PropertyListEncoder().encode(listing)) ?? Data()
        }
        guard watching else { return Data() }
        switch action {
        case "pause", "resume":
            if store.isPaused != (action == "pause") { store.togglePause() }
        case "copy", "remove":
            guard let id = UUID(uuidString: argument), let item = store.items.first(where: { $0.id == id }) else { return Data() }
            if action == "copy" {
                store.checkClipboard()
                guard displayedSequence == store.lastChange, store.copy(item) else { return Data() }
                displayedSequence = store.lastChange
                store.copiedID = id
            } else { store.remove(item) }
        case "clear":
            store.checkClipboard()
            guard let first = store.items.first, argument == first.id.uuidString else { return Data() }
            store.clear()
        default: return Data()
        }
        return CompanionWire.ok
    }
}

#if !NOTCHISLAND_EMBEDDED
private final class Pointer: ObservableObject { @Published var inside = false }

private struct ClipRow: View {
    let item: HistoryItem
    let copied: Bool
    let copy: () -> Void
    let remove: () -> Void
    @StateObject private var pointer = Pointer()
    private var hovered: Bool { pointer.inside }

    var body: some View {
        let tint: Color = item.kind == .files ? .orange : .indigo
        HStack(spacing: 2) {
            Button(action: copy) {
                HStack(spacing: 11) {
                    Group {
                        if let image = item.thumbnail {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: item.kind == .files ? "folder.fill" : "text.alignleft")
                                .font(.system(size: 16, weight: .medium)).foregroundStyle(tint)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.system(size: 13, weight: .medium))
                            .lineLimit(2).multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            Text(item.copiedAt, style: .time).fixedSize()
                            Text("·")
                            Text(item.detail).lineLimit(1).truncationMode(.middle)
                        }.font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .foregroundColor(copied ? .green : hovered ? .accentColor : .secondary)
                        .frame(width: 26)
                }.padding(.vertical, 9).contentShape(Rectangle())
            }.help(copied ? "Copied" : "Copy again")
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary).frame(width: 26, height: 32).contentShape(Rectangle())
            }.help("Remove from history").accessibilityLabel("Remove from history")
        }
        .buttonStyle(.plain)
        .padding(.leading, 10).padding(.trailing, 5)
        .background((copied ? Color.green : Color.accentColor).opacity(copied || hovered ? 0.11 : 0),
                    in: RoundedRectangle(cornerRadius: 11))
        .onHover { pointer.inside = $0 }
    }
}

private struct HistoryView: View {
    @ObservedObject var store: ClipboardStore
    @FocusState private var searching: Bool

    private var filtered: [HistoryItem] {
        let term = store.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.items.filter {
            (store.filterKind == .all || $0.kind == store.filterKind) &&
            (term.isEmpty || $0.searchText.localizedCaseInsensitiveContains(term) || $0.title.localizedCaseInsensitiveContains(term))
        }
    }

    private func restore(_ item: HistoryItem) {
        store.copiedID = store.copy(item) ? item.id : nil
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard.fill").font(.system(size: 17))
                .foregroundStyle(.white).frame(width: 35, height: 35)
                .background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 11))
            Text("Clipboard History").font(.system(size: 17, weight: .semibold))
            Spacer()
            Button { store.togglePause() } label: {
                Label(store.isPaused ? "Resume" : "Pause", systemImage: store.isPaused ? "play.fill" : "pause.fill")
                    .labelStyle(.titleAndIcon).font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 11).frame(height: 28)
                    .background((store.isPaused ? Color.orange : Color.primary).opacity(store.isPaused ? 0.2 : 0.06), in: Capsule())
            }.buttonStyle(.plain)
            Menu {
                Button("Clear History", role: .destructive) { store.confirmClear = true }.disabled(store.items.isEmpty)
                Divider()
                Button("Quit Clipboard History") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 18))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More options")
        }
    }

    private var empty: some View {
        let narrowed = !store.search.isEmpty || store.filterKind != .all
        return VStack(spacing: 9) {
            Image(systemName: narrowed ? "magnifyingglass" : store.isPaused ? "pause.fill" : "doc.on.clipboard")
                .font(.system(size: 26)).foregroundStyle(Color.accentColor)
                .frame(width: 62, height: 62).background(Color.accentColor.opacity(0.1), in: Circle())
                .padding(.bottom, 5)
            Text(narrowed ? "No matching items" : store.isPaused ? "History paused" : "Nothing copied yet")
                .font(.system(size: 15, weight: .semibold))
            if narrowed {
                Button("Reset filters") { store.filterKind = .all; store.search = "" }.buttonStyle(.link)
            } else {
                Text(store.isPaused ? "Resume to save new copies." : "Copy text, an image, or a file with ⌘C.")
                    .foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        let results = filtered
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                header
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search history", text: $store.search)
                        .textFieldStyle(.plain).focused($searching)
                        .onSubmit { if let first = results.first { restore(first) } }
                    if !store.search.isEmpty {
                        Button { store.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).help("Clear search")
                    } else if let _ = results.first {
                        Text("↩ Copy first").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 12).frame(height: 37)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(searching ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.12)))
                Picker("Filter history", selection: $store.filterKind) {
                    ForEach(ClipKind.allCases, id: \.self) { type in Text(type.rawValue).tag(type) }
                }.pickerStyle(.segmented).labelsHidden()
            }.padding(17)
            Divider()
            if results.isEmpty { empty } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { item in
                            if item.id != results.first?.id { Divider().padding(.leading, 59) }
                            ClipRow(item: item, copied: store.copiedID == item.id,
                                    copy: { restore(item) }, remove: { store.remove(item) })
                        }
                    }.padding(7)
                }.id(store.filterKind)
            }
            Divider()
            HStack(spacing: 6) {
                Circle().fill(store.isPaused ? Color.orange : .green).frame(width: 7, height: 7)
                Text(store.isPaused ? "Paused" : "Recording")
                Text("·  \(store.items.count)/50").monospacedDigit()
                Spacer()
                if store.copiedID != nil {
                    Label("Copied", systemImage: "checkmark").foregroundStyle(.primary)
                } else {
                    Label("Clears on quit", systemImage: "clock")
                }
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 18).frame(height: 36)
        }
        .frame(width: 410, height: 510)
        .onAppear { searching = true }
        .task(id: store.copiedID) {
            guard store.copiedID != nil else { return }
            do { try await Task.sleep(nanoseconds: 1_500_000_000); store.copiedID = nil } catch {}
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $store.confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { store.clear(); store.filterKind = .all; store.search = "" }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes saved items and leaves the system clipboard unchanged.") }
    }
}

#endif

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    #if !NOTCHISLAND_EMBEDDED
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    #endif
    private var store: ClipboardStore!
    private let island = IslandClipboard()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        store = ClipboardStore()
        island.start(store)
        #if !NOTCHISLAND_EMBEDDED
        popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 410, height: 510)
        popover.contentViewController = NSHostingController(rootView: HistoryView(store: store))
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Clipboard History")
        statusItem.button?.toolTip = "Clipboard History"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        #endif
    }

    #if !NOTCHISLAND_EMBEDDED
    @objc private func togglePopover() {
        if popover.isShown { popover.performClose(nil) }
        else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
    #endif
}

@main
private struct ClipboardHistoryApp {
    static func main() {
        let application = NSApplication.shared
        if CommandLine.arguments.contains("--self-test") {
            runSelfTests()
            return
        }
        // A previously installed login item may launch at the same time as
        // the island. Let the older instance keep the in-memory session.
        if let id = Bundle.main.bundleIdentifier {
            let current = NSRunningApplication.current
            let duplicate = NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { other in
                guard other.processIdentifier != current.processIdentifier, !other.isTerminated else { return false }
                let a = other.launchDate ?? .distantPast
                let b = current.launchDate ?? .distantPast
                return a == b ? other.processIdentifier < current.processIdentifier : a < b
            }
            if duplicate { return }
        }
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
        _ = delegate
    }
}


@MainActor
private func runSelfTests() {
    let board = NSPasteboard(name: NSPasteboard.Name("com.local.clipboardhistory.test." + UUID().uuidString))
    defer { board.releaseGlobally() }
    func write(_ entries: [NSPasteboardItem]) {
        board.clearContents()
        precondition(board.writeObjects(entries))
    }
    func text(_ value: String) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        precondition(item.setString(value, forType: .string))
        return item
    }
    do {
        final class Pending { var first = true }
        let stage = Pending()
        let delayed = ClipboardStore(board: board, startPolling: false, policy: { _ in .allowed }, read: { board in
            if stage.first {
                stage.first = false
                let placeholder = NSPasteboardItem()
                precondition(placeholder.setData(Data(), forType: .string))
                return [board.pasteboardItems![0], placeholder]
            }
            return board.pasteboardItems
        })
        write([text("ready"), text("published later")])
        delayed.checkClipboard()
        precondition(delayed.items.isEmpty && delayed.lastChange != board.changeCount)
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        delayed.checkClipboard()
        precondition(delayed.items.first?.pieces.count == 2 && delayed.notice == nil)
        precondition(delayed.copy(delayed.items[0]))
        precondition(board.pasteboardItems?.compactMap { $0.string(forType: .string) } == ["ready", "published later"])
        let unknown = NSPasteboardItem()
        precondition(unknown.setString("opaque", forType: .init("local.notcha.fixture")))
        write([text("known"), unknown])
        delayed.checkClipboard()
        precondition(delayed.items.count == 1 && delayed.notice?.contains("Incomplete") == true)
        precondition(board.pasteboardItems?.count == 2 && board.string(forType: .string) == "known")
        let long = String(repeating: "a", count: 1024) + "tail"
        write([text(long)])
        delayed.checkClipboard()
        let latest = delayed.items[0]
        precondition(latest.title.count == 160 && !latest.detail.contains("multiple lines"))
        precondition(latest.searchText.hasSuffix("tail") && delayed.copy(latest))
        precondition(board.string(forType: .string) == long)
        print("PASS: delayed selection, unsupported member, complete restore and bounded title with searchable tail")
    }
    do {
        final class DelayedRead {
            var attempts = 0
            var access: ClipboardStore.Access = .denied
        }
        let state = DelayedRead()
        let delayed = ClipboardStore(board: board, startPolling: false, policy: { _ in state.access }, read: {
            state.attempts += 1
            return state.attempts < 3 ? nil : $0.pasteboardItems
        })
        write([text("pending permission")])
        let pending = board.changeCount
        delayed.checkClipboard()
        precondition(!delayed.hasRead && state.attempts == 0 && delayed.lastChange != pending)
        state.access = .ask
        delayed.checkClipboard()
        delayed.checkClipboard()
        precondition(state.attempts == 1 && !delayed.hasRead)
        state.access = .allowed
        delayed.checkClipboard()
        precondition(state.attempts == 2 && !delayed.hasRead)
        RunLoop.main.run(until: Date().addingTimeInterval(0.115))
        delayed.checkClipboard()
        precondition(delayed.hasRead && delayed.items.first?.title == "pending permission")
        precondition(state.attempts == 3 && delayed.lastChange == pending && delayed.notice == nil)
        print("PASS: denied and ask modes avoid extra reads, first available copy recovered after approval")
    }
    do {
        let publishing = ClipboardStore(board: board, startPolling: false)
        board.clearContents()
        publishing.checkClipboard()
        precondition(publishing.lastChange != board.changeCount)
        precondition(board.setString("published later", forType: .string))
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        publishing.checkClipboard()
        precondition(publishing.items.first?.title == "published later")
        print("PASS: an empty pasteboard can still receive data during the publication grace period")
    }
    write([text("before launch")])
    let store = ClipboardStore(board: board, startPolling: false)
    store.checkClipboard()
    precondition(store.items.isEmpty, "pre-launch clipboard should not be captured")
    write([text("hello clipboard")])
    store.checkClipboard()
    precondition(store.items.count == 1 && store.items[0].title == "hello clipboard", "text capture")
    store.copy(store.items[0])
    store.checkClipboard()
    precondition(store.items.count == 1, "restored item must not be recaptured")
    let secret = text("secret")
    secret.setString("1", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    write([secret])
    store.checkClipboard()
    precondition(store.items.count == 1, "concealed item must be skipped")
    store.togglePause()
    write([text("paused secret")])
    store.togglePause()
    store.checkClipboard()
    precondition(store.items.count == 1, "resuming before polling must not capture a paused copy")
    let firstFile = NSPasteboardItem()
    let secondFile = NSPasteboardItem()
    firstFile.setString("file:///tmp/one.txt", forType: .fileURL)
    secondFile.setString("file:///tmp/two.txt", forType: .fileURL)
    write([firstFile, secondFile])
    store.checkClipboard()
    precondition(store.items.count == 2 && store.items[0].title == "2 files", "multiple file capture")
    store.copy(store.items[0])
    precondition(board.pasteboardItems?.count == 2, "multiple file restoration")
    store.clear()
    store.checkClipboard()
    precondition(store.items.isEmpty, "clear should remain clear")
    write([text(String(repeating: "x", count: 9 * 1024 * 1024))])
    store.checkClipboard()
    precondition(store.items.isEmpty, "large items must be skipped")
    for index in 0..<55 {
        write([text("item \(index)")])
        store.checkClipboard()
    }
    precondition(store.items.count == 50 && store.items.first?.title == "item 54", "history limit")
    let bridge = IslandClipboard()
    func command(_ action: String, _ argument: String = "") -> Data {
        bridge.request(action, argument, in: store)
    }
    func listing(_ filter: String = "") -> ClipListing {
        try! PropertyListDecoder().decode(ClipListing.self, from: command("list", filter))
    }
    precondition(command("clear", store.items.first!.id.uuidString).isEmpty)
    let page = listing("item 54")
    precondition(page.entries.count == 1 && page.total == 50)
    let chosen = page.entries[0].id.uuidString
    precondition(command("copy", chosen) == CompanionWire.ok && board.string(forType: .string) == "item 54")
    precondition(command("pause") == CompanionWire.ok && listing().paused)
    write([text("private")]); store.checkClipboard()
    precondition(listing("private").entries.isEmpty)
    precondition(command("resume") == CompanionWire.ok && !listing().paused)
    precondition(command("remove", chosen) == CompanionWire.ok && listing().total == 49)
    precondition(command("clear", chosen).isEmpty && store.items.count == 49)
    let imageData = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 90, pixelsHigh: 100, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let photo = NSPasteboardItem()
    photo.setData(imageData.representation(using: .png, properties: [:])!, forType: .png)
    write([photo]); store.checkClipboard()
    precondition(listing().entries.first?.preview != nil)
    precondition(command("clear", listing().newest!.uuidString) == CompanionWire.ok && store.items.isEmpty)
    precondition(command("close") == CompanionWire.ok && command("pause").isEmpty)
    write([text("one")])
    precondition(listing().entries.first?.title == "one")
    let oldID = store.items.first!.id.uuidString
    write([text("two")])
    precondition(command("copy", oldID).isEmpty)
    precondition(board.string(forType: .string) == "two" && listing().total == 2)
    board.clearContents()
    precondition(command("copy", oldID).isEmpty, "Do not overwrite a copy that might still be publishing")
    for delay in [0.10, 0.18, 0.26] {
        RunLoop.main.run(until: Date().addingTimeInterval(delay))
        store.checkClipboard()
    }
    precondition(listing().total == 2 && command("copy", oldID) == CompanionWire.ok)
    precondition(board.string(forType: .string) == "one")
    print("PASS: restore from history after a stable empty clipboard")
    write([text("three")])
    precondition(listing().entries.first?.title == "three")
    let html = NSPasteboardItem()
    html.setData(Data("<b>sample</b>".utf8), forType: .html)
    write([html])
    precondition(listing().entries.first?.title == "HTML")
    let pdf = NSPasteboardItem()
    pdf.setData(Data("%PDF-placeholder".utf8), forType: .pdf)
    write([pdf])
    precondition(listing().entries.first?.title == "PDF document")
    write([text(String(repeating: "x", count: 9 * 1024 * 1024))])
    precondition(listing().notice?.contains("8 MiB") == true)
    store.clear()
    #if CLIP_INTEGRATION
    for (width, height) in [(480, 300), (3024, 1964), (3840, 2160)] {
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        memset(pixels.bitmapData!, 0x9f, pixels.bytesPerRow * height)
        let png = pixels.representation(using: .png, properties: [:])!
        let payload = ImagePayload.decode(png)!
        precondition(payload.write(to: board) != nil)
        let row = listing()
        precondition(row.total == 1 && row.entries[0].preview != nil && row.notice == nil)
        precondition(store.items[0].bytes == payload.png.count)
        precondition(command("copy", row.newest!.uuidString) == CompanionWire.ok && board.data(forType: .png) == png)
        precondition(NSImage(pasteboard: board) != nil)
        let tiff = board.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0) }
        precondition(tiff?.pixelsWide == width && tiff?.pixelsHigh == height)
        precondition(store.items[0].bytes == png.count)
        store.clear()
    }
    print("PASS: SnapPaste → private pasteboard → History → PNG and on-demand TIFF for small, Retina and 4K images")
    @MainActor final class SearchResults {
        var page: ClipListing?
        var superseded = false
    }
    let results = SearchResults()
    let block = String(repeating: "s", count: 1_000_000)
    for index in 0..<28 {
        autoreleasepool { write([text("fixture-\(index)\n" + block)]); store.checkClipboard() }
    }
    precondition(store.items.count == 28)
    bridge.list("superseded", in: store) { data in
        Task { @MainActor in results.superseded = data.isEmpty }
    }
    bridge.list("arrival", in: store) { data in
        Task { @MainActor in results.page = try? PropertyListDecoder().decode(ClipListing.self, from: data) }
    }
    write([text("arrival")])
    store.checkClipboard()
    precondition(store.items.first?.title == "arrival")
    let until = Date().addingTimeInterval(8)
    repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    while (!results.superseded || results.page == nil) && Date() < until
    precondition(results.superseded && results.page?.entries.map(\.title) == ["arrival"])
    store.clear()
    print("PASS: copy during 28 MB of asynchronous filtering, stale search canceled and latest results delivered")
    #endif
    print("PASS: immediate listing, stale copy protection, HTML, PDF and oversized-item notice")
    print("PASS: notch search, copy, pause, remove, stale clear rejection, thumbnails, clear and close")
    print("PASS: isolated pasteboard capture, restore, sensitive marker, pause, files, clear, size and history limits")
}
