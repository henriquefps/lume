import AppKit
@preconcurrency import AVFoundation
import SwiftUI

/// The viewer window: the picture edge to edge (no visible title bar), so a window capture
/// shows only the game once the controls and window buttons fade out.
@MainActor
final class Viewer: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = Viewer()

    @Published private(set) var fullScreen = false
    private(set) var window: NSWindow?

    func open() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Lume"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 180)
        window.contentView = NSHostingView(rootView: ViewerView()
            .environmentObject(Capture.shared)
            .environmentObject(Replay.shared)
            .environmentObject(self)
            .hfpsTheme())
        window.delegate = self
        if !window.setFrameUsingName("Viewer") { window.center() }
        window.setFrameAutosaveName("Viewer")
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func show() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Window buttons fade with the controls, so the shared window shows only the picture.
    func setChrome(visible: Bool) {
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(kind)?.animator().alphaValue = visible ? 1 : 0
        }
    }

    /// Keeps the window at the source's aspect ratio, so windowed mode has no bars.
    func sourceChanged(_ format: FormatOption?) {
        guard let format, let window else { return }
        window.contentAspectRatio = NSSize(width: format.width, height: format.height)
        let size = window.contentLayoutRect.size
        window.setContentSize(NSSize(width: size.width, height: size.width * CGFloat(format.height) / CGFloat(format.width)))
    }

    /// One source pixel per screen pixel: 1920 x 1080 is 960 x 540 points on a Retina screen.
    func actualSize() {
        guard let window, !fullScreen, let format = Capture.shared.current else { return }
        let scale = window.backingScaleFactor
        // fullSizeContentView: the frame is the content, so the window is exactly the source pixels.
        let size = NSSize(width: CGFloat(format.width) / scale, height: CGFloat(format.height) / scale)
        // Keep the top-left corner, moved only as far as needed to stay on the screen.
        var origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - size.height)
        if let visible = window.screen?.visibleFrame {
            origin.x = max(visible.minX, min(origin.x, visible.maxX - size.width))
            origin.y = max(visible.minY, min(origin.y, visible.maxY - size.height))
        }
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    func windowDidEnterFullScreen(_: Notification) { fullScreen = true }
    func windowDidExitFullScreen(_: Notification) { fullScreen = false }
    func windowWillClose(_: Notification) { NSApp.terminate(nil) }
}

/// Hosts the capture's AVSampleBufferDisplayLayer as the view's own layer.
private struct VideoLayerView: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    final class HostView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context _: Context) -> NSView {
        let view = HostView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_: NSView, context _: Context) {}
}

struct ViewerView: View {
    @EnvironmentObject private var capture: Capture
    @EnvironmentObject private var replay: Replay
    @EnvironmentObject private var viewer: Viewer
    @State private var controlsVisible = true
    @State private var overControls = false
    @State private var idle: Task<Void, Never>?

    var body: some View {
        ZStack {
            VideoLayerView(layer: capture.layer)
                .onTapGesture(count: 2) { viewer.toggleFullScreen() }
            if let message = statusMessage {
                StatusMessage(text: message, permission: capture.status == .needsPermission)
            }
            if capture.showStats {
                StatsView(stats: capture.stats)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 36)
                    .padding(.leading, 12)
            }
            ControlBar()
                .onHover { overControls = $0 }
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 20)
        }
        .background(Color.black)
        // Under the transparent title bar too: the window is the picture, edge to edge.
        .ignoresSafeArea()
        .onContinuousHover { _ in poke() }
        .onAppear { poke() }
    }

    private var statusMessage: String? {
        switch capture.status {
        case .running: return nil
        case .starting: return L("Starting…")
        case .needsPermission:
            return L("Lume needs camera and microphone access to show the capture card. Allow it in System Settings, Privacy and Security.")
        case .noDevice: return L("No capture card found. Connect it and Lume shows it right away.")
        case .waiting: return L("Waiting for the capture card. Lume reconnects as soon as it is plugged back in.")
        case .failed(let message): return message
        }
    }

    /// Any pointer movement shows the controls; 2.5 s without one hides them, the window
    /// buttons and the pointer.
    private func poke() {
        if !controlsVisible {
            withAnimation(.easeOut(duration: 0.15)) { controlsVisible = true }
            viewer.setChrome(visible: true)
        }
        idle?.cancel()
        idle = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, !overControls else { return }
            withAnimation(.easeIn(duration: 0.4)) { controlsVisible = false }
            viewer.setChrome(visible: false)
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}

private struct StatusMessage: View {
    let text: String
    let permission: Bool

    var body: some View {
        VStack(spacing: 12) {
            PhosphorIcon.plug.image(44).foregroundStyle(Theme.mutedForeground)
            Text(text)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if permission {
                Button(L("Open System Settings")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.card))
    }
}

private struct StatsView: View {
    let stats: Capture.Stats

    var body: some View {
        Text(String(format: L("%d x %d, %.1f fps, %d dropped, %.1f ms capture to screen (max %.1f)"),
                    stats.width, stats.height, stats.fps, stats.dropped, stats.latencyMs, stats.latencyMaxMs))
            .font(Theme.Fonts.caption.monospacedDigit())
            .foregroundStyle(Theme.foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.small).fill(Theme.background))
    }
}

/// The controls over the picture, in the window's one card.
private struct ControlBar: View {
    @EnvironmentObject private var capture: Capture
    @EnvironmentObject private var replay: Replay
    @EnvironmentObject private var viewer: Viewer

    var body: some View {
        HStack(spacing: 8) {
            Button { replay.on.toggle() } label: {
                Label {
                    Text(replay.on ? String(format: L("Replay %d min"), replay.minutes) : L("Replay off"))
                } icon: {
                    PhosphorIcon.record.image(16)
                }
                .foregroundStyle(replay.on ? Theme.primary : Theme.foreground)
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .help(L("Turns the replay buffer on or off"))

            Menu {
                SaveClipItems()
            } label: {
                Label { Text(L("Save clip")) } icon: { PhosphorIcon.downloadSimple.image(16) }
            }
            .menuStyle(.button)
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!replay.on || replay.saving)
            .help(L("Saves the last minutes to Movies, Lume"))

            Button { Screenshot.take() } label: {
                Label { Text(L("Screenshot")) } icon: { PhosphorIcon.camera.image(16) }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .disabled(capture.current == nil)
            .help(L("Saves the picture to Pictures, Lume and copies it"))

            Button { LibraryWindow.shared.show() } label: {
                Label { Text(L("Library")) } icon: { PhosphorIcon.filmStrip.image(16) }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .help(L("Opens the library of clips and screenshots"))

            Hairline(axis: .vertical).frame(height: 20)

            Button { capture.muted.toggle() } label: {
                (capture.muted ? PhosphorIcon.speakerSlash : PhosphorIcon.speakerHigh).image(16)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(capture.muted ? L("Unmute") : L("Mute"))
            .help(capture.muted ? L("Unmute") : L("Mute"))
            Slider(value: $capture.volume, in: 0 ... 1)
                .frame(width: 90)
                .accessibilityLabel(L("Volume"))

            Hairline(axis: .vertical).frame(height: 20)

            Button { viewer.actualSize() } label: { PhosphorIcon.frameCorners.image(16) }
                .buttonStyle(.borderless)
                .disabled(viewer.fullScreen || capture.current == nil)
                .accessibilityLabel(L("Actual size"))
                .help(L("Actual size: one source pixel per screen pixel"))
            Button { viewer.toggleFullScreen() } label: {
                (viewer.fullScreen ? PhosphorIcon.cornersIn : PhosphorIcon.cornersOut).image(16)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(viewer.fullScreen ? L("Exit full screen") : L("Full screen"))
            .help(viewer.fullScreen ? L("Exit full screen") : L("Full screen"))
            SettingsLink { PhosphorIcon.gearSix.image(16) }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("Settings"))
                .help(L("Settings"))
        }
        .foregroundStyle(Theme.foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.border, lineWidth: Theme.hairline))
    }
}

/// "Save clip" entries, shared by the control bar, the Clip menu and the menu bar menu.
/// Lengths longer than the buffer window are left out.
struct SaveClipItems: View {
    @EnvironmentObject private var replay: Replay

    var body: some View {
        ForEach(clipLengths.filter { $0 == 0 || $0 <= replay.minutes * 60 }, id: \.self) { seconds in
            Button(clipLabel(seconds)) { replay.save(seconds: seconds) }
        }
    }
}
