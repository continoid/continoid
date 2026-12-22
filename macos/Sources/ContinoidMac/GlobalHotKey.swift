import Carbon
import Foundation

@MainActor
final class GlobalHotKey {
    /// Holds the Carbon references and callback state so they stay alive until `RemoveEventHandler`
    /// runs on the main thread, even if `GlobalHotKey.deinit` executes off the main actor.
    private final class Registration: @unchecked Sendable {
        let identifier: UInt32
        var action: (@MainActor () -> Void)?
        var hotKeyRef: EventHotKeyRef?
        var handlerRef: EventHandlerRef?

        init(identifier: UInt32, action: @escaping @MainActor () -> Void) {
            self.identifier = identifier
            self.action = action
        }

        func unregister() {
            action = nil
            if let hotKeyRef {
                UnregisterEventHotKey(hotKeyRef)
                self.hotKeyRef = nil
            }
            if let handlerRef {
                RemoveEventHandler(handlerRef)
                self.handlerRef = nil
            }
        }
    }

    private let registration: Registration
    private(set) var isRegistered = false

    init(keyCode: UInt32, modifiers: UInt32, identifier: UInt32 = 1, action: @escaping @MainActor () -> Void) {
        let registration = Registration(identifier: identifier, action: action)
        self.registration = registration
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            let box = Unmanaged<Registration>.fromOpaque(userData).takeUnretainedValue()
            var pressed = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed) == noErr,
                pressed.signature == OSType(0x4252_4447), pressed.id == box.identifier else {
                return OSStatus(eventNotHandledErr)
            }
            Task { @MainActor in box.action?() }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(registration).toOpaque(),
            &registration.handlerRef
        )
        let signature = OSType(0x4252_4447) // "BRDG"
        let hotKeyID = EventHotKeyID(signature: signature, id: identifier)
        isRegistered = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &registration.hotKeyRef) == noErr
    }

    deinit {
        let registration = self.registration
        if Thread.isMainThread {
            registration.unregister()
        } else {
            DispatchQueue.main.async {
                registration.unregister()
            }
        }
    }
}
