import AppKit
import SwiftUI

typealias ViewState<Value> = SwiftUI.State<Value>

struct StudyMenu: View {
    @ObservedObject var practice: PreviewPractice
    let state: StudyMenuState
    let openStudyWindow: () -> Void
    let openSettings: () -> Void
    let captureFromMenu: () -> Void
    let clear: () -> Void
    let cancel: () -> Void
    let quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            if case .idle = state {
                if !practice.hasPermission && practice.globalShortcutsEnabled {
                    Button {
                        practice.settingsSection = .general
                        openSettings()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "viewfinder")
                            Text("Set up screen reading").fontWeight(.medium)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .foregroundStyle(StudyColor.accent)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(StudyColor.iconWell, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 13).padding(.bottom, 7)
                }
            } else {
                result
                    .background(StudyColor.paper, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(StudyColor.line, lineWidth: 0.75) }
                    .padding(.horizontal, 13)
                    .padding(.bottom, 7)
            }
            actions
            rule
            footer
        }
        .frame(width: 370)
        .foregroundStyle(StudyColor.ink)
        .background(StudyColor.desk)
        .tint(StudyColor.accent)
        .onAppear { practice.refreshPermission() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "book.closed.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 33, height: 33)
                .background(StudyColor.brand, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text("Margin Study")
                .font(.system(size: 20, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(MenuButtonStyle())
            .accessibilityLabel("Settings")
            .help("Settings")
        }
        .padding(.leading, 17)
        .padding(.trailing, 13)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var result: some View {
        switch state {
        case .idle:
            EmptyView()
        case .working(let label, let selecting):
            HStack(spacing: 10) {
                if selecting {
                    Image(systemName: "viewfinder").foregroundStyle(StudyColor.accent)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(label).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Cancel", action: cancel).buttonStyle(MenuButtonStyle())
            }
            .padding(14)
        case .failure(let message, let permission, let plan):
            VStack(alignment: .leading, spacing: 10) {
                PanelHeading(label: permission ? "Screen Recording" : (plan?.heading ?? "Needs attention"),
                             symbol: "exclamationmark.circle", isWarning: true, clear: clear)
                Text(message).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                if permission {
                    Button("Allow Screen Recording…") { practice.requestPermission() }
                } else if let plan {
                    PlanRecovery(error: plan, plan: practice.plan) {
                        practice.settingsSection = .answers
                        openSettings()
                    }
                } else {
                    Button("Open settings") {
                        practice.settingsSection = practice.provider == .openAI ? .answers : .general
                        openSettings()
                    }
                }
            }
            .padding(14)
        case .needsContext(let detail, let image):
            VStack(alignment: .leading, spacing: 10) {
                PanelHeading(label: "More context needed", symbol: "viewfinder", isWarning: true, clear: clear)
                BoundedText(image: image) { ReadableText(detail) }
                Button(practice.canCaptureFromMenu ? "Select area again" : "Import an image") {
                    captureFromMenu()
                }
            }
            .padding(14)
        case .result(let answer, let image):
            AnswerPanel(answer: answer, image: image, clear: clear)
                .id(answer.fullText)
        }
    }

    private var actions: some View {
        let canCapture = practice.canCaptureFromMenu
        let shortcuts = practice.globalShortcutsEnabled && canCapture
        return MenuRow(title: canCapture ? "Select an area" : "Import an image",
                       symbol: canCapture ? "viewfinder" : "photo",
                       shortcut: shortcuts ? practice.regionShortcut : "", action: captureFromMenu)
        .padding(.horizontal, 9)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        HStack {
            Button(action: openStudyWindow) {
                Label("Open study window", systemImage: "macwindow")
            }
            .accessibilityLabel("Open Margin Study")
            Spacer()
            Button("Quit", action: quit)
                .accessibilityLabel("Quit Margin Study")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(StudyColor.muted)
        .buttonStyle(MenuButtonStyle())
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

private var rule: some View {
    Rectangle().fill(StudyColor.line).frame(height: 1).accessibilityHidden(true)
}

private struct AnswerPanel: View {
    let answer: MenuAnswer
    let image: ImportedQuestionImage?
    let clear: () -> Void
    private enum CopyTarget { case answer, full }
    @ViewState private var copied: CopyTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeading(label: answer.isHint ? "Hint" : "Answer",
                         symbol: answer.isHint ? "lightbulb.fill" : "checkmark.circle.fill", clear: clear)

            BoundedText(image: image) {
                ReadableText(answer.headline, size: headlineSize)
                    .font(headlineFont)
                    .foregroundStyle(StudyColor.ink)
                    .accessibilityAddTraits(.isHeader)
                if !answer.explanation.isEmpty {
                    ReadableText(answer.explanation).foregroundStyle(StudyColor.muted)
                }
            }

            rule
            HStack(spacing: 4) {
                copyButton(.answer, label: answer.isHint ? "Copy hint" : "Copy answer")
                Spacer(minLength: 0)
                if !answer.explanation.isEmpty {
                    copyButton(.full, label: "Copy with explanation")
                }
            }
            .padding(.horizontal, -6)
        }
        .padding(.horizontal, 15)
        .padding(.top, 12)
        .padding(.bottom, 9)
        .task(id: copied) {
            guard copied != nil else { return }
            do {
                try await Task.sleep(for: .seconds(1.5))
                copied = nil
            } catch {}
        }
    }

    private var headlineSize: CGFloat {
        if answer.isHint || answer.headline.count > 100 { return 15 }
        return answer.headline.count > 35 ? 18 : 24
    }

    private var headlineFont: Font {
        if headlineSize == 15 { return .system(size: headlineSize, weight: .medium) }
        return .system(size: headlineSize, weight: .semibold, design: .rounded)
    }

    private func copyButton(_ target: CopyTarget, label: String) -> some View {
        let done = copied == target
        return Button {
            let value = target == .answer ? answer.headline : answer.fullText
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) { copied = target }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: done ? "checkmark" : (target == .answer ? "doc.on.doc" : "text.alignleft"))
                Text(done ? "Copied" : label)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(StudyColor.accent)
        }
        .buttonStyle(MenuButtonStyle())
        .help(label)
    }
}

private struct PanelHeading: View {
    let label: String
    let symbol: String
    var isWarning = false
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(label.uppercased()).tracking(1.1)
            Spacer(minLength: 3)
            Button(action: clear) {
                Image(systemName: "trash").frame(width: 14, height: 14)
            }
            .foregroundStyle(StudyColor.muted)
            .buttonStyle(MenuButtonStyle())
            .accessibilityLabel("Clear this result")
            .help("Clear this result and its capture")
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(isWarning ? StudyColor.warning : StudyColor.accent)
    }
}

private struct BoundedText<Content: View>: View {
    let image: ImportedQuestionImage?
    @ViewBuilder let content: Content
    @ViewState private var expanded = false

    var body: some View {
        ViewThatFits(in: .vertical) {
            stack.fixedSize(horizontal: false, vertical: true)
            ScrollView { stack.padding(.trailing, 8) }
        }
        .frame(maxHeight: 284)
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            if let image { CropDisclosure(image: image, expanded: $expanded) }
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ReadableText: View {
    private let text: AttributedString

    init(_ value: String, size: CGFloat = 13) {
        text = MathNotation.richText(value, size: size)
    }

    var body: some View {
        Text(text)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CropDisclosure: View {
    let image: ImportedQuestionImage
    @Binding var expanded: Bool

    var body: some View {
        DisclosureGroup("Captured area", isExpanded: $expanded) {
            if expanded, let crop = NSImage(data: image.jpeg) {
                Image(nsImage: crop)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 230)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .padding(.top, 6)
                    .accessibilityLabel("Captured worksheet area")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(StudyColor.muted)
    }
}

private struct MenuRow: View {
    let title: String
    let symbol: String
    let shortcut: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(StudyColor.accent)
                    .frame(width: 21)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 4)
                if !shortcut.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(Array(shortcut), id: \.self) { key in
                            Text(String(key))
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(StudyColor.muted)
                                .frame(width: 20, height: 19)
                                .background(StudyColor.paper, in: RoundedRectangle(cornerRadius: 5))
                                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(StudyColor.line) }
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .frame(height: 26)
            .padding(.horizontal, 3)
        }
        .buttonStyle(MenuButtonStyle())
        .accessibilityLabel(title)
        .accessibilityHint(shortcut)
    }
}

private struct MenuButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverLabel(configuration: configuration)
    }

    private struct HoverLabel: View {
        let configuration: ButtonStyle.Configuration
        @ViewState private var hover = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
                .background {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(StudyColor.accent.opacity(configuration.isPressed ? 0.2 : hover ? 0.1 : 0))
                }
                .onHover { hover = $0 }
        }
    }
}

#if DEBUG
private struct StudyMenuPreview: View {
    let state: StudyMenuState
    @StateObject private var practice = PreviewPractice()

    var body: some View {
        StudyMenu(practice: practice, state: state, openStudyWindow: {}, openSettings: {},
                  captureFromMenu: {}, clear: {}, cancel: {}, quit: {})
    }
}

#Preview("Answer") {
    StudyMenuPreview(state: .result(MenuAnswer(editor: "C. Wind\n\nWind is replenished naturally.", mode: .explain), crop: nil))
}

#Preview("Waiting") {
    StudyMenuPreview(state: .working("Reading the question…", selecting: false))
}

#Preview("Idle") { StudyMenuPreview(state: .idle) }

#Preview("Permission") {
    StudyMenuPreview(state: .failure("Allow Screen Recording to read a question.", permission: true, plan: nil))
}
#endif
