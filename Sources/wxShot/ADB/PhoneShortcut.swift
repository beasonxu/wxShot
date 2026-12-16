import AppKit
import Carbon

enum PhoneShortcut: String, CaseIterable {
    case screenshot, recording

    var defaultBinding: (keyCode: UInt32, modifiers: UInt32) {
        (UInt32(self == .screenshot ? kVK_ANSI_S : kVK_ANSI_R), UInt32(controlKey | optionKey | cmdKey))
    }

    private var key: String { "phoneShortcut." + rawValue }

    func current(in defaults: UserDefaults = .standard) -> (keyCode: UInt32, modifiers: UInt32) {
        guard let values = defaults.array(forKey: key) as? [Int], values.count == 2,
              let code = UInt32(exactly: values[0]), code <= UInt16.max,
              let modifiers = UInt32(exactly: values[1]),
              modifiers & ~UInt32(controlKey | optionKey | cmdKey | shiftKey) == 0,
              modifiers != 0 || HotkeyManager.isFunctionKey(code)
        else { return defaultBinding }
        return (code, modifiers)
    }

    func hasCustom(in defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: key) != nil }

    func store(_ code: UInt32, _ modifiers: UInt32, in defaults: UserDefaults = .standard) {
        defaults.set([Int(code), Int(modifiers)], forKey: key)
    }

    func clear(in defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    var display: String {
        let binding = current()
        return HotkeyManager.modifierString(binding.modifiers) + HotkeyManager.keyString(binding.keyCode)
    }

    var title: String {
        switch self {
        case .screenshot: return Self.string("phone_screenshot_shortcut")
        case .recording: return Self.string("phone_recording_shortcut")
        }
    }

    static func string(_ key: String) -> String { Localizer.string(key) }
}
