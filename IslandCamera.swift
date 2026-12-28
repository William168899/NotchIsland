import Vision
import AppKit
@preconcurrency import AVFoundation
import SwiftUI

@MainActor
protocol CameraFeed: AnyObject {
    var preview: CALayer { get }
    var supportsTracking: Bool { get }
    func start(_ update: @escaping @MainActor @Sendable (IslandCamera.Phase) -> Void)
    func stop()
    func setTrackingEnabled(_ enabled: Bool)
}


@MainActor
final class IslandCamera: ObservableObject {
    enum Phase { case idle, requesting, starting, live, denied, restricted, missing, unavailable }
    @Published private(set) var phase: Phase = .idle
    private static let trackingPreferenceKey = "cameraTrackingEnabled"
    @Published private(set) var trackingEnabled: Bool

    var preview: CALayer? { feed?.preview }
    var trackingAvailable: Bool { phase == .live && feed?.supportsTracking == true }
    var trackingLabel: String {
        guard trackingAvailable else { return "Head tracking is unavailable on this camera" }
        return trackingEnabled ? "Turn head tracking off" : "Turn head tracking on"
    }

    private let preferences: UserDefaults
    private let authorization: () -> AVAuthorizationStatus
    private let request: () async -> Bool
    private let makeFeed: () -> CameraFeed
    private var feed: CameraFeed?
    private var permissionTask: Task<Void, Never>?
    private var timeout: Task<Void, Never>?

    init(authorization: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         request: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .video) },
         preferences: UserDefaults = MusicPlayer.preferences,
         makeFeed: @escaping @MainActor () -> CameraFeed = { MacCameraFeed() }) {
        self.preferences = preferences
        self.trackingEnabled = preferences.object(forKey: Self.trackingPreferenceKey) as? Bool ?? true
        self.authorization = authorization
        self.request = request
        self.makeFeed = makeFeed
    }

    func open() {
        stop()
        switch authorization() {
        case .authorized: start()
        case .notDetermined:
            phase = .requesting
            permissionTask = Task { [weak self, request] in
                let granted = await request()
                // A late Allow must never reopen a dismissed camera.
                guard !Task.isCancelled, let self else { return }
                if granted { self.start() } else { self.phase = .denied }
            }
        case .restricted: phase = .restricted
        default: phase = .denied
        }
    }

    private func start() {
        let source = makeFeed()
        feed = source
        source.setTrackingEnabled(trackingEnabled)
        phase = .starting
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, self.phase == .starting else { return }
            self.stop()
            self.phase = .unavailable
        }
        source.start { [weak self, weak source] result in
            guard let self, let source, self.feed === source else { return }
            self.timeout?.cancel()
            if result != .live { self.stop() }
            self.phase = result
        }
    }

    func toggleTracking() {
        guard trackingAvailable else { return }
        trackingEnabled.toggle()
        preferences.set(trackingEnabled, forKey: Self.trackingPreferenceKey)
        feed?.setTrackingEnabled(trackingEnabled)
    }

    func stop() {
        permissionTask?.cancel()
        permissionTask = nil
        timeout?.cancel()
        timeout = nil
        let old = feed
        feed = nil
        old?.stop()
        if phase != .idle { phase = .idle }
    }
}

// Each opening owns a new video-only session. Serializing across sessions
// ensures a quick reopen waits for the previous device to be released.
@MainActor
private final class MacCameraFeed: CameraFeed {
    private static let queue = DispatchQueue(label: "notchisland.camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let video: AVCaptureVideoPreviewLayer
    private let mirror = CALayer()
    var preview: CALayer { container }
    private(set) var supportsTracking = false
    private let container = CALayer()
    private var tracker: FaceTracker?
    private nonisolated static let trackingQueue = DispatchQueue(label: "notchisland.face", qos: .userInitiated)
    private var observers: [NSObjectProtocol] = []
    private var active = false
    private var trackingEnabled = true
    private var trackingGeneration = 0
    private var trackingZoom: CGFloat = 1
    private var trackingOffset = CGPoint.zero
    private var lastFollowTime: CFTimeInterval = 0

    init() {
        video = AVCaptureVideoPreviewLayer(session: session)
        video.videoGravity = .resizeAspectFill
        container.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        container.masksToBounds = true
        mirror.frame = container.bounds
        mirror.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        container.addSublayer(mirror)
        video.frame = mirror.bounds
        video.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        mirror.addSublayer(video)
    }

    func start(_ update: @escaping @MainActor @Sendable (IslandCamera.Phase) -> Void) {
        active = true
        let tracker = FaceTracker(enabled: trackingEnabled, generation: trackingGeneration) { [weak self] point, size, generation in
            guard let self, self.active, self.trackingEnabled, self.trackingGeneration == generation else { return }
            self.follow(point, imageSize: size)
        }
        self.tracker = tracker
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification,
                     AVCaptureSession.didStopRunningNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { _ in
                MainActor.assumeIsolated { update(.unavailable) }
            })
        }
        Self.queue.async { [weak self, session] in
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                    ?? AVCaptureDevice.default(for: .video) else {
                DispatchQueue.main.async { update(.missing) }
                return
            }
            guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
                DispatchQueue.main.async { update(.unavailable) }
                return
            }
            session.beginConfiguration()
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setSampleBufferDelegate(tracker, queue: Self.trackingQueue)
                if let data = output.connection(with: .video), data.isVideoMirroringSupported {
                    data.automaticallyAdjustsVideoMirroring = false
                    data.isVideoMirrored = false
                }
                let yuv = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                let format = output.availableVideoPixelFormatTypes.contains(yuv) ? yuv : kCVPixelFormatType_32BGRA
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
            }
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            session.commitConfiguration()
            let tracking = output.connection(with: .video)?.isEnabled == true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active else { return }
                self.supportsTracking = tracking
                guard let connection = self.video.connection else { update(.unavailable); return }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = true
                }
                Self.queue.async {
                    session.startRunning()
                    let running = session.isRunning
                    DispatchQueue.main.async { update(running ? .live : .unavailable) }
                }
            }
        }
    }

    func setTrackingEnabled(_ enabled: Bool) {
        guard trackingEnabled != enabled else { return }
        trackingEnabled = enabled
        trackingGeneration += 1
        let generation = trackingGeneration
        if let tracker { Self.trackingQueue.async { tracker.setEnabled(enabled, generation: generation) } }
        guard !enabled else { return }
        trackingZoom = 1
        trackingOffset = .zero
        lastFollowTime = 0
        let fromPosition = mirror.presentation()?.position ?? mirror.position
        let fromTransform = mirror.presentation()?.transform ?? mirror.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mirror.bounds = container.bounds
        mirror.position = CGPoint(x: container.bounds.midX, y: container.bounds.midY)
        mirror.transform = CATransform3DIdentity
        CATransaction.commit()
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: fromPosition)
        position.toValue = NSValue(point: mirror.position)
        position.duration = 0.2
        position.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        mirror.add(position, forKey: "followPosition")
        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: fromTransform)
        transform.toValue = NSValue(caTransform3D: mirror.transform)
        transform.duration = 0.2
        transform.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        mirror.add(transform, forKey: "followTransform")
    }

    private func follow(_ face: CGPoint?, imageSize _: CGSize) {
        guard container.bounds.width > 0, container.bounds.height > 0 else { return }
        let now = CACurrentMediaTime()
        let duration = min(max(lastFollowTime == 0 ? 1.0 / 30.0 : now - lastFollowTime, 1.0 / 60.0), 0.08)
        lastFollowTime = now
        let displayedPosition = mirror.presentation()?.position ?? mirror.position
        let displayedTransform = mirror.presentation()?.transform ?? mirror.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mirror.bounds = container.bounds
        let desiredZoom: CGFloat = face == nil ? 1 : 1.35
        trackingZoom += (desiredZoom - trackingZoom) * 0.25
        let zoom = trackingZoom
        let target = face.map { video.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: $0.x, y: 1 - $0.y)) } ?? CGPoint(x: mirror.bounds.midX, y: mirror.bounds.midY)
        let dx = min(max((target.x - mirror.bounds.midX) * zoom, -container.bounds.width * (zoom - 1) / 2), container.bounds.width * (zoom - 1) / 2)
        let dy = min(max((mirror.bounds.midY - target.y) * zoom + (face == nil ? 0 : container.bounds.height * 0.15), -container.bounds.height * (zoom - 1) / 2), container.bounds.height * (zoom - 1) / 2)
        let limitX = container.bounds.width * (zoom - 1) / 2
        let limitY = container.bounds.height * (zoom - 1) / 2
        trackingOffset.x = min(max(trackingOffset.x * 0.15 + dx * 0.85, -limitX), limitX)
        trackingOffset.y = min(max(trackingOffset.y * 0.15 + dy * 0.85, -limitY), limitY)
        mirror.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))
        mirror.position = CGPoint(x: container.bounds.midX - trackingOffset.x, y: container.bounds.midY - trackingOffset.y)
        CATransaction.commit()
        let positionAnimation = CABasicAnimation(keyPath: "position")
        positionAnimation.fromValue = NSValue(point: displayedPosition)
        positionAnimation.toValue = NSValue(point: mirror.position)
        positionAnimation.duration = duration
        positionAnimation.timingFunction = CAMediaTimingFunction(name: .linear)
        mirror.add(positionAnimation, forKey: "followPosition")
        let transformAnimation = CABasicAnimation(keyPath: "transform")
        transformAnimation.fromValue = NSValue(caTransform3D: displayedTransform)
        transformAnimation.toValue = NSValue(caTransform3D: mirror.transform)
        transformAnimation.duration = duration
        transformAnimation.timingFunction = CAMediaTimingFunction(name: .linear)
        mirror.add(transformAnimation, forKey: "followTransform")
    }

    func stop() {
        active = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        Self.queue.async { [session, self] in
            session.stopRunning()
            for input in session.inputs { session.removeInput(input) }
            DispatchQueue.main.async { self.video.session = nil }
        }
    }
}

private struct CameraSurface: NSViewRepresentable {
    let preview: CALayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = preview
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if view.layer !== preview { view.layer = preview }
    }
}

struct CameraPage: View {
    @ObservedObject var camera: IslandCamera
    let notchHeight: CGFloat
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Color.black
            if camera.phase == .live, let preview = camera.preview {
                CameraSurface(preview: preview)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Live camera preview")
                LinearGradient(colors: [.black.opacity(0.54), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: notchHeight + 28)
            } else {
                LinearGradient(colors: [Color(white: 0.15), Color(white: 0.04)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                status
                    .padding(.top, notchHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                if camera.phase == .live {
                    HStack(spacing: 5) {
                        Circle().fill(.green).frame(width: 6, height: 6)
                        Text("Live").font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(.black.opacity(0.70), in: Capsule())
                }
                Spacer()
                if camera.phase == .live {
                    Button(action: camera.toggleTracking) {
                        Image(systemName: "person.crop.rectangle")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(camera.trackingAvailable && camera.trackingEnabled ? Color.blue.opacity(0.94) : Color.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
                    }
                    .buttonStyle(PressStyle())
                    .disabled(!camera.trackingAvailable)
                    .opacity(camera.trackingAvailable ? 1 : 0.48)
                    .accessibilityLabel(camera.trackingLabel)
                    .accessibilityValue(camera.trackingAvailable && camera.trackingEnabled ? "On" : "Off")
                    .help(camera.trackingLabel)
                }
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(.black.opacity(0.72), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Close camera")
                .help("Close camera (Esc)")
            }
            .padding(.leading, 24).padding(.trailing, 20)
            .frame(height: notchHeight)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var status: some View {
        switch camera.phase {
        case .idle, .live: EmptyView()
        case .requesting, .starting:
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(camera.phase == .requesting ? "Allow camera access in the macOS prompt." : "Starting camera…")
                    .font(.callout)
            }
        case .denied, .restricted, .missing, .unavailable:
            VStack(spacing: 12) {
                Image(systemName: "camera.fill").font(.system(size: 26)).foregroundStyle(.secondary)
                Group {
                    switch camera.phase {
                    case .denied: Text("Allow Notcha in Camera settings.")
                    case .restricted: Text("Camera access is restricted on this Mac.")
                    case .missing: Text("Connect a camera to use the preview.")
                    default: Text("The camera is unavailable right now.")
                    }
                }.font(.system(size: 14, weight: .semibold))
                if camera.phase != .restricted {
                    Button {
                        if camera.phase == .denied {
                            close()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                        } else {
                            camera.open()
                        }
                    } label: {
                        Text(camera.phase == .denied ? "Open Camera Settings" : "Try Again")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 16).frame(height: 32)
                            .background(IslandInset(shape: Capsule(), highlighted: true))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }
}
// Detect faces locally from camera frames. No images are saved.
// Mutable tracking state is confined to the serial tracking queue.
private final class FaceTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let onFace: @MainActor @Sendable (CGPoint?, CGSize, Int) -> Void
    private let sequence = VNSequenceRequestHandler()
    private var trackingRequest: VNTrackObjectRequest?
    private var lastDetection = 0.0
    private var lastSeen = 0.0
    private var center: CGPoint?
    private var enabled: Bool
    private var generation: Int
    init(enabled: Bool, generation: Int,
         onFace: @escaping @MainActor @Sendable (CGPoint?, CGSize, Int) -> Void) {
        self.enabled = enabled
        self.generation = generation
        self.onFace = onFace
    }
    func setEnabled(_ enabled: Bool, generation: Int) {
        self.enabled = enabled
        self.generation = generation
        trackingRequest = nil
        center = nil
        lastDetection = 0
        lastSeen = 0
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CACurrentMediaTime()
        guard enabled else { return }
        let size = CGSize(width: CGFloat(CVPixelBufferGetWidth(pixel)), height: CGFloat(CVPixelBufferGetHeight(pixel)))
        var box: CGRect?
        let shouldDetect = now - lastDetection >= (trackingRequest == nil ? 0.15 : 2.0)
        if shouldDetect {
            lastDetection = now
            let detection = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cvPixelBuffer: pixel, orientation: .up, options: [:]).perform([detection])
            if let face = detection.results?.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) { box = face.boundingBox; let request = VNTrackObjectRequest(detectedObjectObservation: face); request.trackingLevel = .fast; trackingRequest = request } else { trackingRequest = nil }

        }
        if !shouldDetect, let request = trackingRequest {
            do { try sequence.perform([request], on: pixel, orientation: .up) } catch { trackingRequest = nil }
            if let result = request.results?.first as? VNDetectedObjectObservation, result.confidence >= 0.4, trackingRequest != nil { box = result.boundingBox; request.inputObservation = result } else { trackingRequest = nil }

        }
        if let box = box { center = CGPoint(x: box.midX, y: box.midY); lastSeen = now } else if now - lastSeen > 1.0 { center = nil }
        let target = center
        let callbackGeneration = generation
        DispatchQueue.main.async { [onFace] in onFace(target, size, callbackGeneration) }
    }
}
