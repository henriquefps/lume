@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import QuartzCore

/// Owns the capture session: picks the card and its format, shows every frame as it arrives,
/// plays the card's sound, hands frames to the replay buffer and reconnects on its own.
@MainActor
final class Capture: ObservableObject {
    static let shared = Capture()

    enum Status: Equatable {
        case starting, needsPermission, noDevice, waiting, running
        case failed(String)
    }

    struct Stats: Equatable {
        var fps = 0.0
        var dropped = 0
        var latencyMs = 0.0
        var latencyMaxMs = 0.0
        var width = 0
        var height = 0
    }

    @Published private(set) var status = Status.starting
    @Published private(set) var videoDevices: [AVCaptureDevice] = []
    @Published private(set) var audioDevices: [AVCaptureDevice] = []
    @Published private(set) var outputDevices: [AudioOutputDevice] = []
    @Published private(set) var formats: [FormatOption] = []
    /// The format the session runs now.
    @Published private(set) var current: FormatOption?
    @Published private(set) var stats = Stats()
    @Published var showStats = false

    @Published var videoID = Prefs.videoDevice { didSet { Prefs.videoDevice = videoID; configure(force: true) } }
    @Published var formatKey = Prefs.format { didSet { Prefs.format = formatKey; configure(force: true) } }
    /// "" = no sound, nil = the input named like the card.
    @Published var audioID = Prefs.audioDevice { didSet { Prefs.audioDevice = audioID; configure(force: true) } }
    @Published var outputID = Prefs.outputDevice { didSet { Prefs.outputDevice = outputID; applyAudio() } }
    @Published var volume = Prefs.volume { didSet { Prefs.volume = volume; applyAudio() } }
    @Published var muted = Prefs.muted { didSet { Prefs.muted = muted; applyAudio() } }

    /// The layer the viewer shows. Frames are enqueued from the media queue.
    let layer = AVSampleBufferDisplayLayer()
    /// Called on the main thread when the session (re)starts with a format, or stops (nil).
    var onSource: ((FormatOption?, Bool) -> Void)?

    // Session objects are used on sessionQueue; the pipe on mediaQueue.
    private nonisolated(unsafe) let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "lume.session")
    nonisolated let mediaQueue = DispatchQueue(label: "lume.media", qos: .userInteractive)
    private nonisolated(unsafe) let videoOut = AVCaptureVideoDataOutput()
    private nonisolated(unsafe) let audioOut = AVCaptureAudioDataOutput()
    private nonisolated(unsafe) let preview = AVCaptureAudioPreviewOutput()
    nonisolated let pipe: MediaPipe

    private init() {
        let renderer = layer.sampleBufferRenderer
        var report: (Stats) -> Void = { _ in }
        pipe = MediaPipe(renderer: renderer) { report($0) }
        report = { [weak self] stats in Task { @MainActor in self?.stats = stats } }
    }
    /// uniqueIDs the session runs with now, to skip needless reconfiguration.
    private var active: (video: String?, audio: String?, format: String?) = (nil, nil, nil)
    private var refreshPending = false

    func start() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor.black
        // The layer's clock is the host clock the capture stamps frames with: every frame is due
        // the moment it arrives and shows on the next screen refresh. No queue, no added delay.
        // (Marking buffers "display immediately" would mutate buffers the capture graph shares.)
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMClockGetTime(CMClockGetHostTimeClock()))
            CMTimebaseSetRate(timebase, rate: 1)
            layer.controlTimebase = timebase
        }
        videoOut.alwaysDiscardsLateVideoFrames = true
        videoOut.setSampleBufferDelegate(pipe, queue: mediaQueue)
        audioOut.setSampleBufferDelegate(pipe, queue: mediaQueue)

        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.devicesChanged() }
            }
        }
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            NSLog("Lume: capture runtime error \(error.map { "\($0)" } ?? "?")")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self?.configure(force: true)
            }
        }

        Task {
            // The first launch asks for camera and microphone access; the owner has to click Allow.
            let video = await AVCaptureDevice.requestAccess(for: .video)
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            guard video else { status = .needsPermission; return }
            refreshDevices()
            configure(force: true)
        }
    }

    func stop() {
        sessionQueue.sync { session.stopRunning() }
    }

    private func refreshDevices() {
        videoDevices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera, .continuityCamera], mediaType: .video, position: .unspecified
        ).devices
        audioDevices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .microphone], mediaType: .audio, position: .unspecified
        ).devices
        outputDevices = AudioOutputDevice.all()
    }

    /// Plug and unplug come as a burst of notifications (video and audio interfaces): act once.
    private func devicesChanged() {
        guard !refreshPending else { return }
        refreshPending = true
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            refreshPending = false
            guard status != .needsPermission else { return }
            refreshDevices()
            configure(force: false)
        }
    }

    /// The device the owner chose; the first external one when nothing was chosen yet.
    /// A chosen device that is unplugged is waited for, never swapped for another camera.
    private var videoDevice: AVCaptureDevice? {
        if let videoID { return videoDevices.first { $0.uniqueID == videoID } }
        return videoDevices.first { $0.deviceType == .external } ?? videoDevices.first
    }

    private func audioDevice(for video: AVCaptureDevice) -> AVCaptureDevice? {
        if audioID == "" { return nil }
        if let audioID { return audioDevices.first { $0.uniqueID == audioID } }
        return audioDevices.first { $0.localizedName == video.localizedName }
    }

    func configure(force: Bool) {
        guard status != .needsPermission, status != .starting || force else { return }
        guard let device = videoDevice else {
            formats = []
            current = nil
            status = videoID == nil ? .noDevice : .waiting
            active = (nil, nil, nil)
            sessionQueue.async { [session] in
                session.beginConfiguration()
                session.inputs.forEach(session.removeInput)
                session.commitConfiguration()
            }
            onSource?(nil, false)
            return
        }
        let options = FormatOption.sorted(device.formats.flatMap(Self.options))
        guard let choice = FormatOption.pick(options, saved: formatKey) else {
            status = .failed(L("This device offers no video format Lume can show."))
            return
        }
        let audio = audioDevice(for: device)
        let wanted = (device.uniqueID, audio?.uniqueID, choice.key)
        if !force, active == wanted, status == .running { return }
        active = wanted
        formats = options

        sessionQueue.async { [self] in
            let result = Result { try apply(device: device, format: choice, audio: audio) }
            // On this queue, after commitConfiguration: starting from another queue could land inside
            // the next reconfiguration's begin/commit pair, which AVFoundation answers with an exception.
            if case .success = result, !session.isRunning { session.startRunning() }
            DispatchQueue.main.async { [self] in
                switch result {
                case .success:
                    current = choice
                    status = .running
                    applyAudio()
                    onSource?(choice, audio != nil)
                case .failure(let error):
                    active = (nil, nil, nil)
                    status = .failed(error.localizedDescription)
                    onSource?(nil, false)
                }
            }
        }
    }

    /// Runs on sessionQueue.
    private nonisolated func apply(device: AVCaptureDevice, format option: FormatOption, audio: AVCaptureDevice?) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CaptureError(L("The capture device is busy.")) }
        session.addInput(input)
        guard let (format, range) = Self.find(option, in: device) else { throw CaptureError(L("Format not available.")) }
        try device.lockForConfiguration()
        device.activeFormat = format
        device.activeVideoMinFrameDuration = range.minFrameDuration
        device.activeVideoMaxFrameDuration = range.minFrameDuration
        device.unlockForConfiguration()

        if let audio, let audioInput = try? AVCaptureDeviceInput(device: audio), session.canAddInput(audioInput) {
            session.addInput(audioInput)
        }
        for output in [videoOut, audioOut, preview] as [AVCaptureOutput] where !session.outputs.contains(output) {
            if session.canAddOutput(output) { session.addOutput(output) }
        }
        // The card's native 4:2:0, full size: no conversion or scaling before the screen.
        videoOut.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: option.width,
            kCVPixelBufferHeightKey as String: option.height,
        ]
    }

    private func applyAudio() {
        preview.outputDeviceUniqueID = outputID
        preview.volume = muted ? 0 : Float(volume)
    }

    // MARK: Formats

    private nonisolated static func options(_ format: AVCaptureDevice.Format) -> [FormatOption] {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return format.videoSupportedFrameRateRanges.map {
            FormatOption(width: Int(size.width), height: Int(size.height), fps: Int($0.maxFrameRate.rounded()))
        }
    }

    /// The device format for an option, preferring 4:2:0 (what the screen and encoder take).
    private nonisolated static func find(_ option: FormatOption, in device: AVCaptureDevice) -> (AVCaptureDevice.Format, AVFrameRateRange)? {
        let matches = device.formats.compactMap { format -> (AVCaptureDevice.Format, AVFrameRateRange)? in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard Int(size.width) == option.width, Int(size.height) == option.height,
                  let range = format.videoSupportedFrameRateRanges.first(where: { Int($0.maxFrameRate.rounded()) == option.fps })
            else { return nil }
            return (format, range)
        }
        return matches.first {
            CMFormatDescriptionGetMediaSubType($0.0.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        } ?? matches.first
    }
}

struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Sample buffer delegate on the media queue: screen first, then the replay buffer.
final class MediaPipe: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let renderer: AVSampleBufferVideoRenderer
    private let report: (Capture.Stats) -> Void
    /// Set and read on the media queue only.
    var recorder: ReplayRecorder?
    /// One-shot: gets the next frame's pixel buffer (full source resolution). Media queue only.
    var shot: ((CVPixelBuffer) -> Void)?

    private var frames = 0
    private var drops = 0
    private var latencySum = 0.0
    private var latencyMax = 0.0
    private var windowStart = CACurrentMediaTime()
    private let log = ProcessInfo.processInfo.environment["LUME_STATS_LOG"] != nil

    init(renderer: AVSampleBufferVideoRenderer, report: @escaping (Capture.Stats) -> Void) {
        self.renderer = renderer
        self.report = report
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from _: AVCaptureConnection) {
        guard output is AVCaptureVideoDataOutput else {
            recorder?.append(audio: sample)
            return
        }
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(sample)
        if let shot, let buffer = sample.imageBuffer {
            self.shot = nil
            shot(buffer)
        }

        // Capture timestamps are on the host clock: now minus PTS = capture to screen hand-off.
        let latency = CMClockGetTime(CMClockGetHostTimeClock()).seconds - sample.presentationTimeStamp.seconds
        // The first frames after a (re)start carry stale stamps: leave them out of the stats.
        if (0 ..< 1).contains(latency) {
            frames += 1
            latencySum += latency
            latencyMax = max(latencyMax, latency)
            let now = CACurrentMediaTime()
            if now - windowStart >= 1 {
                let size = sample.imageBuffer.map { (CVPixelBufferGetWidth($0), CVPixelBufferGetHeight($0)) } ?? (0, 0)
                let stats = Capture.Stats(
                    fps: Double(frames) / (now - windowStart), dropped: drops,
                    latencyMs: latencySum / Double(frames) * 1000, latencyMaxMs: latencyMax * 1000,
                    width: size.0, height: size.1
                )
                if log {
                    FileHandle.standardError.write(String(format: "stats fps=%.1f dropped=%d latency=%.1fms max=%.1fms size=%dx%d\n",
                                 stats.fps, stats.dropped, stats.latencyMs, stats.latencyMaxMs, stats.width, stats.height).data(using: .utf8)!)
                }
                report(stats)
                frames = 0
                drops = 0
                latencySum = 0
                latencyMax = 0
                windowStart = now
            }
        }
        recorder?.append(video: sample)
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop _: CMSampleBuffer, from _: AVCaptureConnection) {
        if output is AVCaptureVideoDataOutput { drops += 1 }
    }
}

/// A Core Audio output device (speakers, headphones, HDMI) by UID, as AVCaptureAudioPreviewOutput takes it.
struct AudioOutputDevice: Hashable {
    let uid: String
    let name: String

    static func all() -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
            )
            var streamsSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamsSize) == noErr, streamsSize > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID), let name = string(id, kAudioObjectPropertyName)
            else { return nil }
            return AudioOutputDevice(uid: uid, name: name)
        }
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
