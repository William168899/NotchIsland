import AppKit

// Compare decoded pixels. A valid .icns with a good large icon can still have
// corrupt small representations, and encoded PNG bytes vary between macOS versions.
func pixels(_ image: NSImage, width: Int) -> [UInt8] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 4 * width, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: width, height: width), from: .zero,
               operation: .copy, fraction: 1)
    return Array(UnsafeBufferPointer(start: bitmap.bitmapData!, count: width * width * 4))
}

let mark = NSImage(contentsOfFile: "Notcha-Titanium.png")!
let iconset = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        let width = size * scale
        guard let icon = NSImage(contentsOf: iconset.appendingPathComponent(name)),
              icon.representations.contains(where: { $0.pixelsWide == width && $0.pixelsHigh == width }) else {
            print("Missing or incorrectly sized Notcha icon", name)
            exit(1)
        }
        let expected = pixels(mark, width: width)
        let actual = pixels(icon, width: width)
        let error = expected.indices.reduce(0) { $0 + abs(Int(expected[$1]) - Int(actual[$1])) }
        if error > expected.count * 3 {
            print("Decoded Notcha icon differs from the titanium mark", name)
            exit(1)
        }
    }
}
print("PASS all ten Notcha icon sizes match the titanium mark.")
