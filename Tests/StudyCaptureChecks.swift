import AppKit

@main
struct StudyCaptureChecks {
    typealias Window = PreviewCapture.DisplayedWindow

    @MainActor static func main() async throws {
        checkClipboard()
        try checkArithmetic()
        let suite = "test.notchisland.study." + UUID().uuidString
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let practice = PreviewPractice(defaults: settings)
        let success = PracticeAnswer(questionType: .numerical, answer: "24", explanation: "4 × 6",
                                     selectedOptions: [], status: .answered)
        let missing = PracticeAnswer(questionType: .unknown, answer: "", explanation: "Try again",
                                     selectedOptions: [], status: .needsContext)
        practice.complete(success)
        let saved = practice.latest!.menu.id
        _ = practice.beginSelection()
        practice.cancel()
        precondition(practice.showsPreview && practice.latest?.menu.id == saved)
        practice.showEditorAnswer()
        _ = practice.beginSelection()
        precondition(practice.showsPreview && practice.stage == .locating)
        practice.cancel()
        precondition(!practice.showsPreview && practice.latest?.menu.id == saved,
                     "Canceling a drag must return to the editor answer, not an older capture")
        practice.complete(missing)
        precondition(practice.showsPreview && practice.latest?.menu.id == saved && practice.needsContext != nil)
        precondition(practice.clearOnLock)
        practice.screenHidden()
        precondition(practice.latest == nil && practice.needsContext == nil)
        practice.clearOnLock = false
        practice.complete(success)
        practice.screenHidden()
        precondition(practice.latest != nil)
        practice.clear()
        precondition(practice.latest == nil)
        practice.provider = .openAI
        precondition(practice.answerStatus == .checkKey)
        practice.keyStatus(false)
        precondition(practice.answerStatus == .addKey)
        practice.keyStatus(true)
        precondition(practice.answerStatus == .keySaved)
        practice.provider = .chatGPT
        precondition(practice.answerStatus == .checkPlan)
        print("PASS provider checks, canceled selection, incomplete question, lock retention and explicit clear")
        let frame = CGRect(x: -1200, y: -240, width: 1040, height: 840)
        let primary: CGFloat = 900
        let document = PreviewCaptureGeometry.appKitFrame(for: frame, primaryTop: primary)
        let target = PreviewCaptureTarget(
            frame: document, processID: 23,
            windowFrame: document, quartzFrame: frame, windowID: 17, applicationID: "com.google.Chrome")
        let sample = CGRect(x: -1000, y: 502, width: 340, height: 172)
        let region = target.quartzRect(for: sample)
        precondition(region == CGRect(x: -1000, y: 226, width: 340, height: 172))
        let display = CGRect(x: -1440, y: -300, width: 1440, height: 1080)
        precondition(region.offsetBy(dx: -display.minX, dy: -display.minY).origin == CGPoint(x: 440, y: 526))

        let chrome = Window(id: 17, owner: 23, frame: frame, isShareable: true)
        let adjacent = Window(id: 81, owner: 49, frame: frame.offsetBy(dx: -900, dy: 0), isShareable: true)
        let cover = Window(id: 81, owner: 49, frame: region.offsetBy(dx: 50, dy: 20), isShareable: true)
        let moved = Window(id: 17, owner: 23, frame: frame.offsetBy(dx: 40, dy: 0), isShareable: true)
        let blocked = Window(id: 17, owner: 23, frame: frame, isShareable: false)
        let otherProcess = Window(id: 17, owner: 515, frame: frame, isShareable: true)
        func check(_ windows: [Window], _ failure: PreviewCaptureError? = nil) throws {
            do {
                try PreviewCapture.verifyWindow(target, windows: windows, region: region)
                precondition(failure == nil)
            } catch let error as PreviewCaptureError {
                precondition(error == failure)
            }
        }
        try check([adjacent, chrome, cover])
        try check([cover, chrome], .covered)
        try check([chrome, cover])
        try check([otherProcess], .windowNotAvailable)
        try check([blocked], .notShareable)
        try check([moved], .moved)
        try check([], .windowNotAvailable)
        precondition(
            Set(PreviewCaptureError.allCases.map(\.localizedDescription)).count == PreviewCaptureError.allCases.count)
        print("PASS Chrome selection, secondary display, occlusion, process identity, sharing and motion checks.")
        precondition(PreviewCapture.isValidSelection(CGRect(x: -910, y: 500, width: 145, height: 12), in: document))
        precondition(!PreviewCapture.isValidSelection(CGRect(x: -910, y: 500, width: 0, height: 0), in: document))
        precondition(!PreviewCapture.isValidSelection(CGRect(x: 2, y: 120, width: 180, height: 70), in: document))
        try await checkRetry()
    }

    @MainActor private static func checkClipboard() {
        let board = NSPasteboard(name: .init("local.notcha.study.check." + UUID().uuidString))
        defer { board.releaseGlobally() }
        let text = "12 + 12"
        board.clearContents()
        precondition(board.setString(text, forType: .string))
        precondition(ClipboardPrivacy.read(from: board) { $0.string(forType: .string) } == text)
        let stale: String? = ClipboardPrivacy.read(from: board) { source in
            let value = source.string(forType: .string)
            source.clearContents()
            return value
        }
        precondition(stale == nil)
        for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                     "org.nspasteboard.AutoGeneratedType", "de.petermaurer.TransientPasteboardType",
                     "com.agilebits.onepassword.item"] {
            board.clearContents()
            let first = NSPasteboardItem(), second = NSPasteboardItem()
            precondition(first.setString(text, forType: .string))
            precondition(second.setString("fixture", forType: .init(type)))
            precondition(board.writeObjects([first, second]))
            let result: String? = ClipboardPrivacy.read(from: board) { _ in
                preconditionFailure("A marked selection must be skipped before reading its contents")
            }
            precondition(result == nil)
        }
        print("PASS study skips marked selections and clipboard changes during reads")
    }

    private static func checkArithmetic() throws {
        let cases: [(String, String?)] = [
            ("∛-8", "-2"), ("cube root of −125 + 5", "0"), ("∛ -27 × 2", "-6"),
            ("∛(-8)", "-2"), ("√+16", "4"), ("√-9", nil), ("∜-16", nil),
            ("1/3 + 1/6", "0.5"), ("2^3^2", "512"), ("6/2(1+2)", nil), ("1/0", "Undefined")
        ]
        for (expression, expected) in cases {
            let answer = try StudyTutor.capturedArithmeticSolution(to: expression)
            precondition(answer?.value == expected, "Unexpected local answer for \(expression)")
        }
        print("PASS signed roots, fractions, powers, ambiguous input and division by zero")
    }

    private static func checkRetry() async throws {
        let context = CGContext(data: nil, width: 310, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 310, height: 50))
        let blank = context.makeImage()!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 90, y: 13, width: 88, height: 1))
        let ink = context.makeImage()!
        var attempts = 0
        let received = try await PreviewCapture.captureWithRetry {
            attempts += 1
            switch attempts {
            case 1: throw PreviewCaptureError.windowNotAvailable
            case 2: throw PreviewCaptureError.covered
            case 3: return blank
            default: return ink
            }
        }
        precondition(attempts == 4 && received === ink)
        for error in [PreviewCaptureError.notShareable, .permissionRequired, .documentNotActive, .invalidRegion, .moved] {
            attempts = 0
            do {
                _ = try await PreviewCapture.captureWithRetry {
                    attempts += 1
                    throw error
                }
                preconditionFailure("Unshareable window accepted")
            } catch let failure as PreviewCaptureError {
                precondition(failure == error && attempts == 1)
            }
        }
        attempts = 0
        do {
            _ = try await PreviewCapture.captureWithRetry {
                attempts += 1
                return blank
            }
            preconditionFailure("Blank region sent to recognition")
        } catch let failure as PreviewCaptureError {
            precondition(failure == .emptyCapture && attempts == 4)
        }
        do {
            _ = try await PreviewCapture.captureWithRetry { throw CancellationError() }
            preconditionFailure("Cancellation ignored")
        } catch is CancellationError {}
        print("PASS tight single lines, empty image recovery, fail-closed window changes, cancellation and retry limit.")
    }
}
