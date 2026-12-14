import AppKit
import SwiftUI

/// A short confirmation in its own floating panel at the top of the screen, outside the viewer
/// window, so a window capture of Lume (the stream) never shows it. Visible over full screen too.
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?

    /// `action`: an optional button (e.g. "Show"); the panel then takes clicks and stays longer.
    static func show(_ text: String, action: String? = nil, perform: @escaping () -> Void = {}) {
        let panel = panel ?? makePanel()
        Self.panel = panel
        panel.ignoresMouseEvents = action == nil
        let host = NSHostingView(rootView: ToastView(text: text, action: action) {
            panel.orderOut(nil)
            perform()
        }.hfpsTheme())
        panel.contentView = host
        let size = host.fittingSize
        let screen = (NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible })?.screen ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 16,
                                  width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        NSAccessibility.post(element: host, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])

        hide?.cancel()
        let work = DispatchWorkItem { panel.orderOut(nil) }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (action == nil ? 3 : 6), execute: work)
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.sharingType = .none
        return panel
    }
}

private struct ToastView: View {
    let text: String
    let action: String?
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(Theme.Fonts.bodyMedium)
            if let action {
                Button(action, action: perform).buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.border, lineWidth: Theme.hairline))
        .fixedSize()
        .padding(1)
    }
}
