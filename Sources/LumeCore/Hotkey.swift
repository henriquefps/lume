import AppKit
import Carbon.HIToolbox

/// The global "save clip" shortcut. Carbon hot keys work in every app without the
/// Accessibility permission an event tap would need.
@MainActor
final class Hotkey: ObservableObject {
    static let shared = Hotkey()

    @Published private(set) var label = Prefs.hotkeyLabel
    @Published private(set) var failed = false
    var action: () -> Void = {}

    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func register() {
        unregister()
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { Hotkey.shared.action() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4C55_4D45), id: 1) // "LUME"
        let status = RegisterEventHotKey(
            UInt32(Prefs.hotkeyCode), UInt32(Prefs.hotkeyModifiers), id, GetApplicationEventTarget(), 0, &ref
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

        Prefs.hotkeyCode = Int(event.keyCode)
        Prefs.hotkeyModifiers = carbon
        Prefs.hotkeyLabel = symbols + (key.isEmpty ? "#\(event.keyCode)" : key)
        label = Prefs.hotkeyLabel
        register()
        return true
    }
}
