import SwiftUI

/// Stable IDs are saved in display order, independently of the currently connected phone.
enum PanelShortcut: String, CaseIterable {
    case files, messages, calls, link, notifications
    case screen, camera, lock, find, ping
    case dnd, silence, media, macCall
    case send, browse, photos, tray, transfers

    static let groups: [[Self]] = [
        [.files, .messages, .calls, .link, .notifications],
        [.screen, .camera, .lock, .find, .ping],
        [.dnd, .silence, .media, .macCall],
    ]
    static let fileActions: [Self] = [.send, .browse, .photos, .tray, .transfers]

    var title: String {
        switch self {
        case .files: L10n.text("settings.files", fallback: "Files")
        case .messages: L10n.text("sms.window", fallback: "Messages")
        case .calls: L10n.text("calls.window", fallback: "Calls")
        case .link: L10n.text("shortcuts.link", fallback: "Send Link")
        case .notifications: PhoneGlanceTab.notifications.title
        case .screen: L10n.text("shortcuts.screen", fallback: "Show Screen")
        case .camera: L10n.text("shortcuts.camera", fallback: "Take Photo")
        case .lock: L10n.text("shortcuts.lock", fallback: "Lock Device")
        case .find: L10n.text("shortcuts.find", fallback: "Find Device")
        case .ping: L10n.text("shortcuts.ping", fallback: "Play Short Alert")
        case .dnd: L10n.text("panel.dnd.menu", fallback: "Do Not Disturb")
        case .silence: L10n.text("panel.silence.menu", fallback: "Silence Device")
        case .media: L10n.text("shortcuts.media", fallback: "Mac Media Player")
        case .macCall: L10n.text("callMedia.onCall", fallback: "I'm on a call")
        case .send: L10n.text("panel.sendFiles", fallback: "Send files")
        case .browse: L10n.text("phonefiles.entry", fallback: "Android files")
        case .photos: PhoneGlanceTab.photos.title
        case .tray: L10n.text("shortcuts.tray", fallback: "File Tray")
        case .transfers: L10n.text("history.entry", fallback: "File transfers")
        }
    }

    var symbol: String {
        switch self {
        case .files: "folder"
        case .messages: "message.fill"
        case .calls: "phone.fill"
        case .link: "link"
        case .notifications: "bell.fill"
        case .screen: "rectangle.on.rectangle"
        case .camera: "camera.fill"
        case .lock: "lock.fill"
        case .find: "iphone.radiowaves.left.and.right"
        case .ping: "wave.3.right"
        case .dnd: "moon.fill"
        case .silence: "bell.slash.fill"
        case .media: "music.note"
        case .macCall: "phone.and.waveform"
        case .send: "square.and.arrow.up"
        case .browse: "folder"
        case .photos: "photo.on.rectangle"
        case .tray: "tray.full"
        case .transfers: "arrow.up.arrow.down"
        }
    }

    /// The layout follows pairing, not the transient session or its feature handshake.
    /// A trusted phone can briefly look offline between retry attempts.
    func isVisible(in model: PanelModel) -> Bool {
        switch self {
        case .files, .tray, .transfers: true
        case .macCall: model.callMediaEnabled
        default: model.hasPairedDevice || model.isConnected
        }
    }

    /// Reserved slots are disabled until the selected phone can actually service them.
    func isAvailable(in model: PanelModel) -> Bool {
        switch self {
        case .files, .tray, .transfers, .macCall: isVisible(in: model)
        case .messages: model.isConnected && model.messagesUnread != nil
        case .notifications: model.isConnected && model.resolvedTargetDeviceID.map(model.phoneNotificationsAvailability.contains) == true
        case .send: model.isConnected || model.canQueueOfflineFiles
        case .photos: model.isConnected && model.available.contains(.files)
        default: model.isConnected
        }
    }
}

struct PanelShortcuts: RawRepresentable, Equatable {
    private(set) var pinned: [PanelShortcut] = [.files, .messages, .screen, .find]

    init() {}

    init?(rawValue: String) {
        var seen = Set<PanelShortcut>()
        pinned = rawValue.split(separator: ",").compactMap { PanelShortcut(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
        // An empty list deliberately puts everything in More.
        if !rawValue.isEmpty && pinned.isEmpty { return nil }
    }

    var rawValue: String { pinned.map(\.rawValue).joined(separator: ",") }

    mutating func toggle(_ shortcut: PanelShortcut) {
        if let index = pinned.firstIndex(of: shortcut) { pinned.remove(at: index) }
        else { pinned.append(shortcut) }
    }

    mutating func move(_ shortcut: PanelShortcut, by offset: Int) {
        guard let index = pinned.firstIndex(of: shortcut), pinned.indices.contains(index + offset) else { return }
        pinned.remove(at: index)
        pinned.insert(shortcut, at: index + offset)
    }

    mutating func move(_ shortcut: PanelShortcut, to target: PanelShortcut) -> Bool {
        guard let from = pinned.firstIndex(of: shortcut), let to = pinned.firstIndex(of: target), from != to else { return false }
        move(shortcut, by: to - from)
        return true
    }

    func moreGroups(in model: PanelModel) -> [[PanelShortcut]] {
        PanelShortcut.groups.map { group in
            group.filter { !pinned.contains($0) && $0.isVisible(in: model) && !($0 == .macCall && model.callMediaManual) }
        }.filter { !$0.isEmpty }
    }
}

/// Build the same command for a pinned button, More, or a nested Files menu.
struct PanelCommands {
    let model: PanelModel
    let actions: PanelActions
    let trayCount: Int
    let glance: PhoneGlanceTab?
    let toggleGlance: (PhoneGlanceTab) -> Void

    func moreMenu(_ groups: [[PanelShortcut]]) -> [PopUpMenuItem] {
        var result: [PopUpMenuItem] = []
        for group in groups {
            guard let first = group.first else { continue }
            if groups.count > 1 {
                let title: String
                switch first {
                case .files, .messages, .calls, .link, .notifications:
                    title = L10n.text("shortcuts.sharing", fallback: "Sharing & Communication")
                case .screen, .camera, .lock, .find, .ping:
                    title = L10n.text("shortcuts.phone", fallback: "Device Controls")
                default:
                    title = L10n.text("shortcuts.sound", fallback: "Sound & Media")
                }
                result.append(PopUpMenuItem(title: title, isHeader: true, action: {}))
            }
            result += group.map(item)
        }
        return result
    }

    func item(_ shortcut: PanelShortcut) -> PopUpMenuItem {
        let id = model.resolvedTargetDeviceID
        let filesEnabled = model.isConnected && model.available.contains(.files)
        func command(_ title: String? = nil, enabled: Bool = true, active: Bool = false,
                     help: String? = nil, shortcutAction: ShortcutAction? = nil, submenu: [PopUpMenuItem]? = nil,
                     action: @escaping () -> Void = {}) -> PopUpMenuItem {
            let available = shortcut.isAvailable(in: model)
            let baseHelp = shortcutAction.flatMap { model.helpWithShortcut(help, for: $0, fallbackTitle: title ?? shortcut.title) } ?? help
            let hint = !available && !model.isConnected
                ? L10n.text("shortcuts.offline", fallback: "Connect your device to use this action")
                : baseHelp
            let menuKey = shortcutAction.flatMap { model.shortcutKey(for: $0)?.lowercased() } ?? ""
            let menuModifiers: NSEvent.ModifierFlags = menuKey.isEmpty ? [] : ShortcutSettings.menuModifiers(shift: model.shortcutShift)
            return PopUpMenuItem(title: title ?? shortcut.title, checked: available && active, enabled: available && enabled,
                                 symbol: shortcut.symbol, help: hint, key: menuKey, modifiers: menuModifiers,
                                 submenu: submenu, action: action)
        }
        switch shortcut {
        case .files:
            var items: [PopUpMenuItem] = []
            for task in PanelShortcut.fileActions where task.isAvailable(in: model) {
                if task == .tray && !items.isEmpty { items.append(.separator) }
                items.append(item(task))
            }
            return command(help: L10n.text("shortcuts.files.help", fallback: "Send and browse files, open the tray or check transfers"), submenu: items)
        case .send:
            return command(L10n.text("quick.file.choose", fallback: "Send Files or Folders…"),
                           enabled: filesEnabled || model.canQueueOfflineFiles, action: actions.chooseFile)
        case .browse:
            return command(L10n.text("shortcuts.browse", fallback: "Browse Device Files"), enabled: filesEnabled,
                           help: L10n.text("phonefiles.entry.help", fallback: "Browse photos, documents and folders on the device")) {
                actions.openPhoneFiles(id)
            }
        case .photos:
            return command(enabled: filesEnabled, active: glance == .photos) { toggleGlance(.photos) }
        case .tray:
            let title = L10n.text("shortcuts.tray.menu", fallback: "File Tray (send later)")
            return command(trayCount > 0 ? "\(title) · \(trayCount)" : title, action: actions.openTray)
        case .transfers:
            return command(L10n.text("shortcuts.transfers", fallback: "Transfers and History"), action: actions.openTransferHistory)
        case .messages:
            let count = model.messagesUnread ?? 0
            let title = count > 0 ? "\(shortcut.title) (\(count))" : shortcut.title
            return command(title,
                           help: L10n.text("sms.entry.help", fallback: "Read and answer your device’s texts"), action: actions.openMessages)
        case .calls:
            return command(enabled: model.callsAvailable || model.available.contains(.calls),
                           help: L10n.text("quick.call.help", fallback: "Call a contact or a number through your device"), action: actions.call)
        case .link:
            let tabTitle = model.browserName.map { String(format: L10n.text("quick.link.tab", fallback: "Send the Current %@ Tab"), $0) }
                ?? L10n.text("quick.link.tab.none", fallback: "Send the Current Browser Tab")
            let linkKey = model.shortcutKey(for: .link)?.lowercased() ?? ""
            let linkModifiers: NSEvent.ModifierFlags = linkKey.isEmpty ? [] : ShortcutSettings.menuModifiers(shift: model.shortcutShift)
            return command(enabled: model.available.contains(.links),
                           help: L10n.text("quick.link.help", fallback: "Open the copied link or the current browser tab on another device"),
                           submenu: [
                            PopUpMenuItem(title: L10n.text("quick.link.copied", fallback: "Send the Copied Link"),
                                          symbol: "doc.on.clipboard", key: linkKey, modifiers: linkModifiers, action: actions.sendLink),
                            PopUpMenuItem(title: tabTitle, enabled: model.browserName != nil, symbol: "macwindow", action: actions.sendBrowserTab),
                           ])
        case .notifications:
            return command(active: glance == .notifications) { toggleGlance(.notifications) }
        case .screen:
            let help = model.screenPhone.map { String(format: L10n.text("quick.file.screen", fallback: "Show Screen of %@"), $0) }
            return command(enabled: model.screenPhone != nil, help: help) { actions.showPhoneScreen(nil) }
        case .camera:
            let help = model.cameraPhone.map { String(format: L10n.text("quick.file.photo", fallback: "Take Photo with %@"), $0) }
            return command(enabled: filesEnabled && model.cameraPhone != nil, help: help, action: actions.takePhoto)
        case .lock:
            let help = model.connectedName.map { String(format: L10n.text("quick.lock.help.device", fallback: "Lock %@ screen"), $0) }
            return command(help: help, action: actions.lockAndroid)
        case .find:
            if model.ringing != nil {
                var stop = command(L10n.text("shortcuts.stop", fallback: "Stop Ringing"), active: true, action: actions.stopFinding)
                stop.symbol = "stop.circle.fill"
                return stop
            }
            return command(enabled: model.available.contains(.findDevice),
                           help: L10n.text("quick.find.help", fallback: "Ring the device until you stop it"), action: actions.find)
        case .ping:
            return command(enabled: model.available.contains(.ping),
                           help: L10n.text("quick.ping.help", fallback: "Play a short alert on another device"),
                           shortcutAction: .ping, action: actions.ping)
        case .dnd, .silence:
            if let name = model.connectedName, let instructions = model.targetQuietAvailability?.instructions(for: name) {
                return command(help: instructions) { actions.showPhoneQuietInstructions(instructions) }
            }
            let ready = model.targetQuietAvailability == .ready
            if shortcut == .dnd {
                let active = model.targetQuietState?.dndActive ?? false
                return command(enabled: ready, active: active, help: L10n.text("quick.dnd.help", fallback: "Turn Do Not Disturb on or off on your device"),
                               submenu: dndMenuItems(for: id, active: active, actions: actions))
            }
            let state = model.targetQuietState
            return command(enabled: ready, active: state?.isSilenced == true,
                           help: L10n.text("quick.silence.help", fallback: "Silence the device ringer or switch it to vibrate"),
                           submenu: silenceMenuItems(for: id, state: state, actions: actions))
        case .media:
            var items = model.mediaChoices.map { player in
                PopUpMenuItem(title: player.menuTitle, checked: player == model.mediaPlayer) { actions.setPlayer(player) }
            }
            items.append(.separator)
            items.append(PopUpMenuItem(title: L10n.text("quick.media.refresh", fallback: "Refresh Player"),
                                       enabled: model.mediaPlayer != .off, symbol: "arrow.clockwise", action: actions.refreshMedia))
            let help = model.mediaDetail.isEmpty ? L10n.text("quick.media.help", fallback: "Choose the Mac player the device controls") : model.mediaDetail
            return command(enabled: model.available.contains(.media), help: help, submenu: items)
        case .macCall:
            let title = model.callMediaManual ? L10n.text("callMedia.offCall", fallback: "I'm off the call") : shortcut.title
            return command(title, active: model.callMediaManual,
                           help: L10n.text("callMedia.manual.info", fallback: "Mutes or pauses media playing on your device while you’re on a call on this Mac.")) {
                actions.setManualCall(!model.callMediaManual)
            }
        }
    }
}
