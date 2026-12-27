import CoreGraphics
import CoreText
import Foundation

/// Vision sometimes flattens 2³ into 23. For a single, clearly printed line
/// we can check the glyph shapes and their positions against a shared baseline.
/// Ambiguous layouts stay with the image reader. No user images are cached.
enum PrintedMath {
    enum Reading: Equatable {
        case formula(String)
        case uncertain
        case other
    }

    private struct Box {
        let x: Int, y: Int, width: Int, height: Int
        var bottom: Int { y + height }
        var right: Int { x + width }
        var ratio: Double { Double(width) / Double(height) }
    }

    private struct Bitmap {
        let width: Int
        let height: Int
        let pixels: [UInt8]
        let darkText: Bool
        let threshold: UInt8

        init?(_ image: CGImage) {
            width = image.width
            height = image.height
            guard width >= 5, height >= 8, width <= 2400, height <= 420 else { return nil }
            var values = [UInt8](repeating: 0, count: width * height)
            let w = width, h = height
            let drawn = values.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                let rect = CGRect(x: 0, y: 0, width: w, height: h)
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.fill(rect)
                ctx.draw(image, in: rect)
                return true
            }
            guard drawn, let low = values.min(), let high = values.max(), Int(high) - Int(low) >= 72 else { return nil }
            pixels = values
            let midpoint = (Int(low) + Int(high)) / 2
            threshold = UInt8(midpoint)
            let corners = [values[0], values[w - 1], values[w * (h - 1)], values[w * h - 1]]
            darkText = corners.filter { Int($0) > midpoint }.count >= 3
        }

        func ink(_ x: Int, _ y: Int) -> Bool {
            let value = pixels[y * width + x]
            return darkText ? value < threshold : value > threshold
        }

        // A projection along the horizontal axis keeps the bar and dots of ÷
        // together, but separates consecutive digits in a typeset expression.
        func boxes() -> [Box] {
            var start = -1, top = height, bottom = -1
            var parts: [Box] = []
            for x in 0...width {
                var hasInk = false
                if x < width {
                    for y in 0..<height where ink(x, y) {
                        top = min(top, y)
                        bottom = max(bottom, y)
                        hasInk = true
                    }
                }
                if hasInk {
                    if start < 0 { start = x }
                } else if start >= 0 {
                    parts.append(Box(x: start, y: top, width: x - start, height: bottom - top + 1))
                    start = -1
                    top = height
                    bottom = -1
                }
            }
            return parts
        }

        // A radical or slash may overhang the following digit. Separate the two
        // components only if their pixels are disconnected.
        func split(_ box: Box) -> [Box]? {
            guard box.ratio >= 0.7, box.height > 8, box.width * box.height <= 24_000 else { return nil }
            let w = box.width, h = box.height
            var visited = [Bool](repeating: false, count: w * h)
            var result: [Box] = []
            for start in visited.indices where !visited[start] && ink(box.x + start % w, box.y + start / w) {
                guard result.count < 3 else { return nil }
                var left = w, right = -1, top = h, bottom = -1
                var stack = [start]
                visited[start] = true
                while let offset = stack.popLast() {
                    let x = offset % w, y = offset / w
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = max(bottom, y)
                    for r in max(0, y-1)...min(h-1, y+1) {
                        for c in max(0, x-1)...min(w-1, x+1) where !visited[r*w+c] {
                            visited[r*w+c] = true
                            if ink(box.x + c, box.y + r) { stack.append(r*w+c) }
                        }
                    }
                }
                result.append(Box(x: box.x + left, y: box.y + top, width: right-left+1, height: bottom-top+1))
            }
            result.sort { $0.x < $1.x }
            guard result.count >= 2,
                  zip(result, result.dropFirst()).allSatisfy({ $0.right <= $1.x + 3 }) else { return nil }
            return result
        }

        func signature(_ box: Box) -> [UInt8] {
            // Coverage of each cell, including strokes narrower than a cell.
            let columns = 12, rows = 16, samples = 3
            var cells = [UInt8](repeating: 0, count: rows * columns)
            for i in 0..<(rows * samples) {
                let y = box.y + (2 * i + 1) * box.height / (2 * rows * samples)
                for j in 0..<(columns * samples) {
                    let x = box.x + (2 * j + 1) * box.width / (2 * columns * samples)
                    if ink(x, y) { cells[i / samples * columns + j / samples] += 1 }
                }
            }
            return cells
        }

        func horizontalBands(_ box: Box) -> Int {
            var last = false, count = 0
            for y in box.y..<box.bottom {
                let occupied = (box.x..<box.right).contains { ink($0, y) }
                if occupied && !last { count += 1 }
                last = occupied
            }
            return count
        }
    }

    private struct Template {
        let symbol: Character
        let ratio: Double
        let cells: [UInt8]
    }

    private static let templates: [Template] = {
        var results: [Template] = []
        for name in ["Helvetica", "ArialMT", "TimesNewRomanPSMT", "Menlo-Regular", "System"] {
            for size in [30, 46] {
                let font = name == "System" ? CTFontCreateUIFontForLanguage(.system, CGFloat(size), nil) ?? CTFontCreateWithName("Helvetica" as CFString, CGFloat(size), nil) :
                    CTFontCreateWithName(name as CFString, CGFloat(size), nil)
                for c in "0123456789⁰¹²³⁴⁵⁶⁷⁸⁹+⁺−-⁻=×xX÷*/().^√∛∜%?" {
                    let string = NSAttributedString(string: String(c), attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
                    ])
                    guard let ctx = CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 128,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                    else { continue }
                    ctx.setFillColor(gray: 1, alpha: 1)
                    ctx.fill(CGRect(x: 0, y: 0, width: 128, height: 96))
                    ctx.textPosition = CGPoint(x: 12, y: 26)
                    CTLineDraw(CTLineCreateWithAttributedString(string), ctx)
                    guard let image = ctx.makeImage(), let map = Bitmap(image) else { continue }
                    let parts = map.boxes()
                    guard parts.count == 1, let box = parts.first else { continue }
                    let normal = base[c] ?? c
                    results.append(Template(symbol: normal, ratio: box.ratio, cells: map.signature(box)))
                }
            }
        }
        return results
    }()

    private static let base = Dictionary(uniqueKeysWithValues: zip("⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺−X", "0123456789-+-x"))
    private static let raised = Dictionary(uniqueKeysWithValues: zip("0123456789-+", "⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺"))

    static func prepare() { _ = templates.count }

    private static func match(_ box: Box, in map: Bitmap) -> Character? {
        let cells = map.signature(box)
        var scores: [Character: Double] = [:]
        for template in templates {
            let aspect = abs(log(box.ratio / template.ratio))
            guard aspect < 0.58 else { continue }
            var distance = 0
            for i in cells.indices {
                let delta = Int(cells[i]) - Int(template.cells[i])
                distance += delta * delta
            }
            let error = Double(distance) / Double(cells.count * 81) + 0.20 * aspect * aspect
            if error < scores[template.symbol, default: 1] { scores[template.symbol] = error }
        }
        let ordered = scores.sorted { $0.value < $1.value }
        guard let best = ordered.first else { return nil }
        let gap = (ordered.dropFirst().first?.value ?? 1) - best.value
        let threshold = best.key == "." && box.height <= 5 ? 0.15 :
            (gap > 0.05 && box.height <= 14 ? 0.098 : 0.075)
        guard best.value <= threshold, gap >= 0.012 else { return nil }
        if best.key == "+", map.horizontalBands(box) != 1 { return nil }
        if best.key == "÷", map.horizontalBands(box) != 3 { return nil }
        return best.key
    }

    static func read(_ image: CGImage) -> Reading {
        guard let map = Bitmap(image) else { return .other }
        let parts = map.boxes()
        guard (1...48).contains(parts.count), let first = parts.first, let last = parts.last,
              first.x > 0, last.right < map.width,
              parts.allSatisfy({ $0.y > 0 && $0.bottom < map.height && $0.ratio < 16 }) else { return .other }
        var boxes: [Box] = []
        var symbols: [Character?] = []
        for box in parts {
            let symbol = match(box, in: map)
            if (symbol == nil || symbol?.isNumber == true), let components = map.split(box) {
                let pieces = components.compactMap { match($0, in: map) }
                if pieces.count == components.count && pieces.contains(where: { "./√∛∜".contains($0) }) {
                    boxes += components
                    symbols += pieces.map(Optional.some)
                    continue
                }
            }
            boxes.append(box)
            symbols.append(symbol)
        }
        let digits = boxes.indices.filter { symbols[$0]?.isNumber == true }
        guard !digits.isEmpty, let height = digits.map({ boxes[$0].height }).max(), height >= 9 else { return .other }
        let normal = digits.filter { boxes[$0].height * 5 >= height * 4 }
        let bottoms = normal.map { boxes[$0].bottom }.sorted()
        let baseline = bottoms[bottoms.count / 2]
        guard boxes.allSatisfy({ $0.height <= 2 * height }) else { return .uncertain }

        var text = ""
        var raisedRun = false
        var uncertain = false
        for i in boxes.indices {
            let box = boxes[i]
            let up = Double(baseline - box.bottom) / Double(height)
            let relativeHeight = Double(box.height) / Double(height)
            guard let c = symbols[i] else {
                uncertain = true
                continue
            }
            if height < 12 && (c == "+" || c == "÷") { return .other }
            if i > 0 {
                let gap = Double(box.x - boxes[i - 1].right) / Double(height)
                if gap > 1.1 { return .other }
                if c.isNumber && symbols[i - 1]?.isNumber == true && gap > 0.34 { return .uncertain }
                if gap > 0.30 && c.isNumber && (symbols[i - 1] == "." || symbols[i - 1] == ")") {
                    return .other
                }
            }
            if c.isNumber {
                if up > 0.24, up < 0.86, relativeHeight < 0.83, relativeHeight > 0.31,
                   let superDigit = raised[c], let previous = text.last,
                   previous.isNumber || previous == ")" || raisedRun {
                    text.append(superDigit)
                    raisedRun = true
                    continue
                }
                if abs(up) > 0.15 || relativeHeight < 0.78 || raisedRun { uncertain = true }
            } else if (c == "-" || c == "+"), up + relativeHeight / 2 > 0.68,
                      let superscript = raised[c], let previous = text.last,
                      previous.isNumber || previous == ")" {
                text.append(superscript)
                raisedRun = true
                continue
            } else if c == ".", relativeHeight > 0.32 || abs(up) > 0.17 {
                uncertain = true
            } else if c == "-", up < 0.16 {
                uncertain = true
            } else if c == "^", up < 0.30 {
                uncertain = true
            }
            if c == "=" && i < boxes.count - 1 && symbols[i + 1] != "?" { return .other }
            text.append(c)
            raisedRun = false
        }
        if uncertain { return .uncertain }
        guard (try? StudyTutor.capturedArithmeticSolution(to: text)) != nil else { return .other }
        return .formula(text)
    }
}
