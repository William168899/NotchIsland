import AppKit
import SwiftUI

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

enum HistoryFilter: String, CaseIterable {
    case all = "All", text = "Text", images = "Images", files = "Files"

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .text: return "text.alignleft"
        case .images: return "photo"
        case .files: return "folder"
        }
    }
}

@MainActor
final class ClipboardBrowser: ObservableObject {
    @Published private(set) var listing: ClipListing?
    @Published var search = ""
    @Published var filter = HistoryFilter.all
    @Published private(set) var message: String?
    @Published private(set) var refreshing = false
    @Published private(set) var copied: UUID?
    @Published var clearing: UUID?
    private var refresh: Task<Void, Never>?
    private var generation = 0
    private var active = false
    private var copying = false
    private var flashID = UUID()
    private var loadedSearch = ""
    private var session = UUID()
    private var send: ((String, String, @escaping (Data?) -> Void) -> Void)?

    var rows: [ClipListing.Entry] {
        guard loadedSearch == search else { return [] }
        return listing?.entries.filter { filter == .all || $0.kind == filter.rawValue } ?? []
    }

    func begin(send: @escaping (String, String, @escaping (Data?) -> Void) -> Void) {
        self.send = send
        active = true
        reload()
    }

    func end() {
        active = false
        copying = false
        session = UUID()
        cancelRefresh()
        send?("close", "") { _ in }
        send = nil
        listing = nil
        clearing = nil
        copied = nil
        message = nil
        search = ""
        loadedSearch = ""
    }

    private func cancelRefresh() {
        generation &+= 1
        refresh?.cancel()
        refresh = nil
        refreshing = false
    }

    private func showFailure(_ message: String) {
        cancelRefresh()
        // The header derives Pause and Clear from this snapshot. Drop it
        // along with any pending confirmation or success indicator.
        listing = nil
        clearing = nil
        copied = nil
        self.message = message
    }

    func historyChanged() {
        // A rejected copy can itself trigger a change notification. Leave
        // its explanation visible until the user presses Refresh.
        if message == nil { reload() }
    }

    func reload(debounce: Bool = false) {
        guard active else { return }
        refresh?.cancel()
        refreshing = true
        generation &+= 1
        let ticket = generation
        let query = search
        refresh = Task { [weak self] in
            if debounce {
                do { try await Task.sleep(for: .milliseconds(95)) } catch { return }
            }
            guard let self, self.active, self.generation == ticket, !Task.isCancelled else { return }
            self.send?("list", String(query.prefix(256))) { [weak self] data in
                guard let self, self.generation == ticket, self.active, self.search == query else { return }
                self.refreshing = false
                guard let data, let page = try? PropertyListDecoder().decode(ClipListing.self, from: data) else {
                    self.showFailure("Couldn’t load history. Try again.")
                    return
                }
                self.message = nil
                if self.clearing != page.newest { self.clearing = nil }
                self.loadedSearch = query
                self.listing = page
            }
        }
    }

    func perform(_ action: String, id: UUID? = nil, afterCopy: @escaping () -> Void = {}) {
        guard active, !copying else { return }
        copying = action == "copy"
        let current = session
        send?(action, id?.uuidString ?? "") { [weak self] data in
            guard let self, self.active, current == self.session else { return }
            if action == "copy" { self.copying = false }
            guard data == CompanionWire.ok else {
                self.showFailure(action == "copy" ? "Couldn’t copy this item. Refresh and try again."
                                                  : "History changed. Refresh and try again.")
                return
            }
            if action == "copy" {
                self.copied = id
                let ticket = UUID()
                self.flashID = ticket
                afterCopy()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                    guard let self, self.active, current == self.session, ticket == self.flashID else { return }
                    self.copied = nil
                }
            } else {
                self.clearing = nil
                self.reload()
            }
        }
    }
}

// SnapPaste owns file watching, approvals and pasteboard writes. Use its
// built-in copy and the macOS screenshot toolbar, preserving the user's save location.
@MainActor
enum SnapPasteTool {
    private static let tool = IslandTool.snapPaste
    static var application: URL? { tool.runningURL ?? tool.installed }
    static var running: Bool { tool.runningURL != nil }
    static func open(background: Bool, completion: @escaping @MainActor @Sendable (Bool) -> Void = { _ in }) {
        guard let url = application else { completion(false); return }
        if background && running { completion(true); return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = !background
        config.addsToRecentItems = false
        if !background && !running { config.arguments = ["--show-setup"] }
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            DispatchQueue.main.async { completion(error == nil) }
        }
    }

    static func screenshot() {
        // Wait for the notch to collapse before presenting the system picker.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.screenshot.launcher") {
                NSWorkspace.shared.open(url)
            } else { NSSound.beep() }
        }
    }
}

struct SnapPastePresentation: Equatable {
    let status: String
    let instructions: String
    let canCapture: Bool

    init(connected: Bool, starting: Bool, failed: Bool, tool: ToolSetupStatus) {
        canCapture = connected && tool.folder == .ready
        if !connected {
            status = starting ? "Connecting…" : failed ? "Offline" : "Off"
            instructions = starting ? "Waiting for the built-in screenshot tool." : failed
                ? "Quit any separate SnapPaste app, then try again. If it stays offline, run Notcha Setup."
                : "Choose Enable to copy new screenshots and keep the original files. SnapPaste will start with the island."
            return
        }
        switch tool.folder {
        case .ready where tool.copyFailed:
            status = "Copy failed"
            instructions = "The folder is connected. Open Setup to retry the last copy, or take another screenshot."
        case .ready:
            status = "Ready"
            instructions = "Press ⇧⌘4 and drag. Once the screenshot saves, paste with ⌘V."
        case .folder:
            status = "Folder access"
            instructions = "Click Setup → Choose Folder and select the folder in ⇧⌘5 → Options → Save to."
        case .destination:
            status = "Save to folder"
            instructions = "Press ⇧⌘5. In Options → Save to, choose a folder, then press Escape."
        case .paused:
            status = "Paused"
            instructions = "Click Setup → Resume to copy new screenshots again."
        case .starting:
            status = "Checking…"
            instructions = "Allow access to the screenshot folder if macOS asks."
        case nil:
            status = failed ? "No response" : "Checking…"
            instructions = failed ? "Save temporary work, quit any older SnapPaste and reopen the built-in tool." : "Use Setup to check the screenshot folder."
        }
    }
}

private struct SnapPastePanel: View {
    @ObservedObject var center: CompanionCenter
    let capture: () -> Void
    let images: () -> Void
    @LyricState private var tool = ToolSetupStatus()
    @LyricState private var failed = false
    @LyricState private var polling = false
    @LyricState private var token = UUID()
    private var connected: Bool { center.online.contains(.snapPaste) }
    private var starting: Bool { center.starting.contains(.snapPaste) }
    private var state: SnapPastePresentation {
        SnapPastePresentation(connected: connected, starting: starting, failed: failed || center.problems[.snapPaste] != nil, tool: tool)
    }

    private func refresh() {
        guard connected, !polling else { return }
        polling = true
        let id = token
        center.send(.snapPaste, "setupStatus") { data in
            guard id == token else { return }
            polling = false
            tool.update(.snapPaste, response: data)
            failed = tool.folder == nil
        }
    }

    private func configure() {
        let id = token
        failed = false
        func show() {
            center.send(.snapPaste, "setup") { result in
                if result != CompanionWire.ok { SnapPasteTool.open(background: false) }
            }
        }
        if connected { show(); return }
        center.enableForSetup(.snapPaste) { ok in
            guard id == token else { return }
            failed = !ok
            if ok { show() }
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "viewfinder.rectangular")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.cyan)
                .frame(width: 66, height: 60)
                .background(.cyan.opacity(0.11), in: RoundedRectangle(cornerRadius: 18))
            VStack(spacing: 6) {
                HStack(spacing: 7) {
                    Text("SnapPaste").font(.system(size: 17, weight: .semibold))
                    Text(state.status).font(.caption.bold())
                        .foregroundStyle(state.canCapture && !tool.copyFailed ? Color.mint : .orange)
                }
                Text(state.instructions)
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(2)
            }
            HStack(spacing: 8) {
                Button(action: capture) { Label("Screenshot…", systemImage: "camera.viewfinder") }
                    .disabled(!state.canCapture)
                    .padding(.horizontal, 13).frame(height: 33)
                    .background(.cyan.opacity(0.16), in: Capsule()).foregroundStyle(.cyan)
                Button(action: images) { Label("Images", systemImage: "photo") }
                    .padding(.horizontal, 12).frame(height: 33)
                    .background(.white.opacity(0.09), in: Capsule())
                Button(action: configure) {
                    Label(connected ? "Setup" : failed ? "Retry" : "Enable", systemImage: "gearshape")
                }
                .disabled(starting)
                .padding(.horizontal, 12).frame(height: 33)
                .background(.white.opacity(0.09), in: Capsule())
            }
            .font(.system(size: 12, weight: .semibold))
            .buttonStyle(PressStyle())
            Spacer(minLength: 0)
        }
        .onDisappear { token = UUID(); polling = false }
        .task(id: connected) {
            token = UUID()
            polling = false
            tool.update(.snapPaste, response: nil)
            guard connected else { return }
            while !Task.isCancelled {
                refresh()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }
}


struct ClipboardPage: View {
    @ObservedObject var center: CompanionCenter
    @Binding var pinned: Bool
    let back: () -> Void
    let capture: () -> Void
    let copied: () -> Void
    @LyricState private var snapPaste = false

    private func didCopy() {
        typing = false
        copied()
    }
    @StateObject private var browser = ClipboardBrowser()
    @FocusState private var typing: Bool
    @LyricState private var waiting = false
    @LyricState private var opening = UUID()

    private var connected: Bool { center.online.contains(.clipboard) }

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Button(action: back) { Label("Back", systemImage: "chevron.left").frame(height: 27) }
                Spacer()
                Button { pinned.toggle() } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Color.cyan : .white)
                        .frame(width: 24, height: 27).contentShape(Rectangle())
                }
                .help(pinned ? "Unpin to close after copying" : "Keep open while you paste")
                .accessibilityLabel(pinned ? "Unpin clipboard" : "Pin clipboard")
                if let page = browser.listing, !snapPaste {
                    Button { browser.perform(page.paused ? "resume" : "pause") } label: {
                        Image(systemName: page.paused ? "play.fill" : "pause.fill")
                            .foregroundStyle(page.paused ? .orange : .white)
                            .frame(width: 24, height: 27).contentShape(Rectangle())
                    }
                    .help(page.paused ? "Resume recording" : "Pause recording")
                    .accessibilityLabel(page.paused ? "Resume recording" : "Pause recording")
                    Button { browser.clearing = page.newest } label: {
                        Image(systemName: "trash").frame(width: 24, height: 27).contentShape(Rectangle())
                    }
                    .disabled(page.total == 0)
                    .help("Clear history").accessibilityLabel("Clear history")
                }
            }
            .buttonStyle(PressStyle())
            .overlay {
                HStack(spacing: 3) {
                    ForEach([false, true], id: \.self) { isSnap in
                        Button {
                            browser.clearing = nil
                            snapPaste = isSnap
                        } label: {
                            Label(isSnap ? "SnapPaste" : "History", systemImage: isSnap ? "viewfinder" : "doc.on.clipboard.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isSnap == snapPaste ? .white : .white.opacity(0.65))
                                .padding(.horizontal, 10).frame(height: 25)
                                .background(.white.opacity(isSnap == snapPaste ? 0.15 : 0), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .accessibilityAddTraits(isSnap == snapPaste ? .isSelected : [])
                    }
                }
                .padding(2).background(.black.opacity(0.25), in: Capsule())
            }

            if snapPaste {
                SnapPastePanel(center: center, capture: capture, images: {
                    browser.search = ""
                    browser.filter = .images
                    snapPaste = false
                })
            } else if !connected {
                connectionState
            } else if let message = browser.message {
                VStack(spacing: 12) {
                    Text(message).foregroundStyle(.secondary)
                    Button("Refresh") { browser.reload() }.bold()
                }.frame(maxHeight: .infinity)
            } else if let id = browser.clearing {
                VStack(spacing: 12) {
                    Image(systemName: "trash").font(.title).foregroundStyle(.red)
                    Text("Clear all clipboard history?").font(.headline)
                    Text("Your current clipboard will stay as it is.").foregroundStyle(.secondary)
                    HStack(spacing: 20) {
                        Button("Cancel") { browser.clearing = nil }
                        Button("Clear History") { browser.perform("clear", id: id) }.foregroundStyle(.red)
                    }.fontWeight(.semibold).padding(.top, 4)
                }.frame(maxHeight: .infinity)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search history", text: $browser.search)
                        .textFieldStyle(.plain)
                        .focused($typing)
                        .onSubmit {
                            if !browser.refreshing, let first = browser.rows.first { browser.perform("copy", id: first.id, afterCopy: didCopy) }
                        }
                    if !browser.search.isEmpty {
                        Button { browser.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                    }
                    if browser.listing?.paused == true {
                        Label("Paused", systemImage: "pause.fill").font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 11).frame(height: 32)
                .background(IslandInset(shape: RoundedRectangle(cornerRadius: 11)))
                .task { await Task.yield(); typing = true }
                HistoryFilters(selection: $browser.filter)
                if let notice = browser.listing?.notice {
                    Text(notice).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
                if browser.listing == nil {
                    ProgressView().controlSize(.small).frame(maxHeight: .infinity)
                } else {
                    HistoryResults(rows: browser.rows, copied: browser.copied,
                                   paused: browser.listing?.paused == true,
                                   filtered: !browser.search.isEmpty || browser.filter != .all,
                                   copy: { browser.perform("copy", id: $0, afterCopy: didCopy) },
                                   remove: { browser.perform("remove", id: $0) })
                        .id(browser.filter)
                        .disabled(browser.refreshing)
                }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 21).padding(.bottom, 15)
        .onAppear { if connected { begin() } else if center.startsClipboard { connect() } }
        .onChange(of: connected) { _, live in
            if live { begin() } else { browser.end(); waiting = false }
        }
        .onChange(of: center.clipboardRevision) { _, _ in browser.historyChanged() }
        .onChange(of: browser.search) { _, query in
            if query.count > 256 { browser.search = String(query.prefix(256)) }
            browser.reload(debounce: true)
        }
        .onDisappear { opening = UUID(); browser.end() }
    }

    private func begin() {
        waiting = false
        opening = UUID()
        browser.begin { action, argument, done in center.send(.clipboard, action, argument, done: done) }
    }

    private func connect() {
        let token = UUID()
        opening = token
        waiting = true
        let completion: (Bool) -> Void = { ok in
            if opening == token && !ok { waiting = false }
        }
        if center.startsClipboard { center.launch(.clipboard, completion: completion) }
        else { center.enableForSetup(.clipboard, completion: completion) }
    }

    private var connectionState: some View {
        VStack(spacing: 12) {
            if waiting {
                ProgressView().controlSize(.small)
                Text("Connecting to Clipboard History…")
            } else {
                Image(systemName: "doc.on.clipboard").font(.system(size: 26))
                Text(center.startsClipboard ? "Clipboard History is offline" : "Turn on Clipboard History").font(.headline)
                Text(center.problems[.clipboard] ?? (center.startsClipboard
                     ? "Quit any separate Clipboard History app, then click Reconnect. If it stays offline, run Notcha Setup again."
                     : "Remember your next 50 copies in memory. History clears when you quit and starts again with the island."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(center.startsClipboard ? "Reconnect" : "Enable", action: connect).bold().padding(.horizontal, 14).frame(height: 30)
                    .background(IslandInset(shape: Capsule(), highlighted: true))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HistoryFilters: View {
    @Binding var selection: HistoryFilter
    var body: some View {
        HStack(spacing: 5) {
            ForEach(HistoryFilter.allCases, id: \.self) { option in
                let active = selection == option
                Button { selection = option } label: {
                    Label(option.rawValue, systemImage: option.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(active ? 1 : 0.69))
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background { if active { IslandInset(shape: Capsule(), highlighted: true) } }
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}

struct HistoryResults: View {
    let rows: [ClipListing.Entry]
    let copied: UUID?
    let paused: Bool
    let filtered: Bool
    let copy: (UUID) -> Void
    let remove: (UUID) -> Void

    var body: some View {
        if rows.isEmpty {
            VStack(spacing: 9) {
                Image(systemName: filtered ? "magnifyingglass" : paused ? "pause.circle" : "doc.on.clipboard")
                    .font(.system(size: 23)).foregroundStyle(.secondary)
                Text(filtered ? "No matching items" : paused ? "History paused" : "Nothing copied yet").bold()
                if !filtered {
                    Text(paused ? "Resume to save new copies." : "Copy text, an image or a file with ⌘C.")
                        .foregroundStyle(.secondary)
                }
            }.frame(maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 4) {
                    ForEach(rows) { item in
                        HistoryEntryRow(item: item, isCopied: item.id == copied,
                                        copy: { copy(item.id) }, remove: { remove(item.id) })
                    }
                }
            }
        }
    }
}

private struct HistoryEntryRow: View {
    let item: ClipListing.Entry
    let isCopied: Bool
    let copy: () -> Void
    let remove: () -> Void
    @LyricState private var hovered = false

    var body: some View {
        let kind = HistoryFilter(rawValue: item.kind) ?? .text
        let tint: Color = kind == .images ? .purple : kind == .files ? .cyan : .mint
        HStack(spacing: 5) {
            Button(action: copy) {
                HStack(spacing: 10) {
                    Group {
                        if let data = item.preview, let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: kind.symbol).foregroundStyle(tint)
                                .frame(width: 32, height: 32).background(tint.opacity(0.13))
                        }
                    }
                    .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(verbatim: item.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isCopied ? "checkmark.circle.fill" : "doc.on.doc")
                        .foregroundStyle(isCopied ? Color.mint : .white.opacity(hovered ? 0.92 : 0.46))
                }
                .frame(height: 43).contentShape(Rectangle())
            }
            .accessibilityLabel("Copy \(item.title)").help("Copy to clipboard")
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(hovered ? 0.88 : 0.44))
                    .frame(width: 24, height: 31).contentShape(Rectangle())
            }
            .accessibilityLabel("Remove \(item.title) from history").help("Remove from history")
        }
        .padding(.leading, 8).padding(.trailing, 5)
        .background(.white.opacity(hovered ? 0.12 : 0.045), in: RoundedRectangle(cornerRadius: 11))
        .onHover { hovered = $0 }
    }
}
