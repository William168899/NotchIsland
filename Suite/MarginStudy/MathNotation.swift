import Foundation

/// Presentation only. Keep the captured text and exact option labels intact for validation.
enum MathNotation {
    private static let raised = Dictionary(uniqueKeysWithValues: zip(
        "0123456789+-−()=abcdefghijklmnoprstuvwxyzABDEGHIJKLMNOPRTUVW",
        "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁽⁾⁼ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻᴬᴮᴰᴱᴳᴴᴵᴶᴷᴸᴹᴺᴼᴾᴿᵀᵁⱽᵂ"
    ))
    private static let symbols = [
        "times": "×", "div": "÷", "cdot": "·", "pm": "±", "mp": "∓", "pi": "π",
        "theta": "θ", "alpha": "α", "beta": "β", "gamma": "γ", "Delta": "Δ",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "infty": "∞", "circ": "°", "left": "", "right": ""
    ]

    static func format(_ input: String) -> String {
        guard input.contains(where: { "^*\\`$".contains($0) }) ||
                input.firstMatch(of: #/(?i)sqrt|cbrt|root of|squared|cubed|pow|raised to|\bpi\b/#) != nil
        else { return input }

        // Leave programs, links and literal code intact. Some models wrap just a formula in backticks.
        var result = ""
        var start = input.startIndex
        for match in input.matches(of: #/```[\s\S]*?(?:```|\z)|`[^`\n]+`|https?://[^\s<>]+/#) {
            result += typeset(String(input[start..<match.range.lowerBound]))
            let span = match.output
            if span.first == "`", !span.hasPrefix("``"), !span.contains(where: { "=;:".contains($0) }),
               span.dropFirst().firstMatch(of: #/^(?:\\?sqrt|cbrt|[0-9(]|[a-zA-Z]\s*(?:\^|\*\*))/#) != nil {
                let body = String(span.dropFirst().dropLast())
                let display = typeset(body)
                result += display == body ? String(span) : display
            } else {
                result += span
            }
            start = match.range.upperBound
        }
        result += typeset(String(input[start...]))
        return result
    }

    private static func typeset(_ source: String) -> String {
        var text = source
        if text.contains("\\") || text.contains("$") {
            text = text.replacing(#/\\\(([\s\S]+?)\\\)|\\\[([\s\S]+?)\\\]/#) {
                ($0.1 ?? $0.2 ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            text = text.replacing(#/(\${1,2})\s*([^$]+?)\s*\1/#) { match in
                let value = match.2
                return value.contains(where: { "\\^=√∛∜π*/".contains($0) || raised.values.contains($0) }) || value.contains("sqrt")
                    ? String(value) : String(match.0)
            }
            text = text.replacing(#/\\([A-Za-z]+|[,;! ])/#) {
                if ",;! ".contains($0.1) { return $0.1 == "!" ? "" : " " }
                return symbols[String($0.1)] ?? String($0.0)
            }
            text = text.replacing(#/\^([+−-]?)\\[dt]?frac\{(\d+)\}\{(\d+)\}/#) {
                "^(\($0.1)\($0.2)/\($0.3))"
            }
        }
        text = text.replacing(#/(?i)\b(?:the )?(square|cube|fourth) root of (?=[+−-]?(?:[(0-9]|[a-z]\b))/#) {
            switch $0.1.lowercased() {
            case "cube": return "cbrt "
            case "fourth": return "sqrt[4] "
            default: return "sqrt "
            }
        }
        text = text.replacing(#/(?i)\bpow(?:er)?\(\s*([0-9]+(?:\.[0-9]+)?|[a-z])\s*,\s*([+−-]?[0-9]+|[a-z])\s*\)/#) {
            guard let power = superscript(String($0.2)) else { return String($0.0) }
            return String($0.1) + power
        }
        text = text.replacing(#/(?i)(\b[0-9]+(?:\.[0-9]+)?|\b[a-z]|\)) (squared|cubed)\b/#) {
            String($0.1) + ($0.2.lowercased() == "squared" ? "^2" : "^3")
        }
        text = text.replacing(#/(?i)(\b[0-9]+(?:\.[0-9]+)?|\b[a-z]|\)) (?:raised to(?: the power of)?|to the power of) (?=[+−\-]?\d|[a-z]\b|\()/#) {
            String($0.1) + "^"
        }
        text = text.replacing(#/\bpi\b(?=\s*(?:[=+*/^)]|[a-z]\^|$))/#, with: "π")
        let rendered = render(text[...], depth: 0)
            .replacing(#/(\d)[ \t]+[xX][ \t]+(?=10[⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻])/#) { String($0.1) + " × " }
        return rendered.replacing(#/(\d|[⁰¹²³⁴⁵⁶⁷⁸⁹π)]|\b[a-zA-Z])([ \t]*)\*([ \t]*)(?=[0-9√∛∜π(]|[A-Za-z]\b)/#) {
            guard $0.2.isEmpty == $0.3.isEmpty else { return String($0.0) }
            return "\($0.1)\($0.2)×\($0.3)"
        }
    }

    // Read balanced arguments so a radical or a power never loses its grouping.
    private static func group(_ input: inout Substring) -> String? {
        guard let open = input.first, open == "{" || open == "(" else { return nil }
        let close: Character = open == "(" ? ")" : "}"
        var nesting = 0
        for index in input.indices {
            if input[index] == open { nesting += 1 }
            if input[index] == close { nesting -= 1 }
            if nesting == 0 {
                let body = input[..<index].dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { return nil }
                input = input[input.index(after: index)...]
                return body
            }
        }
        return nil
    }

    private static func atom(_ input: inout Substring) -> String? {
        input = input.drop(while: \.isHorizontalSpace)
        if let value = group(&input) { return value }
        guard let match = input.prefixMatch(of: #/[+−-]?(?:[0-9]+(?:\.[0-9]+)?|[A-Za-zπθ°](?![A-Za-z]))/#) else {
            return nil
        }
        input = input[match.range.upperBound...]
        return String(match.output)
    }

    private static func superscript(_ value: String) -> String? {
        var result = ""
        for c in value where !c.isWhitespace {
            guard let glyph = raised[c] else { return nil }
            result.append(glyph)
        }
        return result.isEmpty ? nil : result
    }

    private static func grouped(_ value: String) -> String {
        if value.wholeMatch(of: #/[0-9]+(?:\.[0-9]+)?|[\p{L}πθ]/#) != nil { return value }
        return "(" + value + ")"
    }

    private static func hasPower(_ text: Substring) -> Bool {
        let next = text.drop(while: \.isHorizontalSpace)
        return next.hasPrefix("^") || next.hasPrefix("**")
    }

    // A power tower cannot be flattened into consecutive superscripts (2^3^4 is not 2³⁴).
    private static func power(_ remaining: inout Substring, after base: String) -> String? {
        guard let last = base.last(where: { !$0.isHorizontalSpace }),
              last.isLetter || last.isNumber || ")]}".contains(last) else { return nil }
        var tail = remaining.dropFirst(remaining.first == "^" ? 1 : 2)
        if remaining.first == "*", base.last?.isHorizontalSpace != tail.first?.isHorizontalSpace { return nil }
        guard let exponent = atom(&tail) else { return nil }
        var chained = false
        while hasPower(tail) {
            var next = tail.drop(while: \.isHorizontalSpace)
            next = next.dropFirst(next.first == "^" ? 1 : 2)
            guard atom(&next) != nil else { break }
            chained = true
            tail = next
        }
        let original = String(remaining[..<tail.startIndex])
        remaining = tail
        if chained || raised.values.contains(last) { return original }
        if exponent == "°" { return exponent }
        // Keep the copyable plain-text form unambiguous when a Unicode superscript
        // is unavailable. The native views raise the entire decimal or fraction.
        if let fraction = exponent.wholeMatch(of: #/([+−-]?)\\[dt]?frac\{(\d+)\}\{(\d+)\}/#) {
            return "^(\(fraction.1)\(fraction.2)/\(fraction.3))"
        }
        if exponent.wholeMatch(of: #/[+−-]?\d+(?:\/\d+|\.\d+)/#) != nil {
            return "^(" + exponent + ")"
        }
        return superscript(exponent) ?? original
    }

    private static func render(_ text: Substring, depth: Int) -> String {
        guard depth < 12 else { return String(text) }
        var remaining = text
        var out = ""
        while let first = remaining.first {
            if remaining.hasPrefix("**"), out.last?.isLetter != true, out.last?.isNumber != true,
               let bold = remaining.prefixMatch(of: #/\*\*(\S[^\n]*?)\*\*/#) {
                out += "**" + render(bold.1, depth: depth + 1) + "**"
                remaining = remaining[bold.range.upperBound...]
                continue
            }
            if first == "\\", let command = remaining.prefixMatch(of: #/\\(boxed|text|mathrm|[dt]?frac)\s*/#) {
                var tail = remaining[command.range.upperBound...]
                if let a = group(&tail) {
                    if command.1.hasSuffix("frac") {
                        tail = tail.drop(while: \.isHorizontalSpace)
                        if let b = group(&tail) {
                            let fraction = grouped(render(a[...], depth: depth + 1)) + "/" +
                                grouped(render(b[...], depth: depth + 1))
                            out += hasPower(tail) ? "(" + fraction + ")" : fraction
                            remaining = tail
                            continue
                        }
                    } else {
                        out += render(a[...], depth: depth + 1)
                        remaining = tail
                        continue
                    }
                }
            }
            if "\\sScC".contains(first),
               first == "\\" || (out.last?.isLetter != true && out.last != "." && out.last != "_" && !out.hasSuffix("::")),
               let root = remaining.prefixMatch(of: #/(?i)\\?(sqrt|cbrt)(?:\[([0-9]+)\])?(?=[\s({0-9])/#) {
                var tail = remaining[root.range.upperBound...]
                let degree = root.2.map(String.init) ?? (root.1.lowercased() == "cbrt" ? "3" : "2")
                let explicitGroup = tail.drop(while: \.isHorizontalSpace).first.map { "({".contains($0) } == true
                if var argument = atom(&tail) {
                    let symbol = ["2": "√", "3": "∛", "4": "∜"][degree] ?? ((superscript(degree) ?? degree) + "√")
                    if !explicitGroup, tail.first == "^", let suffix = power(&tail, after: argument) {
                        argument += suffix
                    }
                    let radical = symbol + grouped(render(argument[...], depth: depth + 1))
                    out += hasPower(tail) || tail.first?.isNumber == true || tail.first?.isLetter == true
                        ? "(" + radical + ")" : radical
                    remaining = tail
                    continue
                }
            }
            if first == "^" || remaining.hasPrefix("**"), let value = power(&remaining, after: out) {
                if value.first != "^" && value.first != "*" {
                    while out.last?.isHorizontalSpace == true { out.removeLast() }
                }
                out += value
                continue
            }
            out.append(remaining.removeFirst())
        }
        return out
    }
}

private extension Character {
    var isHorizontalSpace: Bool { self == " " || self == "\t" }
}
