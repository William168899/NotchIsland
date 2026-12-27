import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

struct ImportedQuestionImage: Sendable {
    let text: String
    let jpeg: Data
    var uncertainMath = false
}

enum QuestionImage {
    static let recognitionPreparation = Task.detached(priority: .utility) { () -> Void in
        PrintedMath.prepare()
        guard let context = CGContext(data: nil, width: 240, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 80))
        let font = CTFontCreateWithName("Helvetica" as CFString, 32, nil)
        let sample = NSAttributedString(string: "1 + 1 = 2",
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        context.textPosition = CGPoint(x: 24, y: 28)
        CTLineDraw(CTLineCreateWithAttributedString(sample), context)
        if let image = context.makeImage() { _ = try? recognizeText(in: image) }
    }

    nonisolated static func read(at url: URL) async throws -> ImportedQuestionImage {
        try await readInBackground {
            let hasScopedAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasScopedAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            return try read(source: CGImageSourceCreateWithURL(url as CFURL, nil))
        }
    }

    nonisolated static func read(data: Data) async throws -> ImportedQuestionImage {
        try await readInBackground {
            try read(source: CGImageSourceCreateWithData(data as CFData, nil))
        }
    }

    private nonisolated static func readInBackground(
        _ operation: @escaping @Sendable () throws -> ImportedQuestionImage
    ) async throws -> ImportedQuestionImage {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let imported = try operation()
            try Task.checkCancellation()
            return imported
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private nonisolated static func read(source: CGImageSource?) throws -> ImportedQuestionImage {
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw RecognitionError.unreadableImage
        }

        return try read(crop: image)
    }

    nonisolated static func read(crop image: CGImage, recognizedText: String? = nil,
                                 printed: PrintedMath.Reading? = nil) throws -> ImportedQuestionImage {
        try Task.checkCancellation()
        let analysis = recognizedText == nil && printed == nil
            ? recognitionBounds(in: image).flatMap { trimmedForRecognition(image, ink: $0)?.0 } ?? image
            : image
        let checkLine = recognizedText?.contains(where: \.isNewline) != true
        let reading = printed ?? (checkLine ? PrintedMath.read(analysis) : .other)
        let text: String
        if case .formula(let math) = reading { text = math }
        else { text = try recognizedText ?? recognizeText(in: analysis) }
        try Task.checkCancellation()
        let ambiguous = reading == .uncertain && !text.contains(where: \.isLetter) &&
            (try? StudyTutor.capturedArithmeticSolution(to: text)) != nil
        let jpeg = try makeAttachment(from: image)
        return ImportedQuestionImage(text: text, jpeg: jpeg, uncertainMath: ambiguous)
    }

    // Trim generous blank margins for OCR only. Keep the original pixels for
    // the crop in the answer, diagrams, and any provider that needs the image.
    nonisolated static func recognitionBounds(in image: CGImage) -> CGRect? {
        guard image.width >= 560, image.height >= 240 else { return nil }
        let w = 256, h = 192
        var samples = [UInt8](repeating: 0, count: w * h)
        return samples.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return nil }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let pixels = buffer.bindMemory(to: UInt8.self)
            let background = Int(pixels[0])
            var left = w, right = -1, first = h, last = -1
            for y in 0..<h {
                for x in 0..<w where abs(Int(pixels[y * w + x]) - background) > 3 {
                    left = min(left, x)
                    right = max(right, x)
                    first = min(first, y)
                    last = max(last, y)
                }
            }
            guard right >= left, last >= first else { return nil }
            let dx = CGFloat(image.width) / CGFloat(w), dy = CGFloat(image.height) / CGFloat(h)
            return CGRect(x: CGFloat(left) * dx, y: CGFloat(first) * dy,
                          width: CGFloat(right - left + 1) * dx, height: CGFloat(last - first + 1) * dy).integral
        }
    }

    nonisolated static func trimmedForRecognition(_ image: CGImage, ink: CGRect) -> (CGImage, CGRect)? {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = ink.insetBy(dx: -max(48, full.width * 0.035), dy: -max(40, full.height * 0.035))
            .integral.intersection(full)
        guard rect.width * rect.height < full.width * full.height * 0.68,
              let cropped = image.cropping(to: rect) else { return nil }
        return (cropped, rect)
    }

    private nonisolated static func recognizeText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.minimumTextHeight = 0.008
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            throw RecognitionError.processingFailed
        }
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func makeAttachment(from image: CGImage) throws -> Data {
        let scale = min(1, 2048.0 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            throw RecognitionError.processingFailed
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)

        let data = NSMutableData()
        guard let flattened = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(
                data, UTType.jpeg.identifier as CFString, 1, nil
              ) else {
            throw RecognitionError.processingFailed
        }
        CGImageDestinationAddImage(
            destination, flattened, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            throw RecognitionError.processingFailed
        }
        return data as Data
    }

    private enum RecognitionError: LocalizedError {
        case unreadableImage
        case processingFailed

        var errorDescription: String? {
            switch self {
            case .unreadableImage:
                "This image couldn’t be opened. Try a PNG or JPEG."
            case .processingFailed:
                "Image processing couldn’t finish. Try a smaller image."
            }
        }
    }
}
