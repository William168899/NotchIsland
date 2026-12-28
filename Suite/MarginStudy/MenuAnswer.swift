import AppKit
import Foundation
import SwiftUI

extension MathNotation {
    @MainActor private static let numericPower = #/\^\(([+−-]?\d+(?:\/\d+|\.\d+))\)/#

    @MainActor static func richText(_ value: String, size: CGFloat) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)
        guard value.contains("^(") else { return text }
        let plain = String(text.characters)
        for match in plain.matches(of: numericPower).reversed() {
            guard let range = Range(match.range, in: text),
                  text[range][AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self]?.contains(.code) != true, text[range][AttributeScopes.FoundationAttributes.LinkAttribute.self] == nil else { continue }
            var exponent = AttributedString(String(match.1))
            exponent.swiftUI.font = Font.system(size: size * 0.68, weight: .medium)
            exponent.swiftUI.baselineOffset = size * 0.35
            text.replaceSubrange(range, with: exponent)
        }
        return text
    }

    @MainActor static func statusText(_ value: String, font: NSFont) -> NSAttributedString? {
        guard value.contains("^("), !value.contains("`"), !value.contains("://") else { return nil }
        let matches = value.matches(of: numericPower)
        guard !matches.isEmpty else { return nil }
        let title = NSMutableAttributedString(string: value, attributes: [.font: font])
        for match in matches.reversed() {
            let exponent = NSAttributedString(string: String(match.1), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize * 0.68, weight: .semibold),
                .baselineOffset: font.pointSize * 0.35
            ])
            title.replaceCharacters(in: NSRange(match.range, in: value), with: exponent)
        }
        return title
    }
}

struct MenuAnswer {
    // Two separate questions can have the same answer.
    let id = UUID()
    let headline: String
    let explanation: String
    let summary: String
    let isHint: Bool

    init(capture: PracticeAnswer) {
        headline = MathNotation.format(capture.answer)
        explanation = MathNotation.format(capture.explanation)
        isHint = false
        let labels = capture.selectedOptions.compactMap(Self.optionLabel)
        if labels.count > 1, labels.count == capture.selectedOptions.count, Set(labels).count == labels.count {
            summary = labels.joined(separator: ", ")
        } else if capture.selectedOptions.count > 1 {
            summary = Self.singleLine(capture.selectedOptions.map(MathNotation.format).joined(separator: " · "))
        } else {
            summary = Self.singleLine(headline)
        }
    }

    init(editor text: String, mode: TutorMode) {
        self.init(formattedEditor: MathNotation.format(text), mode: mode)
    }

    init(formattedEditor text: String, mode: TutorMode) {
        isHint = mode == .hint
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isHint {
            headline = trimmed
            explanation = ""
            summary = "Hint"
            return
        }
        let parts = Self.splitReply(trimmed)
        headline = parts.answer
        explanation = parts.detail
        summary = Self.singleLine(headline)
            .replacingOccurrences(of: #"^approximately\s+"#, with: "≈ ", options: .regularExpression)
    }

    var fullText: String {
        explanation.isEmpty ? headline : headline + "\n\n" + explanation
    }

    private static func splitReply(_ text: String) -> (answer: String, detail: String) {
        let lines = text.split(maxSplits: 1, whereSeparator: \.isNewline)
        var first = String(lines.first ?? "")
        var rest = lines.count > 1 ? String(lines[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if first.hasPrefix("**"), let end = first.dropFirst(2).range(of: "**"),
           !first[end.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty {
            let bold = first[first.index(first.startIndex, offsetBy: 2)..<end.lowerBound]
            let trailing = first[end.upperBound...].trimmingCharacters(in: .whitespaces)
            if bold.last == "." || bold.last == "!" {
                first = String(bold)
                rest = rest.isEmpty ? trailing : trailing + "\n" + rest
            }
        }
        let plain = first.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\A(?i:(?:the )?(?:(?:correct|final) )?(?:answer|result)(?:\s+is\b|\s*:))\s*"#,
                                   with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return (text, "") }
        let answer = plain.hasSuffix(".") && !plain.hasSuffix("..") && plain.count > 1
            ? String(plain.dropLast()) : plain
        return (answer, rest)
    }

    private static func optionLabel(_ choice: String) -> String? {
        let text = choice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = text.range(of: #"^[\[(]?[A-Z](?=[.):\]]|$)"#, options: .regularExpression),
              let label = text[match].last else { return nil }
        return String(label)
    }

    private static func singleLine(_ text: String) -> String {
        let plain = text.replacingOccurrences(of: #"(?<![\p{L}\d)])\*\*(\S[^\n]*?)\*\*"#,
                                               with: "$1", options: .regularExpression)
        let filtered = plain.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x200B, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF: false
            default: scalar.properties.isWhitespace || scalar.properties.generalCategory != .control
            }
        }
        return String(filtered).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

enum StudyMenuState {
    case idle
    case working(String, selecting: Bool)
    case failure(String, permission: Bool, plan: ChatGPTError?)
    case needsContext(String, ImportedQuestionImage?)
    case result(MenuAnswer, crop: ImportedQuestionImage?)

    func previewTitle(for id: UUID) -> String? {
        guard case .result(let answer, _) = self, answer.id == id, !answer.isHint,
              !answer.summary.isEmpty else { return nil }
        // The full answer and its explanation are only read when the book opens.
        let limit = 180
        return String(answer.summary.prefix(limit)) + (answer.summary.count > limit ? "…" : "")
    }

    var status: MenuStatus {
        switch self {
        case .idle:
            MenuStatus(symbol: "book.closed", label: "Margin Study")
        case .working(let text, _):
            MenuStatus(symbol: "hourglass", label: text)
        case .failure:
            MenuStatus(symbol: "exclamationmark.circle", label: "Needs attention")
        case .needsContext:
            MenuStatus(symbol: "viewfinder", label: "More context needed")
        case .result(let answer, _):
            MenuStatus(symbol: answer.isHint ? "lightbulb" : "checkmark.circle",
                       label: answer.isHint ? "Hint" : "Answer", text: answer.summary)
        }
    }
}

struct MenuStatus: Equatable {
    let symbol: String
    let label: String
    var text = ""

    var description: String {
        if text.isEmpty || text == label { return label }
        return label + " · " + text.prefix(220) + (text.count > 220 ? "…" : "")
    }

    @MainActor func title(font: NSFont, width: CGFloat = 140) -> String {
        guard !text.isEmpty else { return "" }
        func fits(_ value: String) -> Bool {
            let size = MathNotation.statusText(value, font: font)?.size()
                ?? (value as NSString).size(withAttributes: [.font: font])
            return size.width <= width
        }
        let characters = Array(text.prefix(96))
        if text.count <= characters.count && fits(text) { return text }
        var lower = 0
        var upper = characters.count
        while lower < upper {
            let middle = (lower + upper + 1) / 2
            if fits(String(characters.prefix(middle)) + "…") {
                lower = middle
            } else {
                upper = middle - 1
            }
        }
        let prefix = String(characters.prefix(lower)).trimmingCharacters(in: .whitespaces)
        return prefix + "…"
    }
}
