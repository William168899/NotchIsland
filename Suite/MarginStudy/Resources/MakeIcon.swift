import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func drawIcon(size: Int) throws -> Data {
    guard let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw CocoaError(.fileWriteUnknown)
    }
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    func fill(_ rect: CGRect, radius: CGFloat, color: CGColor) {
        context.setFillColor(color)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }

    let teal = CGColor(red: 0.09, green: 0.23, blue: 0.22, alpha: 1)
    let paper = CGColor(red: 0.98, green: 0.96, blue: 0.90, alpha: 1)
    let orange = CGColor(red: 0.85, green: 0.41, blue: 0.24, alpha: 1)
    let grayGreen = CGColor(red: 0.33, green: 0.45, blue: 0.40, alpha: 1)

    fill(CGRect(x: 102, y: 102, width: 820, height: 820), radius: 188, color: teal)
    fill(CGRect(x: 294, y: 258, width: 436, height: 508), radius: 53, color: paper)
    fill(CGRect(x: 361, y: 331, width: 38, height: 362), radius: 19, color: orange)
    fill(CGRect(x: 461, y: 617, width: 192, height: 36), radius: 18, color: grayGreen)
    fill(CGRect(x: 461, y: 494, width: 192, height: 36), radius: 18, color: grayGreen)
    fill(CGRect(x: 461, y: 371, width: 135, height: 36), radius: 18, color: grayGreen)

    let png = NSMutableData()
    guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithData(
        png as CFMutableData, UTType.png.identifier as CFString, 1, nil
    ) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png as Data
}

// Both the file and each PNG record start with a four-byte type and a byte count.
func iconRecord(type: String, contents: Data) -> Data {
    var length = UInt32(contents.count + 8).bigEndian
    var record = Data(type.utf8)
    withUnsafeBytes(of: &length) { record.append(contentsOf: $0) }
    record.append(contents)
    return record
}

let resolutions = [
    ("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512), ("ic10", 1024)
]
var records = Data()
for (type, size) in resolutions {
    records.append(try iconRecord(type: type, contents: drawIcon(size: size)))
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
try iconRecord(type: "icns", contents: records).write(to: output)
