import AppKit
import Carbon
import SwiftUI

enum ShortcutAction: String, CaseIterable, Identifiable {
    case clipboard, call, link, ping
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var defaultKey: String { switch self { case .clipboard: "C"; case .call: "P"; default: "Off" } }
}

@MainActor
final class ShortcutSettings: ObservableObject {
    nonisolated static let keys: [(String, UInt32)] = [
        ("A", 0), ("B", 11), ("C", 8), ("D", 2), ("E", 14), ("F", 3), ("G", 5), ("H", 4),
        ("I", 34), ("J", 38), ("K", 40), ("L", 37), ("M", 46), ("N", 45), ("O", 31),
        ("P", 35), ("Q", 12), ("R", 15), ("S", 1), ("T", 17), ("U", 32), ("V", 9),
        ("W", 13), ("X", 7), ("Y", 16), ("Z", 6),
        ("0", 29), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25),
    ]
    @Published private(set) var keys: [ShortcutAction: String] = [:]
    @Published private(set) var recordedModifiers: [ShortcutAction: UInt] = [:]
    @Published private(set) var useShift: Bool
    @Published private(set) var error: String?
    private var registered: [GlobalHotKey] = []
    private var recording = false
    var perform: (ShortcutAction) -> Void = { _ in }

    init() {
        useShift = UserDefaults.standard.bool(forKey: "shortcuts.shift")
        for action in ShortcutAction.allCases {
            keys[action] = UserDefaults.standard.string(forKey: "shortcuts.\(action.rawValue)") ?? action.defaultKey
            if let saved = UserDefaults.standard.object(forKey: "shortcuts.\(action.rawValue).modifiers") as? NSNumber {
                let raw = saved.uintValue
                let flags = NSEvent.ModifierFlags(rawValue: raw)
                if Self.modifierCount(flags) >= 2 { recordedModifiers[action] = flags.intersection(Self.supportedModifiers).rawValue }
            }
        }
    }
    func setKey(_ key: String, for action: ShortcutAction, modifiers: UInt? = nil) {
        guard key == "Off" || Self.keys.contains(where: { $0.0 == key }) else { return }
        let flags = modifiers.map(NSEvent.ModifierFlags.init(rawValue:))?.intersection(Self.supportedModifiers)
        if let flags, Self.modifierCount(flags) < 2 { return }
        let effective = flags ?? Self.menuModifiers(shift: useShift)
        guard key == "Off" || !keys.contains(where: {
            $0.key != action && $0.value == key && menuModifiers(for: $0.key) == effective
        }) else {
            error = L10n.text("shortcut.alreadyAssigned", fallback: "Another Continoid shortcut uses those keys.")
            return
        }
        keys[action] = key
        recordedModifiers[action] = key == "Off" ? nil : flags?.rawValue
        let stored = "shortcuts.\(action.rawValue)"
        UserDefaults.standard.set(key, forKey: stored)
        if let raw = recordedModifiers[action] { UserDefaults.standard.set(Int(raw), forKey: "\(stored).modifiers") }
        else { UserDefaults.standard.removeObject(forKey: "\(stored).modifiers") }
        register()
    }
    func setShift(_ value: Bool) {
        var used = Set<String>()
        for (action, key) in keys where key != "Off" {
            let raw = recordedModifiers[action] ?? Self.menuModifiers(shift: value).rawValue
            guard used.insert("\(key):\(raw)").inserted else {
                error = L10n.text("shortcut.alreadyAssigned", fallback: "Another Continoid shortcut uses those keys.")
                return
            }
        }
        useShift = value; UserDefaults.standard.set(value, forKey: "shortcuts.shift"); register()
    }
    func register() {
        error = nil
        activate()
    }

    func setRecording(_ value: Bool) {
        recording = value
        activate()
    }

    private func activate() {
        registered.removeAll()
        guard !recording else { return }
        for (index, action) in ShortcutAction.allCases.enumerated() {
            guard let key = Self.keys.first(where: { $0.0 == keys[action] }) else { continue }
            let hotkey = GlobalHotKey(keyCode: key.1,
                modifiers: Self.carbonModifiers(menuModifiers(for: action)),
                identifier: UInt32(index + 1)) { [weak self] in self?.perform(action) }
            if !hotkey.isRegistered { error = "A shortcut is in use by another app. Choose a different key or add Shift." }
            registered.append(hotkey)
        }
    }

    private func menuModifiers(for action: ShortcutAction) -> NSEvent.ModifierFlags {
        recordedModifiers[action].map(NSEvent.ModifierFlags.init(rawValue:)) ?? Self.menuModifiers(shift: useShift)
    }

    nonisolated private static let modifierKeys: [(NSEvent.ModifierFlags, UInt32, String)] = [
        (.control, UInt32(controlKey), "\u{2303}"), (.option, UInt32(optionKey), "\u{2325}"),
        (.shift, UInt32(shiftKey), "\u{21E7}"), (.command, UInt32(cmdKey), "\u{2318}"),
    ]
    nonisolated static let supportedModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    nonisolated static func modifierCount(_ flags: NSEvent.ModifierFlags) -> Int {
        modifierKeys.filter { flags.contains($0.0) }.count
    }

    nonisolated private static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        modifierKeys.reduce(0) { flags.contains($1.0) ? $0 | $1.1 : $0 }
    }

    nonisolated static func prefix(shift: Bool) -> String {
        shift ? "\u{2303}\u{2325}\u{21E7}" : "\u{2303}\u{2325}"
    }

    nonisolated static func label(for key: String, shift: Bool, recorded: UInt? = nil) -> String? {
        guard key != "Off", keys.contains(where: { $0.0 == key }) else { return nil }
        let flags = recorded.map(NSEvent.ModifierFlags.init(rawValue:)) ?? menuModifiers(shift: shift)
        return modifierKeys.filter { flags.contains($0.0) }.map(\.2).joined() + key
    }

    nonisolated static func menuModifiers(shift: Bool) -> NSEvent.ModifierFlags {
        shift ? [.control, .option, .shift] : [.control, .option]
    }
}
