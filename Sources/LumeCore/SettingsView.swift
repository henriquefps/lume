import AppKit
import SwiftUI

/// Settings: a short list of screens on the left, one grouped form on the right (hfps settings guide).
struct SettingsView: View {
    enum Screen: String, CaseIterable, Identifiable {
        case video, sound, replay, shortcut, cleanup
        var id: String { rawValue }

        var title: String {
            switch self {
            case .video: return L("Picture")
            case .sound: return L("Sound")
            case .replay: return L("Replay buffer")
            case .shortcut: return L("Shortcuts")
            case .cleanup: return L("Automatic cleanup")
            }
        }

        var icon: PhosphorIcon {
            switch self {
            case .video: return .videoCamera
            case .sound: return .speakerHigh
            case .replay: return .clockCounterClockwise
            case .shortcut: return .keyboard
            case .cleanup: return .broom
            }
        }
    }

    @EnvironmentObject private var capture: Capture
    @EnvironmentObject private var replay: Replay
    @EnvironmentObject private var hotkey: Hotkey
    @State private var screen: Screen? = .video

    var body: some View {
        NavigationSplitView {
            List(selection: $screen) {
                Section { row(.video); row(.sound) } header: { Eyebrow(L("Capture")) }
                Section { row(.replay); row(.shortcut); row(.cleanup) } header: { Eyebrow(L("Clips")) }
            }
            .navigationSplitViewColumnWidth(220)
        } detail: {
            switch screen ?? .video {
            case .video: VideoSettings()
            case .sound: SoundSettings()
            case .replay: ReplaySettings()
            case .shortcut: ShortcutSettings()
            case .cleanup: CleanupSettings()
            }
        }
        .frame(minWidth: 720, minHeight: 460)
        .background(Theme.background)
    }

    private func row(_ screen: Screen) -> some View {
        Label { Text(screen.title) } icon: { screen.icon.image(20).foregroundStyle(Theme.mutedForeground) }
            .padding(.vertical, 4)
            .tag(screen)
    }
}

/// A screen: its title, one sentence on what it covers, then the controls.
private struct SettingsScreen<Content: View>: View {
    let title: String
    let summary: String
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(Theme.Fonts.title).accessibilityAddTraits(.isHeader)
                    Text(summary).font(Theme.Fonts.body).foregroundStyle(Theme.mutedForeground)
                }
            }
            content
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
    }
}

/// A control with the line that says what changing it does.
private struct Explained<Control: View>: View {
    let text: String
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            control
            Text(text).font(Theme.Fonts.caption).foregroundStyle(Theme.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct VideoSettings: View {
    @EnvironmentObject private var capture: Capture

    var body: some View {
        SettingsScreen(title: L("Picture"), summary: L("Which capture device Lume shows and in what resolution and frame rate.")) {
            Section {
                Explained(text: L("Lume remembers it and waits for it when it is unplugged, then reconnects on its own.")) {
                    Picker(L("Device"), selection: $capture.videoID) {
                        if capture.videoID == nil { Text(L("First capture card found")).tag(String?.none) }
                        ForEach(capture.videoDevices, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) }
                        if let id = capture.videoID, !capture.videoDevices.contains(where: { $0.uniqueID == id }) {
                            Text(L("Unplugged device")).tag(Optional(id))
                        }
                    }
                }
                Explained(text: L("What the card sends. Set the console to the same output. 1920 x 1080 at 120 fps is the default; changing it restarts the replay buffer.")) {
                    Picker(L("Format"), selection: Binding(
                        get: { capture.current?.key ?? capture.formatKey ?? "" },
                        set: { capture.formatKey = $0 }
                    )) {
                        if capture.formats.isEmpty { Text(L("No device")).tag("") }
                        ForEach(capture.formats) { Text($0.label).tag($0.key) }
                    }
                    .disabled(capture.formats.isEmpty)
                }
                Explained(text: L("Frame rate and delay over the game, top left. Viewers of a stream see it too.")) {
                    Toggle(L("Show stats on the picture"), isOn: $capture.showStats)
                }
            } footer: {
                if capture.status == .running, capture.stats.fps > 0 {
                    Text(String(format: L("Now: %d x %d, %.1f fps, %.1f ms from capture to screen."),
                                capture.stats.width, capture.stats.height, capture.stats.fps, capture.stats.latencyMs))
                        .font(Theme.Fonts.caption.monospacedDigit()).foregroundStyle(Theme.mutedForeground)
                }
            }
        }
    }
}

private struct SoundSettings: View {
    @EnvironmentObject private var capture: Capture

    var body: some View {
        SettingsScreen(title: L("Sound"), summary: L("Where the game sound comes from, where you hear it and how loud.")) {
            Section {
                Explained(text: L("By default, the input with the card's name. Choose none to keep the game silent and out of the replay buffer.")) {
                    Picker(L("Input"), selection: $capture.audioID) {
                        Text(L("Same as the capture card")).tag(String?.none)
                        Text(L("None")).tag(Optional(""))
                        ForEach(capture.audioDevices, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) }
                    }
                }
                Explained(text: L("Speakers or headphones that play the game. Window sharing captures this sound with the window, whatever the output.")) {
                    Picker(L("Output"), selection: $capture.outputID) {
                        Text(L("System output")).tag(String?.none)
                        ForEach(capture.outputDevices, id: \.uid) { Text($0.name).tag(Optional($0.uid)) }
                    }
                }
                Explained(text: L("Only Lume's sound; the system volume stays as it is. Clips always record at full level.")) {
                    Slider(value: $capture.volume, in: 0 ... 1) { Text(L("Volume")) }
                }
                Explained(text: L("Silences the game here and in a shared window. Clips still record its sound.")) {
                    Toggle(L("Mute"), isOn: $capture.muted)
                }
            }
        }
    }
}

private struct ReplaySettings: View {
    @EnvironmentObject private var replay: Replay

    var body: some View {
        SettingsScreen(title: L("Replay buffer"), summary: L("Lume keeps recording the last minutes on disk, so you can save what just happened.")) {
            Section {
                Explained(text: L("Encodes the picture and sound all the time with the hardware encoder. Turning it off deletes what was buffered.")) {
                    Toggle(L("Replay buffer"), isOn: $replay.on)
                }
                Explained(text: estimate) {
                    Picker(L("Keep the last"), selection: $replay.minutes) {
                        ForEach([1, 2, 5, 10, 15, 20, 30], id: \.self) { Text(String(format: L("%d min"), $0)).tag($0) }
                    }
                }
                Explained(text: L("What the keyboard shortcut saves. The menus offer every length.")) {
                    Picker(L("Shortcut saves"), selection: $replay.clipSeconds) {
                        ForEach(clipLengths, id: \.self) { Text(clipLabel($0)).tag($0) }
                    }
                }
            } footer: {
                Text(status).font(Theme.Fonts.caption.monospacedDigit()).foregroundStyle(Theme.mutedForeground)
            }
            Section {
                Explained(text: L("Clips are MP4 files (HEVC video, AAC sound) named by date and time, copied from the buffer without re-encoding.")) {
                    LabeledContent(L("Clips folder")) {
                        Button {
                            try? FileManager.default.createDirectory(at: Replay.clipsFolder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(Replay.clipsFolder)
                        } label: {
                            Label { Text(L("Show in Finder")) } icon: { PhosphorIcon.folderOpen.image(16) }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
    }

    private var estimate: String {
        guard let bytes = replay.estimatedBytes else { return L("How much Lume keeps on disk.") }
        return String(format: L("How much Lume keeps. About %@ of disk at the current format; older parts are deleted as it goes."),
                      ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
    }

    private var status: String {
        if let error = replay.lastError { return error }
        guard replay.on else { return L("Now: off. Nothing on disk.") }
        return String(format: L("Now: %@ buffered, %@ on disk."), Replay.duration(replay.buffered),
                      ByteCountFormatter.string(fromByteCount: Int64(replay.bytes), countStyle: .file))
    }
}

private struct ShortcutSettings: View {
    @EnvironmentObject private var hotkey: Hotkey
    @EnvironmentObject private var replay: Replay
    @ObservedObject private var screenshot = Hotkey.screenshot

    var body: some View {
        SettingsScreen(title: L("Shortcuts"), summary: L("Keyboard shortcuts that work from any app, even while Lume is in the background.")) {
            Section {
                ShortcutRow(title: L("Save clip"), hotkey: hotkey,
                            help: String(format: L("Saves %@. Click, then press the new keys with at least one of Control, Option or Command. Escape cancels."),
                                         clipLabel(replay.clipSeconds).lowercased()))
                ShortcutRow(title: L("Screenshot"), hotkey: screenshot,
                            help: L("Saves the current picture at the source's full resolution to Pictures, Lume, and copies it."))
            } footer: {
                if hotkey.failed || screenshot.failed {
                    Text(L("Another app already uses this shortcut. Choose a different one."))
                        .font(Theme.Fonts.caption).foregroundStyle(Theme.destructive)
                }
            }
        }
    }
}

private struct ShortcutRow: View {
    let title: String
    @ObservedObject var hotkey: Hotkey
    let help: String
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Explained(text: help) {
            LabeledContent(title) {
                Button(recording ? L("Press the keys…") : hotkey.label) { recording ? stop() : record() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .font(Theme.Fonts.body.monospaced())
            }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        recording = true
        hotkey.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil } // Escape
            if hotkey.set(from: event) { stop() }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { hotkey.register() }
        recording = false
    }
}

private struct CleanupSettings: View {
    @EnvironmentObject private var library: ClipLibrary

    var body: some View {
        SettingsScreen(title: L("Automatic cleanup"), summary: L("Frees disk by deleting old clips from Movies, Lume. Off by default. Screenshots are never deleted.")) {
            Section {
                Explained(text: L("Deletes clips Lume saved that are older than this.")) {
                    Toggle(L("Delete old clips"), isOn: $library.cleanupAgeOn)
                    Stepper(String(format: L("Older than %d days"), library.cleanupDays), value: $library.cleanupDays, in: 1 ... 365)
                        .disabled(!library.cleanupAgeOn)
                }
                Explained(text: L("When the folder is bigger, deletes the oldest clips Lume saved until it fits.")) {
                    Toggle(L("Limit the folder size"), isOn: $library.cleanupSizeOn)
                    Stepper(String(format: L("Keep under %d GB"), library.cleanupGB), value: $library.cleanupGB, in: 1 ... 2000)
                        .disabled(!library.cleanupSizeOn)
                }
            } footer: {
                Text(L("Runs when Lume starts and after each saved clip. Deleted clips do not go to the Trash: they are gone. Clips with Keep on, screenshots and files not marked as Lume clips are never touched."))
                    .font(Theme.Fonts.caption).foregroundStyle(Theme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                LabeledContent(L("Clips folder")) {
                    Button { LibraryWindow.shared.show() } label: {
                        Label { Text(L("Open the library")) } icon: { PhosphorIcon.filmStrip.image(16) }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            } footer: {
                Text(status).font(Theme.Fonts.caption.monospacedDigit()).foregroundStyle(Theme.mutedForeground)
            }
        }
        .onAppear { library.watch() }
    }

    private var status: String {
        let clips = library.clips.filter { !$0.isImage }
        let now = String(format: L("Now: %d clips, %@."), clips.count,
                         ByteCountFormatter.string(fromByteCount: clips.reduce(0) { $0 + $1.bytes }, countStyle: .file))
        guard let last = library.lastCleanup else { return now }
        return now + " " + String(format: L("Last cleanup at %@ deleted %d clips (%@)."),
                                  last.date.formatted(date: .omitted, time: .shortened), last.removed,
                                  ByteCountFormatter.string(fromByteCount: last.bytes, countStyle: .file))
    }
}
