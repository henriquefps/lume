import Carbon.HIToolbox
import Foundation

/// Everything Lume remembers, in UserDefaults. Read and written on the main thread.
enum Prefs {
    private static let d = UserDefaults.standard

    static func register() {
        d.register(defaults: [
            "volume": 1.0,
            "replayMinutes": 5,
            "clipSeconds": 60,
            "hotkeyCode": kVK_ANSI_S,
            "hotkeyModifiers": controlKey | optionKey | cmdKey,
            "hotkeyLabel": "⌃⌥⌘S",
            "screenshotKeyCode": kVK_ANSI_P,
            "screenshotKeyModifiers": controlKey | optionKey | cmdKey,
            "screenshotKeyLabel": "⌃⌥⌘P",
            "cleanupDays": 30,
            "cleanupGB": 50,
        ])
    }

    /// AVCaptureDevice.uniqueID of the video source.
    static var videoDevice: String? { get { d.string(forKey: "videoDevice") } set { d.set(newValue, forKey: "videoDevice") } }
    /// FormatOption.key, e.g. "1920x1080@120".
    static var format: String? { get { d.string(forKey: "format") } set { d.set(newValue, forKey: "format") } }
    /// AVCaptureDevice.uniqueID of the audio source. nil = the input named like the video device.
    static var audioDevice: String? { get { d.string(forKey: "audioDevice") } set { d.set(newValue, forKey: "audioDevice") } }
    /// Core Audio device UID of the output. nil = system output.
    static var outputDevice: String? { get { d.string(forKey: "outputDevice") } set { d.set(newValue, forKey: "outputDevice") } }
    static var volume: Double { get { d.double(forKey: "volume") } set { d.set(newValue, forKey: "volume") } }
    static var muted: Bool { get { d.bool(forKey: "muted") } set { d.set(newValue, forKey: "muted") } }
    static var replayOn: Bool { get { d.bool(forKey: "replayOn") } set { d.set(newValue, forKey: "replayOn") } }
    static var replayMinutes: Int { get { d.integer(forKey: "replayMinutes") } set { d.set(newValue, forKey: "replayMinutes") } }
    /// Length the shortcut saves. 0 = the whole buffer.
    static var clipSeconds: Int { get { d.integer(forKey: "clipSeconds") } set { d.set(newValue, forKey: "clipSeconds") } }
    /// Automatic cleanup of the clips folder, off by default.
    static var cleanupAgeOn: Bool { get { d.bool(forKey: "cleanupAgeOn") } set { d.set(newValue, forKey: "cleanupAgeOn") } }
    static var cleanupDays: Int { get { d.integer(forKey: "cleanupDays") } set { d.set(newValue, forKey: "cleanupDays") } }
    static var cleanupSizeOn: Bool { get { d.bool(forKey: "cleanupSizeOn") } set { d.set(newValue, forKey: "cleanupSizeOn") } }
    static var cleanupGB: Int { get { d.integer(forKey: "cleanupGB") } set { d.set(newValue, forKey: "cleanupGB") } }
    /// A global shortcut's key code, Carbon modifiers and label, stored under `<prefix>Code`, `<prefix>Modifiers`, `<prefix>Label`.
    static func shortcut(_ prefix: String) -> (code: Int, modifiers: Int, label: String) {
        (d.integer(forKey: prefix + "Code"), d.integer(forKey: prefix + "Modifiers"), d.string(forKey: prefix + "Label") ?? "")
    }

    static func setShortcut(_ prefix: String, code: Int, modifiers: Int, label: String) {
        d.set(code, forKey: prefix + "Code")
        d.set(modifiers, forKey: prefix + "Modifiers")
        d.set(label, forKey: prefix + "Label")
    }
}

/// One resolution and frame rate a device offers, e.g. 1920x1080 at 120 fps.
public struct FormatOption: Hashable, Identifiable, Sendable {
    public let width: Int
    public let height: Int
    public let fps: Int

    public var id: String { key }
    public var key: String { "\(width)x\(height)@\(fps)" }
    public var label: String { "\(width) x \(height), \(fps) fps" }

    public init(width: Int, height: Int, fps: Int) {
        self.width = width
        self.height = height
        self.fps = fps
    }

    /// Unique options, biggest picture first, then highest frame rate.
    public static func sorted(_ all: [FormatOption]) -> [FormatOption] {
        Array(Set(all)).sorted {
            ($0.width * $0.height, $0.fps) > ($1.width * $1.height, $1.fps)
        }
    }

    /// The saved option if the device still offers it, else 1080p at its highest rate,
    /// else the option with the most pixels per second.
    public static func pick(_ options: [FormatOption], saved: String?) -> FormatOption? {
        if let saved, let match = options.first(where: { $0.key == saved }) { return match }
        let hd = options.filter { $0.width == 1920 && $0.height == 1080 }.max { $0.fps < $1.fps }
        return hd ?? options.max { $0.width * $0.height * $0.fps < $1.width * $1.height * $1.fps }
    }
}

/// Clip lengths offered in menus. 0 = the whole buffer.
let clipLengths = [30, 60, 120, 300, 0]

func clipLabel(_ seconds: Int) -> String {
    switch seconds {
    case 0: return L("Whole buffer")
    case ..<60: return String(format: L("Last %d s"), seconds)
    default: return String(format: L("Last %d min"), seconds / 60)
    }
}

/// Localized UI string (English is the key; pt-BR in Resources/Localization).
func L(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
