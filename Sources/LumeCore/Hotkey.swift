import AppKit
import Carbon.HIToolbox

/// A global shortcut ("save clip", "screenshot"). Carbon hot keys work in every app without the
/// Accessibility permission an event tap would need.
@MainActor
final class Hotkey: ObservableObject {
    static let shared = Hotkey(prefix: "hotkey", id: 1)
    static let screenshot = Hotkey(prefix: "screenshotKey", id: 2)
    private static var all: [UInt32: Hotkey] = [:]
    private static var handler: EventHandlerRef?

    @Published private(set) var label: String
    @Published private(set) var failed = false
    var action: () -> Void = {}

    private let prefix: String
    private let id: UInt32
    private var ref: EventHotKeyRef?

    private init(prefix: String, id: UInt32) {
        self.prefix = prefix
        self.id = id
        label = Prefs.shortcut(prefix).label
        Self.all[id] = self
    }

    func register() {
        unregister()
        if Self.handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                DispatchQueue.main.async { MainActor.assumeIsolated { Hotkey.all[hotKeyID.id]?.action() } }
                return noErr
            }, 1, &spec, nil, &Self.handler)
        }
        let saved = Prefs.shortcut(prefix)
        let status = RegisterEventHotKey(
            UInt32(saved.code), UInt32(saved.modifiers), EventHotKeyID(signature: OSType(0x4C55_4D45), id: id), // "LUME"
            GetApplicationEventTarget(), 0, &ref
        )
        failed = status != noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    /// Saves a new shortcut from a key-down event. Returns false when it has no modifier
    /// (plain letters would fire while typing anywhere); function keys are allowed alone.
    func set(from event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let functionKeys: [NSEvent.SpecialKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12,
                                                  .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20]
        let fKey = event.specialKey.flatMap { functionKeys.firstIndex(of: $0) }.map { "F\($0 + 1)" }
        guard fKey != nil || !flags.subtracting(.shift).isEmpty else { return false }

        var carbon = 0
        if flags.contains(.command) { carbon |= cmdKey }
        if flags.contains(.option) { carbon |= optionKey }
        if flags.contains(.control) { carbon |= controlKey }
        if flags.contains(.shift) { carbon |= shiftKey }
        let key = fKey ?? (event.charactersIgnoringModifiers ?? "").uppercased()
        let symbols = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")

        label = symbols + (key.isEmpty ? "#\(event.keyCode)" : key)
        Prefs.setShortcut(prefix, code: Int(event.keyCode), modifiers: carbon, label: label)
        register()
        return true
    }
}
