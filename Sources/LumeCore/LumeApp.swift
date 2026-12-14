import AppKit
import SwiftUI

public struct LumeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    public init() {
        Theme.Fonts.register()
        Prefs.register()
    }

    public var body: some Scene {
        // The menu bar extra comes first: with Settings first, SwiftUI opens it at launch.
        MenuBarExtra {
            Button(L("Show Lume")) { Viewer.shared.show() }
            Divider()
            ClipMenu()
            Divider()
            SettingsLink { Text(L("Settings…")) }
            Button(L("Quit Lume")) { NSApp.terminate(nil) }
        } label: {
            Image(nsImage: PhosphorIcon.record.nsImage(16))
        }

        Settings {
            SettingsView()
                .environmentObject(Capture.shared)
                .environmentObject(Replay.shared)
                .environmentObject(Hotkey.shared)
                .hfpsTheme()
        }
        .commands {
            CommandGroup(before: .toolbar) {
                Button(L("Actual size")) { Viewer.shared.actualSize() }
                    .keyboardShortcut("1")
                ToggleStatsItem()
                Divider()
            }
            CommandMenu(L("Clip")) { ClipMenu() }
        }
    }
}

/// Replay toggle and save entries: the Clip menu and the menu bar menu.
private struct ClipMenu: View {
    @ObservedObject private var replay = Replay.shared
    @ObservedObject private var hotkey = Hotkey.shared

    var body: some View {
        Toggle(L("Replay buffer"), isOn: $replay.on)
        Divider()
        Group {
            Button(String(format: L("Save clip (%@, %@)"), clipLabel(replay.clipSeconds).lowercased(), hotkey.label)) {
                replay.save(seconds: replay.clipSeconds)
            }
            SaveClipItems()
        }
        .environmentObject(replay)
        .disabled(!replay.on || replay.saving)
        Divider()
        Button(L("Show clips folder")) {
            try? FileManager.default.createDirectory(at: Replay.clipsFolder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Replay.clipsFolder)
        }
    }
}

private struct ToggleStatsItem: View {
    @ObservedObject private var capture = Capture.shared

    var body: some View {
        Toggle(L("Show stats"), isOn: $capture.showStats).keyboardShortcut("i")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        MainActor.assumeIsolated {
            // Segments left by a crash or a forced quit: the buffer never outlives the app.
            Replay.deleteLeftovers()
            let capture = Capture.shared
            capture.onSource = { format, audio in
                Viewer.shared.sourceChanged(format)
                Replay.shared.sourceChanged(format, audio: audio)
            }
            Viewer.shared.open()
            capture.start()
            Hotkey.shared.action = { Replay.shared.save(seconds: Replay.shared.clipSeconds) }
            Hotkey.shared.register()
        }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        MainActor.assumeIsolated { Viewer.shared.show() }
        return true
    }

    func applicationWillTerminate(_: Notification) {
        MainActor.assumeIsolated {
            Replay.shared.shutdown()
            Capture.shared.stop()
        }
    }
}
