import AppKit

// Render the clipboard and crop corners as vectors at each Mac icon size.
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x:x, y:y, width:width, height:height), xRadius:radius, yRadius:radius)
}
func render(_ side: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ctx = graphics.cgContext
    ctx.scaleBy(x: CGFloat(side)/1024, y: CGFloat(side)/1024)
    let tile = rounded(100, 100, 824, 824, 186)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width:0, height: -12), blur: 25, color:color(0x0B164A,0.35).cgColor)
    color(0x1942AD).setFill()
    tile.fill()
    ctx.restoreGState()
    NSGradient(colors:[color(0x6784FF),color(0x3354ED),color(0x2025A4)])!.draw(in: tile, angle:-76)
    color(0xFFFFFF,0.28).setStroke()
    tile.lineWidth = 6
    tile.stroke()

    let page = rounded(288, 223, 448, 544, 68)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width:0, height:-16), blur: 28, color:color(0x111968,0.58).cgColor)
    color(0xFFFFFF).setFill()
    page.fill()
    ctx.restoreGState()
    NSGradient(starting:color(0xFFFFFF),ending:color(0xDEE9FF))!.draw(in:page,angle:-84)
    let frame = rounded(326, 267, 372, 380, 40)
    NSGradient(starting:color(0x53EAFF),ending:color(0x008AFF))!.draw(in:frame,angle:-90)
    ctx.saveGState()
    frame.addClip()
    color(0xFFF8C6).setFill()
    NSBezierPath(ovalIn:NSRect(x:388,y:493,width:94,height:94)).fill()
    let hill = NSBezierPath()
    hill.move(to: NSPoint(x:310,y:343))
    hill.line(to: NSPoint(x:425,y:451))
    hill.curve(to: NSPoint(x:471,y:451), controlPoint1: NSPoint(x:441,y:466), controlPoint2: NSPoint(x:455,y:466))
    hill.line(to: NSPoint(x:614,y:307))
    hill.line(to: NSPoint(x:610,y:250))
    hill.line(to: NSPoint(x:310,y:250))
    hill.close()
    color(0x4170E5).setFill()
    hill.fill()
    let peak = NSBezierPath()
    peak.move(to: NSPoint(x:361,y:250))
    peak.line(to: NSPoint(x:565,y:493))
    peak.curve(to:NSPoint(x:615,y:493),controlPoint1:NSPoint(x:581,y:513),controlPoint2:NSPoint(x:599,y:513))
    peak.line(to: NSPoint(x:710,y:386))
    peak.line(to: NSPoint(x:710,y:245))
    peak.close()
    NSGradient(starting:color(0x2130A4),ending:color(0x313FCA))!.draw(in: peak, angle:82)
    ctx.restoreGState()
    color(0x2344C5).setFill()
    rounded(389, 684, 246, 112, 39).fill()
    NSGradient(starting:color(0xAAFFF5),ending:color(0x39E4DE))!.draw(in: rounded(407,702,210,94,28), angle:-90)
    color(0x243ABD).setFill()
    rounded(469, 739, 86, 22, 11).fill()
    if side >= 32 {
        for (x,y) in [(1.0,1.0),(-1.0,1.0),(1.0,-1.0),(-1.0,-1.0)] {
            ctx.saveGState()
            ctx.translateBy(x:512,y:496)
            ctx.scaleBy(x:x,y:y)
            let corner = NSBezierPath()
            corner.move(to:NSPoint(x:192,y:333))
            corner.line(to:NSPoint(x:243,y:333))
            corner.curve(to:NSPoint(x:298,y:278),controlPoint1:NSPoint(x:278,y:333),controlPoint2:NSPoint(x:298,y:314))
            corner.line(to:NSPoint(x:298,y:227))
            corner.lineWidth = 29
            corner.lineCapStyle = .round
            color(0xBDFFFB).setStroke()
            corner.stroke()
            ctx.restoreGState()
        }
    }
    graphics.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let suffix = scale == 2 ? "@2x" : ""
        let url = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try render(size * scale).write(to: url)
    }
}
