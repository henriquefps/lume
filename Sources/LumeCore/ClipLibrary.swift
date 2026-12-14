import AppKit
@preconcurrency import AVFoundation

/// A video file in ~/Movies/Lume.
struct Clip: Identifiable, Hashable {
    let url: URL
    let date: Date
    let bytes: Int64
    /// Tagged when Lume saved it: only these are ever cleaned up automatically.
    let savedByLume: Bool
    /// The owner's "keep" pin: protects a clip from automatic cleanup.
    let keep: Bool
    var id: URL { url }
}

/// The clips folder as the library and the cleanup see it. Watches the folder, so files added or
/// removed outside the app show up too.
@MainActor
final class ClipLibrary: ObservableObject {
    static let shared = ClipLibrary()
    /// Extended attributes on the clip files themselves, so they follow a rename in Finder.
    nonisolated static let savedByLume = "dev.hfps.lume.clip"
    nonisolated static let keepTag = "dev.hfps.lume.keep"

    @Published private(set) var clips: [Clip] = []
    @Published private(set) var durations: [URL: Double] = [:]
    @Published var selection: Set<URL> = []
    @Published private(set) var lastCleanup: (date: Date, removed: Int, bytes: Int64)?

    @Published var cleanupAgeOn = Prefs.cleanupAgeOn { didSet { Prefs.cleanupAgeOn = cleanupAgeOn } }
    @Published var cleanupDays = Prefs.cleanupDays { didSet { Prefs.cleanupDays = cleanupDays } }
    @Published var cleanupSizeOn = Prefs.cleanupSizeOn { didSet { Prefs.cleanupSizeOn = cleanupSizeOn } }
    @Published var cleanupGB = Prefs.cleanupGB { didSet { Prefs.cleanupGB = cleanupGB } }

    var totalBytes: Int64 { clips.reduce(0) { $0 + $1.bytes } }

    private var watcher: DispatchSourceFileSystemObject?
    private let thumbnails = NSCache<NSURL, NSImage>()

    // MARK: Folder

    func reload() {
        let folder = Replay.clipsFolder
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        clips = urls.compactMap { url -> Clip? in
            guard ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
            else { return nil }
            return Clip(url: url, date: values.creationDate ?? .distantPast, bytes: Int64(values.fileSize ?? 0),
                        savedByLume: url.hasTag(Self.savedByLume), keep: url.hasTag(Self.keepTag))
        }
        .sorted { $0.date > $1.date }
        selection = selection.filter { url in clips.contains { $0.url == url } }
        for clip in clips where durations[clip.url] == nil {
            Task {
                if let time = try? await AVURLAsset(url: clip.url).load(.duration) { durations[clip.url] = time.seconds }
            }
        }
    }

    /// Starts watching the folder (once) and loads it.
    func watch() {
        guard watcher == nil else { return reload() }
        try? FileManager.default.createDirectory(at: Replay.clipsFolder, withIntermediateDirectories: true)
        let fd = open(Replay.clipsFolder.path, O_EVTONLY)
        guard fd >= 0 else { return reload() }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated {
                // The folder itself was moved or deleted: watch the new one.
                if source.data.contains(.delete) || source.data.contains(.rename) {
                    source.cancel()
                    self.watcher = nil
                    self.watch()
                } else {
                    self.reload()
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
        reload()
    }

    func thumbnail(for url: URL) async -> NSImage? {
        if let cached = thumbnails.object(forKey: url as NSURL) { return cached }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 180)
        guard let (image, _) = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)) else { return nil }
        let thumb = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        thumbnails.setObject(thumb, forKey: url as NSURL)
        return thumb
    }

    // MARK: Actions

    func setKeep(_ urls: Set<URL>, _ keep: Bool) {
        for url in urls { url.setTag(Self.keepTag, keep) }
        reload()
    }

    /// Moves to the Trash (the owner can put them back). Returns what failed.
    @discardableResult
    func trash(_ urls: Set<URL>) -> [String] {
        var failed: [String] = []
        for url in urls {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { failed.append(url.lastPathComponent) }
        }
        selection.subtract(urls)
        reload()
        return failed
    }

    func reveal(_ urls: Set<URL>) {
        NSWorkspace.shared.activateFileViewerSelecting(Array(urls))
    }

    // MARK: Automatic cleanup

    /// Runs on launch and after each saved clip.
    func clipSaved() {
        cleanup()
        reload()
    }

    /// Deletes permanently (the point is to free disk) what the rules select. Off by default.
    func cleanup() {
        guard cleanupAgeOn || cleanupSizeOn else { return }
        reload()
        let doomed = Self.toDelete(clips, now: Date(),
                                   maxAgeDays: cleanupAgeOn ? cleanupDays : nil,
                                   maxBytes: cleanupSizeOn ? Int64(cleanupGB) * 1_000_000_000 : nil)
        var removed = 0
        var bytes: Int64 = 0
        for clip in doomed where (try? FileManager.default.removeItem(at: clip.url)) != nil {
            removed += 1
            bytes += clip.bytes
        }
        lastCleanup = (Date(), removed, bytes)
        if removed > 0 { reload() }
    }

    /// Oldest first, only clips Lume saved and the owner did not pin: older than `maxAgeDays`, then
    /// as many more as it takes to bring the whole folder under `maxBytes`.
    nonisolated static func toDelete(_ clips: [Clip], now: Date, maxAgeDays: Int?, maxBytes: Int64?) -> [Clip] {
        var total = clips.reduce(0) { $0 + $1.bytes }
        var doomed: [Clip] = []
        for clip in clips.filter({ $0.savedByLume && !$0.keep }).sorted(by: { $0.date < $1.date }) {
            let tooOld = maxAgeDays.map { clip.date < now.addingTimeInterval(-Double($0) * 86400) } ?? false
            let tooBig = maxBytes.map { total > $0 } ?? false
            guard tooOld || tooBig else { break }
            doomed.append(clip)
            total -= clip.bytes
        }
        return doomed
    }
}

extension URL {
    func hasTag(_ name: String) -> Bool {
        getxattr(path, name, nil, 0, 0, 0) >= 0
    }

    func setTag(_ name: String, _ on: Bool) {
        if on {
            _ = setxattr(path, name, "1", 1, 0, 0)
        } else {
            _ = removexattr(path, name, 0)
        }
    }
}
