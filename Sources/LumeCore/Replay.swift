import AppKit
@preconcurrency import AVFoundation

/// The replay buffer as the UI sees it: on or off, how long, what is buffered, saving clips.
@MainActor
final class Replay: ObservableObject {
    static let shared = Replay()

    @Published var on = Prefs.replayOn { didSet { Prefs.replayOn = on; restart() } }
    @Published var minutes = Prefs.replayMinutes {
        didSet { Prefs.replayMinutes = minutes; recorder?.windowSeconds = Double(minutes * 60) }
    }
    /// What the shortcut saves, in seconds. 0 = the whole buffer.
    @Published var clipSeconds = Prefs.clipSeconds { didSet { Prefs.clipSeconds = clipSeconds } }
    @Published private(set) var buffered = 0.0
    @Published private(set) var bytes = 0
    @Published private(set) var saving = false
    @Published private(set) var lastError: String?

    /// Segments live here while the buffer runs; deleted on launch, on quit and when turned off.
    nonisolated static let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("dev.hfps.lume/Replay", isDirectory: true)
    nonisolated static let clipsFolder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Lume", isDirectory: true)

    private var recorder: ReplayRecorder?
    private var source: (format: FormatOption, audio: Bool)?

    static func deleteLeftovers() {
        try? FileManager.default.removeItem(at: root)
    }

    /// The format the capture runs at changed (nil = no picture). The buffer starts over:
    /// segments of different formats cannot be joined without re-encoding.
    func sourceChanged(_ format: FormatOption?, audio: Bool) {
        source = format.map { ($0, audio) }
        restart()
    }

    private func restart() {
        stopRecorder()
        guard on, let source else { return }
        do {
            let recorder = try ReplayRecorder(
                dir: Self.root.appendingPathComponent(UUID().uuidString, isDirectory: true),
                format: source.format, windowSeconds: Double(minutes * 60), expectsAudio: source.audio
            )
            recorder.onUpdate = { [weak self] seconds, bytes in
                Task { @MainActor in
                    self?.buffered = seconds
                    self?.bytes = bytes
                }
            }
            recorder.onFailure = { [weak self] message in
                Task { @MainActor in
                    guard let self, self.recorder === recorder else { return }
                    self.lastError = message
                    self.on = false
                    Toast.show(message)
                }
            }
            lastError = nil
            self.recorder = recorder
            let pipe = Capture.shared.pipe
            Capture.shared.mediaQueue.async { pipe.recorder = recorder }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func stopRecorder() {
        guard let old = recorder else { return }
        recorder = nil
        buffered = 0
        bytes = 0
        let pipe = Capture.shared.pipe
        Capture.shared.mediaQueue.async {
            if pipe.recorder === old { pipe.recorder = nil }
            old.stop()
        }
    }

    /// Stops and deletes the buffer before quitting.
    func shutdown() {
        stopRecorder()
        Capture.shared.mediaQueue.sync {}
        Self.deleteLeftovers()
    }

    /// Estimated disk use of a full buffer at the current format.
    var estimatedBytes: Int? {
        source.map { ReplayRecorder.bitrate(for: $0.format) / 8 * minutes * 60 }
    }

    /// Saves the last `seconds` (0 = whole buffer, never more than is buffered) to ~/Movies/Lume.
    func save(seconds: Int) {
        guard let recorder else { return Toast.show(L("Turn on the replay buffer to save clips.")) }
        guard !saving else { return }
        saving = true
        Task.detached(priority: .userInitiated) {
            let result: Result<(URL, Double), Error>
            do { result = .success(try await Self.export(recorder, seconds: seconds)) } catch { result = .failure(error) }
            await MainActor.run {
                self.saving = false
                switch result {
                case .success(let (url, duration)):
                    Toast.show(String(format: L("Clip saved: %@ (%@)"), url.lastPathComponent, Self.duration(duration)),
                               action: L("Show")) { LibraryWindow.shared.show(select: url) }
                    ClipLibrary.shared.clipSaved()
                case .failure(let error):
                    Toast.show(String(format: L("Could not save the clip: %@"), error.localizedDescription))
                }
            }
        }
    }

    private nonisolated static func export(_ recorder: ReplayRecorder, seconds: Int) async throws -> (URL, Double) {
        let joined = FileManager.default.temporaryDirectory.appendingPathComponent("lume-clip-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: joined) }
        let duration = try recorder.writeClip(seconds: seconds, to: joined)
        guard duration > 0 else { throw CaptureError(L("Nothing is buffered yet.")) }

        try FileManager.default.createDirectory(at: clipsFolder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let out = clipsFolder.appendingPathComponent("\(stamp.string(from: Date())).mp4")

        // Remux only: passthrough copies the HEVC and AAC samples into a regular MP4 starting at zero.
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: joined), presetName: AVAssetExportPresetPassthrough) else {
            throw CaptureError(L("The clip could not be prepared."))
        }
        // Written elsewhere and moved in when complete: the library never lists a half-written clip.
        let partial = FileManager.default.temporaryDirectory.appendingPathComponent("lume-export-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: partial) }
        export.outputURL = partial
        export.outputFileType = .mp4
        await export.export()
        if let error = export.error { throw error }
        guard export.status == .completed else { throw CaptureError(L("The clip could not be prepared.")) }
        try FileManager.default.moveItem(at: partial, to: out)
        out.setTag(ClipLibrary.savedByLume, true)
        return (out, duration)
    }

    nonisolated static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
