import AppKit
@preconcurrency import AVFoundation
import SwiftUI

@MainActor
protocol CameraFeed: AnyObject {
    var preview: CALayer { get }
    func start(_ update: @escaping @MainActor (IslandCamera.Phase) -> Void)
    func stop()
}

@MainActor
final class IslandCamera: ObservableObject {
    enum Phase { case idle, requesting, starting, live, denied, restricted, missing, unavailable }
    @Published private(set) var phase: Phase = .idle
    var preview: CALayer? { feed?.preview }

    private let authorization: () -> AVAuthorizationStatus
    private let request: () async -> Bool
    private let makeFeed: () -> CameraFeed
    private var feed: CameraFeed?
    private var permissionTask: Task<Void, Never>?
    private var timeout: Task<Void, Never>?

    init(authorization: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         request: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .video) },
         makeFeed: @escaping @MainActor () -> CameraFeed = { MacCameraFeed() }) {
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
    var preview: CALayer { video }
    private var observers: [NSObjectProtocol] = []
    private var active = false

    init() {
        video = AVCaptureVideoPreviewLayer(session: session)
        video.videoGravity = .resizeAspectFill
    }

    func start(_ update: @escaping @MainActor (IslandCamera.Phase) -> Void) {
        active = true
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
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            session.commitConfiguration()
            DispatchQueue.main.async {
                guard let self, self.active else { return }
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
                    .background(.black.opacity(0.46), in: Capsule())
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(.black.opacity(0.54), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Close camera")
                .help("Close camera (Esc)")
            }
            .padding(.leading, 14).padding(.trailing, 10)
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
                    case .denied: Text("Allow NotchIsland in Camera settings.")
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
