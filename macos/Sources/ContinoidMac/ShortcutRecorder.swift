import AppKit
import Carbon
import SwiftUI

/// Captures a key press from the focused Settings window while its shortcut button is active.
@MainActor
final class ShortcutRecorder: ObservableObject {
    @Published private(set) var prompt: String?
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var finish: ((String?, UInt?) -> Void)?
    private static weak var current: ShortcutRecorder?

    @discardableResult
    func start(finish: @escaping (String?, UInt?) -> Void) -> Bool {
        guard let window = NSApp.keyWindow else { return false }
        Self.current?.stop()
        Self.current = self
        self.finish = finish
        prompt = L10n.text("shortcut.press", fallback: "Press the keys…")
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard let window, event.window === window else { return event }
            let keyCode = event.keyCode
            let flags = event.modifierFlags.intersection(ShortcutSettings.supportedModifiers)
            let isRepeat = event.isARepeat
            let handled = MainActor.assumeIsolated {
                guard let self else { return false }
                if !isRepeat { self.record(keyCode, flags: flags) }
                return true
            }
            return handled ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        return true
    }

    func stop() { end() }

    private func record(_ keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        switch keyCode {
        case UInt16(kVK_Escape) where flags.isEmpty: end()
        case UInt16(kVK_Delete) where flags.isEmpty: end("Off")
        default:
            if ShortcutSettings.modifierCount(flags) < 2 {
                prompt = L10n.text("shortcut.needsModifiers", fallback: "Hold two modifier keys")
            } else if let key = ShortcutSettings.keys.first(where: { $0.1 == UInt32(keyCode) })?.0 {
                end(key, flags.rawValue)
            } else {
                prompt = L10n.text("shortcut.unsupported", fallback: "Use a letter or number")
            }
        }
    }

    private func end(_ key: String? = nil, _ modifiers: UInt? = nil) {
        guard let done = finish else { return }
        finish = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        monitor = nil
        resignObserver = nil
        prompt = nil
        done(key, modifiers)
    }
}
