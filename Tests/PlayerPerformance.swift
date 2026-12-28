import AppKit
import Combine

// A repeatable local comparison. These checks measure the model and main
// run loop with generated data. They don't measure GPU frames or battery use.
@MainActor func runIslandChecks() {
    let model = Model(forLyricsCheck: ())
    var changes = 0
    let subscription = model.objectWillChange.sink { changes += 1 }
    defer { subscription.cancel() }

    func sample(_ name: String, _ track: Track?) {
        model.applyForLyricsCheck(track)
        changes = 0
        let samples = 10_000
        var elapsed: [Double] = []
        for _ in 0..<5 {
            let start = clock()
            for _ in 0..<samples { model.applyForLyricsCheck(track) }
            elapsed.append(Double(clock() - start) / Double(CLOCKS_PER_SEC) * 1000)
        }
        print("\(name) | changes per 10 reads \(changes / (samples / 10 * elapsed.count)) | median CPU per \(samples) reads",
              String(format: "%.2f ms", elapsed.sorted()[elapsed.count / 2]))
    }
    sample("No player", nil)
    sample("Paused", Track(app: "Fixture", title: "Sample", artist: "Fixture", playing: false, pos: 12,
                           dur: 120, key: "probe", musicLyrics: "[00:01]Sample"))

    #if PREPARED_COVERS
    let payload: Data = autoreleasepool {
        let space = CGColorSpaceCreateDeviceRGB()
        let canvas = CGContext(data: nil, width: 3000, height: 3000, bitsPerComponent: 8,
                               bytesPerRow: 12_000, space: space,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [CGColor(red: 0.75, green: 0.3, blue: 0.2, alpha: 1),
                      CGColor(red: 0.12, green: 0.38, blue: 0.4, alpha: 1)]
        canvas.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
                                  start: .zero, end: CGPoint(x: 3000, y: 3000), options: [])
        return NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:])!
    }

    var complete = false
    Task { @MainActor in
        let cache = NSCache<NSNumber, CoverAsset>()
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        for mode in ["Synchronous", "Prepared", "Cached"] {
            // Measure the largest gap seen by a 60 Hz timer while presenting
            // eight covers. The timer is in-process and can also see OS jitter.
            let start = ProcessInfo.processInfo.systemUptime
            var last = start
            var gaps = [Double]()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let time = ProcessInfo.processInfo.systemUptime
                    gaps.append(time - last)
                    last = time
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            for index in 0..<8 {
                let key = NSNumber(value: index)
                let asset: CoverAsset
                if mode == "Synchronous" {
                    asset = autoreleasepool { CoverAsset(NSImage(data: payload)!) }
                } else if mode == "Prepared" {
                    guard let decoded = await CoverAsset.prepare(payload) else { fatalError("Invalid fixture") }
                    cache.setObject(decoded, forKey: key)
                    asset = decoded
                } else if let cached = cache.object(forKey: key) {
                    asset = cached
                } else {
                    print("System evicted the test cache. Run the optional comparison again.")
                    timer.invalidate()
                    complete = true
                    return
                }
                precondition(asset.palette != .graphite)
                imageView.image = asset.image
                try? await Task.sleep(for: .milliseconds(20))
            }
            timer.invalidate()
            print("\(mode) | main timer maximum interval over 8 changes",
                  String(format: "%.2f ms", (gaps.max() ?? 0) * 1000))
        }
        complete = true
    }
    let end = Date().addingTimeInterval(20)
    while !complete && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(complete)
    #endif
}
