import AppKit

// Render the capsule and equalizer at each native icon resolution.
func iconPNG(_ pixels: Int) -> Data {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = context
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 192, yRadius: 192)
    let ocean = NSColor(srgbRed: 0.08, green: 0.86, blue: 0.92, alpha: 1)
    let iris = NSColor(srgbRed: 0.37, green: 0.24, blue: 0.91, alpha: 1)
    NSGradient(colors: [iris, .systemBlue, ocean])!.draw(in: tile, angle: 55)
    NSColor.white.withAlphaComponent(0.45).setStroke()
    tile.lineWidth = 5
    tile.stroke()
    let pill = NSBezierPath(roundedRect: NSRect(x: 183, y: 338, width: 658, height: 348),
                            xRadius: 174, yRadius: 174)
    NSGradient(colors: [.black, NSColor(white: 0.14, alpha: 1)])!.draw(in: pill, angle: 90)
    for (i, height) in [72, 144, 224, 114, 168, 74].enumerated() {
        let bar = NSBezierPath(roundedRect: NSRect(x: 329 + 66*i, y: 512 - height/2, width: 36, height: height),
                               xRadius: 18, yRadius: 18)
        NSGradient(colors: [ocean, .white])!.draw(in: bar, angle: 90)
    }
    NSGraphicsContext.restoreGraphicsState()
    return image.representation(using: .png, properties: [:])!
}

func chunk(_ type: String, _ bytes: Data) -> Data {
    var size = UInt32(8 + bytes.count).bigEndian
    return Data(type.utf8) + Data(bytes: &size, count: 4) + bytes
}

var contents = Data()
for (type, size) in [("icp4",16), ("icp5",32), ("icp6",64), ("ic07",128),
                     ("ic08",256), ("ic09",512), ("ic10",1024), ("ic11",32),
                     ("ic12",64), ("ic13",256), ("ic14",512)] {
    contents.append(chunk(type, iconPNG(size)))
}
try chunk("icns", contents).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
