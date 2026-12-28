import AppKit

let logo = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Notcha-Titanium.png"))!
func iconPNG(_ pixels: Int) -> Data {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    logo.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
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
