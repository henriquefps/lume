@preconcurrency import AVFoundation
import UniformTypeIdentifiers

/// Continuous recording for the replay buffer: hardware HEVC (VideoToolbox, through AVAssetWriter)
/// and AAC, cut into ~2 s fragmented MP4 segments written to disk. Segments older than the window
/// are deleted. A clip is the init segment plus the newest media segments, concatenated (a valid
/// fragmented MP4) and then remuxed by the caller without re-encoding.
///
/// `append` runs on the capture media queue. Segment files, pruning and clip assembly run on
/// `io`, so a clip never loses a segment to pruning halfway through.
final class ReplayRecorder: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    struct Segment {
        let url: URL
        let duration: Double
        let bytes: Int
    }

    let dir: URL
    let format: FormatOption
    let bitrate: Int
    /// Seconds kept. Changed from the main thread, read on `io`.
    var windowSeconds: Double {
        get { io.sync { window } }
        set { io.async { self.window = newValue } }
    }

    /// (buffered seconds, bytes on disk), on `io`.
    var onUpdate: ((Double, Int) -> Void)?
    /// A reason the buffer stopped on its own (writer error, disk almost full), on any queue.
    var onFailure: ((String) -> Void)?

    private let expectsAudio: Bool
    private let io = DispatchQueue(label: "lume.replay.io", qos: .utility)
    private var window: Double

    // Media queue state.
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var audioFormat: CMFormatDescription?
    private var framesWithoutAudio = 0
    private var start = CMTime.positiveInfinity
    private var failed = false

    // io queue state.
    private var initURL: URL?
    private var segments: [Segment] = []
    private var count = 0

    /// Bits per pixel per frame for HEVC: about 20 Mbit/s at 1080p120, 4K30 and 1440p60 alike.
    static func bitrate(for format: FormatOption) -> Int {
        max(4_000_000, Int(Double(format.width * format.height * format.fps) * 0.08))
    }

    init(dir: URL, format: FormatOption, windowSeconds: Double, expectsAudio: Bool) throws {
        self.dir = dir
        self.format = format
        self.window = windowSeconds
        self.expectsAudio = expectsAudio
        bitrate = Self.bitrate(for: format)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    // MARK: Media queue

    func append(video sample: CMSampleBuffer) {
        guard !failed else { return }
        if writer == nil {
            // Wait up to a second for the first audio buffer, so the init segment has an audio track.
            if expectsAudio, audioFormat == nil, framesWithoutAudio < format.fps {
                framesWithoutAudio += 1
                return
            }
            start(at: sample.presentationTimeStamp)
        }
        guard let writer, writer.status == .writing, let videoInput else { return fail(writer?.error) }
        // shortcut: a frame the encoder is not ready for is skipped (only in the buffer, never on screen).
        if videoInput.isReadyForMoreMediaData { videoInput.append(sample) }
    }

    func append(audio sample: CMSampleBuffer) {
        guard !failed else { return }
        if audioFormat == nil { audioFormat = sample.formatDescription }
        guard let writer, writer.status == .writing, let audioInput, audioInput.isReadyForMoreMediaData,
              sample.presentationTimeStamp >= start else { return }
        // The writer may attach trim info to what it is given: hand it a copy, never the
        // buffer the capture graph (and the sound preview) still reads.
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopy(allocator: nil, sampleBuffer: sample, sampleBufferOut: &copy)
        if let copy { audioInput.append(copy) }
    }

    private func start(at time: CMTime) {
        let writer = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        writer.initialSegmentStartTime = time
        writer.delegate = self

        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: format.width,
            AVVideoHeightKey: format.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: format.fps,
                // A key frame every second: segments (and clips) start on one.
                AVVideoMaxKeyFrameIntervalDurationKey: 1,
                AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        videoInput = video

        if let audioFormat, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: asbd.mSampleRate == 44100 ? 44100 : 48000,
                AVNumberOfChannelsKey: min(2, max(1, Int(asbd.mChannelsPerFrame))),
                AVEncoderBitRateKey: 192_000,
            ], sourceFormatHint: audioFormat)
            audio.expectsMediaDataInRealTime = true
            if writer.canAdd(audio) {
                writer.add(audio)
                audioInput = audio
            }
        }
        guard writer.startWriting() else { return fail(writer.error) }
        writer.startSession(atSourceTime: time)
        start = time
        self.writer = writer
    }

    private func fail(_ error: Error?) {
        guard !failed else { return }
        failed = true
        onFailure?(error?.localizedDescription ?? L("The encoder stopped."))
    }

    /// Stops encoding and deletes every segment. Call on the media queue.
    func stop() {
        failed = true
        writer?.cancelWriting()
        writer = nil
        io.async { [dir] in try? FileManager.default.removeItem(at: dir) }
    }

    // MARK: Segments (io queue)

    func assetWriter(_: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType, segmentReport report: AVAssetSegmentReport?) {
        let duration = report?.trackReports.first { $0.mediaType == .video }?.duration.seconds
        io.async { [self] in
            do {
                switch segmentType {
                case .initialization:
                    let url = dir.appendingPathComponent("init.mp4")
                    try data.write(to: url)
                    initURL = url
                case .separable:
                    count += 1
                    let url = dir.appendingPathComponent(String(format: "seg-%06d.m4s", count))
                    try data.write(to: url)
                    segments.append(Segment(url: url, duration: duration ?? 2, bytes: data.count))
                    prune()
                @unknown default:
                    return
                }
            } catch {
                onFailure?(error.localizedDescription)
            }
        }
    }

    private func prune() {
        while let first = segments.first, buffered - first.duration >= window {
            try? FileManager.default.removeItem(at: first.url)
            segments.removeFirst()
        }
        onUpdate?(buffered, segments.reduce(0) { $0 + $1.bytes })
        let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? .max
        if free < 2_000_000_000 { onFailure?(L("Replay buffer stopped: less than 2 GB free on the disk.")) }
    }

    private var buffered: Double { segments.reduce(0) { $0 + $1.duration } }

    /// Writes the newest segments covering `seconds` (0 = all) after the init segment into `file`.
    /// Returns the seconds it holds, 0 when nothing is buffered yet.
    func writeClip(seconds: Int, to file: URL) throws -> Double {
        try io.sync {
            guard let initURL, !segments.isEmpty else { return 0 }
            var chosen: [Segment] = []
            for segment in segments.reversed() {
                if seconds > 0, chosen.reduce(0, { $0 + $1.duration }) >= Double(seconds) { break }
                chosen.insert(segment, at: 0)
            }
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            for url in [initURL] + chosen.map(\.url) {
                try handle.write(contentsOf: Data(contentsOf: url, options: .alwaysMapped))
            }
            return chosen.reduce(0) { $0 + $1.duration }
        }
    }
}
