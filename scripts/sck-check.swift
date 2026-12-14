// Checks that Lume's window is shareable the way the Openlive helper shares it (ScreenCaptureKit:
// the window alone for the picture, the app's sound through an app filter) and measures what a
// capture gets: frames per second of the window and the sound level.
//   swift scripts/sck-check.swift [seconds]
// Needs the Screen Recording permission for the terminal that runs it.
import AVFoundation
import CoreGraphics
import ScreenCaptureKit

final class Counter: NSObject, SCStreamOutput, @unchecked Sendable {
    var frames = 0, size = CGSize.zero, audioBuffers = 0, peak: Float = 0, sumSquares = 0.0, samples = 0
    func stream(_: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  (info[.status] as? Int) == SCFrameStatus.complete.rawValue, let image = sample.imageBuffer else { return }
            frames += 1
            size = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        case .audio:
            audioBuffers += 1
            try? sample.withAudioBufferList { list, _ in
                for buffer in list {
                    let floats = buffer.mData!.assumingMemoryBound(to: Float.self)
                    for i in 0 ..< Int(buffer.mDataByteSize) / 4 {
                        peak = max(peak, abs(floats[i])); sumSquares += Double(floats[i] * floats[i]); samples += 1
                    }
                }
            }
        default: break
        }
    }
}

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "") ?? 10
guard CGPreflightScreenCaptureAccess() else { print("No Screen Recording permission for this terminal."); exit(1) }
let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
guard let window = content.windows.first(where: { $0.owningApplication?.applicationName == "Lume" && $0.title == "Lume" }),
      let app = window.owningApplication, let display = content.displays.first else {
    print("Lume's window is NOT in the shareable list."); exit(1)
}
print("Shareable window: \"\(window.title ?? "")\" of \(app.applicationName) (\(app.bundleIdentifier), pid \(app.processID)), \(Int(window.frame.width))x\(Int(window.frame.height)) pt, on screen: \(window.isOnScreen)")

let counter = Counter()
let queue = DispatchQueue(label: "sck")
let scale = Int(NSScreen.main?.backingScaleFactor ?? 1)
let video = SCStreamConfiguration()
video.width = Int(window.frame.width) * scale
video.height = Int(window.frame.height) * scale
video.minimumFrameInterval = CMTime(value: 1, timescale: 120)
video.showsCursor = false
video.queueDepth = 6
let videoStream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: video, delegate: nil)
try videoStream.addStreamOutput(counter, type: .screen, sampleHandlerQueue: queue)

let audio = SCStreamConfiguration()
audio.capturesAudio = true
audio.excludesCurrentProcessAudio = true
audio.sampleRate = 48000
audio.channelCount = 2
audio.width = 2
audio.height = 2
audio.minimumFrameInterval = CMTime(value: 1, timescale: 1)
let audioStream = SCStream(filter: SCContentFilter(display: display, including: [app], exceptingWindows: []), configuration: audio, delegate: nil)
try audioStream.addStreamOutput(counter, type: .audio, sampleHandlerQueue: queue)
try audioStream.addStreamOutput(counter, type: .screen, sampleHandlerQueue: DispatchQueue(label: "ignored"))

try await videoStream.startCapture()
try await audioStream.startCapture()
try await Task.sleep(for: .seconds(seconds))
try await videoStream.stopCapture()
try await audioStream.stopCapture()

queue.sync {
    let rms = counter.samples > 0 ? sqrt(counter.sumSquares / Double(counter.samples)) : 0
    print(String(format: "Window capture: %d frames in %.0f s = %.1f fps, %dx%d px", counter.frames, seconds, Double(counter.frames) / seconds, Int(counter.size.width), Int(counter.size.height)))
    print(String(format: "App sound: %d buffers, peak %.1f dBFS, RMS %.1f dBFS", counter.audioBuffers, 20 * log10(max(counter.peak, 1e-9)), 20 * log10(max(rms, 1e-9))))
}
