import AppKit
import CoreImage

/// A screenshot is the next capture frame at the source's full resolution (not the window, so no
/// controls and no black bars), saved as PNG in ~/Pictures/Lume and copied to the clipboard.
@MainActor
enum Screenshot {
    nonisolated static let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Lume", isDirectory: true)
    private nonisolated static let context = CIContext()

    static func take() {
        guard Capture.shared.current != nil else { return Toast.show(L("No picture to capture.")) }
        let pipe = Capture.shared.pipe
        Capture.shared.mediaQueue.async {
            pipe.shot = { buffer in
                // The buffer belongs to the capture graph: only read it, and off the media queue.
                nonisolated(unsafe) let buffer = buffer
                Task.detached(priority: .userInitiated) {
                    let result = Result { try save(buffer) }
                    await finish(result)
                }
            }
        }
    }

    private nonisolated static func save(_ buffer: CVPixelBuffer) throws -> (URL, Data) {
        guard let png = context.pngRepresentation(of: CIImage(cvPixelBuffer: buffer), format: .RGBA8,
                                                  colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        else { throw CaptureError(L("The picture could not be encoded.")) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        var out = folder.appendingPathComponent("\(stamp.string(from: Date())).png")
        // Two shots in one second must not overwrite each other.
        var n = 2
        while FileManager.default.fileExists(atPath: out.path) {
            out = folder.appendingPathComponent("\(stamp.string(from: Date())) \(n).png")
            n += 1
        }
        try png.write(to: out, options: .atomic)
        out.setTag(ClipLibrary.savedByLume, true)
        return (out, png)
    }

    private static func finish(_ result: Result<(URL, Data), Error>) {
        switch result {
        case .success(let (url, png)):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(png, forType: .png)
            Toast.show(String(format: L("Screenshot saved: %@ (copied)"), url.lastPathComponent), action: L("Show")) {
                LibraryWindow.shared.show(select: url)
            }
            ClipLibrary.shared.reload()
        case .failure(let error):
            Toast.show(String(format: L("Could not save the screenshot: %@"), error.localizedDescription))
        }
    }
}
