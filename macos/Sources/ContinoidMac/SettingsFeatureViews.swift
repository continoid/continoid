import SwiftUI

func eagerLimitTitle(_ limit: ClipboardEagerLimit) -> String {
    switch limit {
    case .fiveMB: L10n.text("settings.clipboardEager.5", fallback: "5 MB")
    case .twentyFiveMB: L10n.text("settings.clipboardEager.25", fallback: "25 MB")
    case .hundredMB: L10n.text("settings.clipboardEager.100", fallback: "100 MB")
    case .askWhenPasting: L10n.text("settings.clipboardEager.ask", fallback: "Always ask when pasting")
    }
}

func folderReceiveModeTitle(_ mode: MacFolderReceiveMode) -> String {
    switch mode {
    case .fixed: return L10n.text("settings.folders.receive.fixed", fallback: "Choose Folder…")
    case .ask: return L10n.text("settings.folders.receive.ask", fallback: "Ask each time")
    }
}

func folderConflictTitle(_ policy: MacFolderConflictPolicy) -> String {
    switch policy {
    case .ask: return L10n.text("settings.folders.conflict.ask", fallback: "Ask each time")
    case .merge: return L10n.text("settings.folders.conflict.merge", fallback: "Merge")
    case .replace: return L10n.text("settings.folders.conflict.replace", fallback: "Replace files")
    case .newFolder: return L10n.text("settings.folders.conflict.newFolder", fallback: "Save as new folder")
    }
}

/// Links > Browser extensions setup (docs/browser-extensions.md).
struct BrowserSupportCard: View {
    let problem: BrowserSupportProblem?
    let actions: SettingsActions

    var body: some View {
        SettingsCard {
            SettingsRow(title: BrowserSupportText.title,
                        subtitle: BrowserSupportText.guidance(for: problem),
                        subtitleIsWarning: problem != nil && problem != .unavailable,
                        divider: false) {
                if problem != .unavailable && problem != .translocated {
                    Button(L10n.text("browser.support.guide", fallback: "Get the extension"), action: actions.getBrowserExtension)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                }
            }
        }
    }
}

struct PhoneLinksRow: View {
    let status: String?
    let use: () -> Void

    var body: some View {
        SettingsRow(title: L10n.text("settings.phoneLinks", fallback: "Phone links"),
                    subtitle: status,
                    info: L10n.text("settings.phoneLinks.detail", fallback: "Open tel: links from browsers and other apps with Continoid, to call from the device. The browser still asks first.")) {
            Button(L10n.text("settings.phoneLinks.use", fallback: "Use Continoid"), action: use)
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
        }
    }
}

struct ShortcutsCard: View {
    let model: SettingsModel
    let actions: SettingsActions
    let only: [ShortcutAction]

    var body: some View {
        SettingsCard(title: L10n.text("settings.shortcut", fallback: "Keyboard shortcut"),
                     footnote: model.shortcutError) {
            ForEach(Array(only.enumerated()), id: \.element) { index, action in
                ShortcutSettingRow(action: action, model: model, actions: actions, divider: index > 0)
            }
        }
    }
}

struct ShortcutSettingRow: View {
    let action: ShortcutAction
    let model: SettingsModel
    let actions: SettingsActions
    var divider = true
    @StateObject private var recorder = ShortcutRecorder()

    var body: some View {
        let key = model.shortcutKeys[action] ?? "Off"
        let off = L10n.text("shortcut.off", fallback: "Off")
        let label = ShortcutSettings.label(for: key, shift: model.shortcutShift, recorded: model.shortcutModifiers[action]) ?? off
        SettingsRow(title: action.displayTitle, divider: divider) {
            Button(recorder.prompt ?? label) {
                if recorder.prompt != nil { recorder.stop(); return }
                let started = recorder.start { key, modifiers in
                    if let key { actions.setShortcut(action, key, modifiers) }
                    actions.setShortcutRecording(false)
                }
                if started { actions.setShortcutRecording(true) }
            }
            .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
            .accessibilityLabel(action.displayTitle)
            .accessibilityValue(recorder.prompt ?? label)
            .help(L10n.text("shortcut.record", fallback: "Click, then press the keys"))
            if key != "Off", recorder.prompt == nil {
                Button(off) { actions.setShortcut(action, "Off", nil) }
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                    .accessibilityLabel(L10n.text("shortcut.remove", fallback: "Turn this shortcut off"))
            }
        }
        .onDisappear { recorder.stop() }
    }
}

extension ShortcutAction {
    var displayTitle: String {
        switch self {
        case .clipboard: L10n.text("shortcut.clipboard", fallback: "Send clipboard")
        case .call: L10n.text("shortcut.call", fallback: "Call the copied number")
        case .link: L10n.text("shortcut.link", fallback: "Send the copied link")
        case .ping: L10n.text("settings.shortcut", fallback: "Keyboard shortcut")
        }
    }
}

extension ContinoidFeature {
    var subtitle: String {
        switch self {
        case .clipboard: L10n.text("feature.clipboard.detail", fallback: "Copy here, paste there")
        case .files: L10n.text("feature.files.detail", fallback: "Send and receive files")
        case .notifications: L10n.text("feature.notifications.detail", fallback: "Show the device’s notifications on this Mac")
        case .battery: L10n.text("feature.battery.detail", fallback: "Share battery level both ways")
        case .findDevice: L10n.text("feature.find.detail", fallback: "Allow paired devices to ring this Mac until stopped. You can still ring other devices when this is off.")
        case .ping: L10n.text("feature.ping.detail", fallback: "Allow paired devices to play a short sound on this Mac. You can still ping other devices when this is off.")
        case .links: L10n.text("feature.links.detail", fallback: "Open links in either direction")
        case .media: L10n.text("feature.media.detail", fallback: "Control Mac playback from Android")
        case .calls: L10n.text("feature.calls.detail", fallback: "Start calls on the device from this Mac")
        case .callQuiet: L10n.text("callMedia.detail", fallback: "Quiet supported media on allowed devices when a call starts. Later manual playback stays allowed.")
        case .remoteInput: L10n.text("feature.remoteInput.detail", fallback: "Let a device you allow move the pointer, type and change slides")
        case .macActions: L10n.text("feature.macActions.detail", fallback: "Lock, sleep, volume, apps and Shortcuts from a device you allow")
        case .dialer: L10n.text("calls.window.detail", fallback: "A keypad, your device’s contacts and recent calls. Calls go through the device.")
        }
    }
}

struct MediaPlayerRow: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        SettingsRow(title: L10n.text("settings.media.player", fallback: "Player on this Mac"),
                    info: L10n.text("settings.media.player.detail", fallback: "With Automatic, your Android device controls whichever app is playing on this Mac. Pick one app to control it exclusively. Refresh checks what’s playing now.\n\nmacOS may ask for permission to control Music or Spotify. Other apps work while they appear in Now Playing.")) {
            ChoiceButton(value: model.mediaPlayer.buttonTitle) {
                model.mediaChoices.map { player in
                    PopUpMenuItem(title: player.menuTitle, checked: player == model.mediaPlayer) { actions.setPlayer(player) }
                }
            }
            Button(L10n.text("settings.media.refresh", fallback: "Refresh"), action: actions.refreshPlayer)
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                .disabled(model.mediaPlayer == .off)
        }
    }
}

/// Settings > Calls > When another app asks to call: tel: links and the Call with Continoid Service.
struct OtherAppCallsRow: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        SettingsRow(title: L10n.text("settings.calls.otherApps", fallback: "When another app asks to call"),
                    info: L10n.text("settings.calls.otherApps.detail", fallback: "Covers tel: links and the Call with Continoid item in the Services menu. Calls you start in Continoid go through without asking.")) {
            ChoiceButton(value: otherAppCallPolicyTitle(model.otherAppCallPolicy)) {
                MacOtherAppCallPolicy.allCases.map { policy in
                    PopUpMenuItem(title: otherAppCallPolicyTitle(policy), checked: policy == model.otherAppCallPolicy) { actions.setOtherAppCallPolicy(policy) }
                }
            }
        }
    }
}

func otherAppCallPolicyTitle(_ policy: MacOtherAppCallPolicy) -> String {
    switch policy {
    case .ask: return L10n.text("settings.calls.otherApps.ask", fallback: "Ask every time")
    case .callNow: return L10n.text("settings.calls.otherApps.callNow", fallback: "Call right away")
    case .refuse: return L10n.text("settings.calls.otherApps.refuse", fallback: "Don\u{2019}t allow")
    }
}

struct RingForCallsToggle: View {
    let model: SettingsModel
    let actions: SettingsActions
    var divider = true

    var body: some View {
        SettingsToggle(title: L10n.text("settings.calls.ring", fallback: "Ring for incoming calls"),
                       divider: divider, isOn: model.ringForCalls, set: actions.setRingForCalls)
    }
}

struct PauseForCallsToggle: View {
    let model: SettingsModel
    let actions: SettingsActions
    var divider = true

    var body: some View {
        SettingsToggle(title: L10n.text("settings.media.pauseForCalls", fallback: "Pause media during phone calls"),
                       info: L10n.text("settings.media.pauseForCalls.detail", fallback: "When Quiet media doesn’t handle a phone call, pause the selected player on this Mac. Resume playback manually after the call."),
                       divider: divider, isOn: model.pauseForCalls, set: actions.setPauseForCalls)
    }
}

struct NotificationPermissionRow: View {
    let model: SettingsModel
    let actions: SettingsActions
    var divider = true

    var body: some View {
        SettingsRow(title: L10n.text("settings.macNotifications", fallback: "Mac notifications"),
                    subtitle: model.notificationsAuthorized ? nil : L10n.text("settings.macNotifications.off", fallback: "Not allowed yet; Android alerts can\u{2019}t appear"),
                    subtitleIsWarning: !model.notificationsAuthorized,
                    divider: divider) {
            if model.notificationsAuthorized {
                PermissionChipView(chip: .allowed)
                RevokeAccessButton(permission: .notifications, openURL: actions.openURL)
            } else {
                Button(model.notificationPermissionDetermined
                       ? L10n.text("panel.notifications.settings", fallback: "Open Settings")
                       : L10n.text("panel.notifications.enable", fallback: "Allow"),
                       action: actions.enableNotifications)
                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
            }
        }
    }
}

struct NotificationHistoryCard: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Environment(\.brand) private var c
    @ObservedObject private var quiet = NotificationQuiet.shared

    var body: some View {
        SettingsCard(title: L10n.text("settings.history", fallback: "Notification history")) {
            SettingsToggle(title: L10n.text("settings.history.toggle", fallback: "Keep a private local history"),
                           info: L10n.text("settings.history.detail", fallback: "Off by default. Keeps at most 200 notifications, with their text, for 7 days on this Mac. Turning it off deletes the history."),
                           divider: false, isOn: model.historyEnabled, set: actions.setHistoryEnabled)
            if model.historyEnabled {
                if model.history.isEmpty {
                    SettingsRow(title: L10n.text("settings.history.empty", fallback: "No forwarded notifications yet."), divider: true) { EmptyView() }
                        .settingsSearchSkip()
                } else {
                    ForEach(Array(model.history.prefix(20))) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(item.applicationName).font(BrandFont.body(13, .semibold)).foregroundStyle(c.on)
                                Spacer()
                                notificationMuteMenu(package: item.packageName, applicationName: item.applicationName, quiet: quiet)
                                if let age = item.codeAge(now: Date()) {
                                    Text(age).font(BrandFont.body(12)).foregroundStyle(c.on2)
                                } else {
                                    Text(item.receivedAt, format: .dateTime.day().month().hour().minute())
                                        .font(BrandFont.body(12)).foregroundStyle(c.on2)
                                }
                            }
                            if !item.title.isEmpty { Text(item.title).font(BrandFont.body(13, .medium)).foregroundStyle(c.on) }
                            if !item.text.isEmpty { Text(item.text).font(BrandFont.body(12)).foregroundStyle(c.on2).lineLimit(3) }
                            // Text messages: Reply opens the conversation in the Messages window.
                            if model.smsEnabled, item.opensConversation {
                                Button(L10n.text("sms.reply", fallback: "Reply")) { actions.openMessages(item.deviceID, item.smsThreadID) }
                                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 24))
                                    .padding(.top, 4)
                            }
                        }
                        .textSelection(.enabled)
                        .padding(.vertical, 8)
                        .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
                    }
                    SettingsRow(title: "", divider: true) {
                        Button(L10n.text("settings.history.clear", fallback: "Clear history"), action: actions.clearHistory)
                            .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
                    }
                }
            }
        }
    }
}

/// Text messages: the switch in the header, device status and local storage.
struct TextMessagesCard: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        FeatureCard(card: .messages,
                    toggle: CardToggle(title: L10n.text("sms.toggle", fallback: "Your device’s texts on this Mac"), isOn: model.smsEnabled,
                                       set: actions.setSmsEnabled)) {
            SyncStatusLine(key: .featureSms, model: model, actions: actions)
            if model.smsEnabled {
                let devices = model.smsDevices
                if devices.count > 1 {
                    TextMessageDeviceStatus(devices: devices, states: model.smsPhoneStates)
                } else if devices.isEmpty {
                    SettingsRow(title: L10n.text("sms.state.noPhone", fallback: "No Android device connected"),
                                subtitle: L10n.text("sms.state.noPhone.detail", fallback: "Conversations show while your device is connected.")) {
                        EmptyView()
                    }
                    .settingsSearchSkip()
                }
                TextMessagesStorageCard(model: model, actions: actions)
            }
        }
    }
}

/// The selection only filters these rows. Sync and storage still apply to the whole Mac.
private struct TextMessageDeviceStatus: View {
    let devices: [TrustedDeviceInfo]
    let states: [String: SmsPhoneDisplay]
    @State private var selectedID: String?

    var body: some View {
        let selected = devices.first { $0.id == selectedID }
        let all = L10n.text("history.filter.devices", fallback: "All devices")
        let title = L10n.text("sms.state.show", fallback: "Show status for")
        SettingsRow(title: title, stackWhenNarrow: true) {
            ChoiceButton(value: selected?.name ?? all) {
                [PopUpMenuItem(title: all, checked: selected == nil) { selectedID = nil }]
                + devices.map { device in
                    PopUpMenuItem(title: device.name, checked: device.id == selected?.id) { selectedID = device.id }
                }
            }
            .accessibilityLabel(title)
            .accessibilityValue(selected?.name ?? all)
        }
        ForEach(selected.map { [$0] } ?? devices) { device in
            let state = states[device.id] ?? .offline
            SettingsRow(title: device.name, subtitle: state.detail, subtitleIsWarning: state.warning) {
                EmptyView()
            }
            .settingsSearchSkip()
        }
    }
}

private extension SmsPhoneDisplay {
    var warning: Bool {
        switch self {
        case .phoneOff: true
        case let .ready(status): !status.read
        default: false
        }
    }

    var detail: String {
        switch self {
        case .offline: return L10n.text("health.offline", fallback: "Not connected")
        case .phoneOff: return L10n.text("sms.state.phoneOff", fallback: "Off on the device. Turn on Text messages in Continoid there.")
        case .waiting: return L10n.text("sms.state.waiting", fallback: "Waiting for the device…")
        case let .ready(status):
            guard status.read else { return L10n.text("sms.state.permission", fallback: "SMS is not allowed on the device yet. Allow it on Continoid’s Permissions page there.") }
            var lines = [status.send ? L10n.text("sms.state.ready", fallback: "Reading and sending allowed")
                                     : L10n.text("sms.state.readOnly", fallback: "Reading allowed; sending is not allowed on the device")]
            if !status.contacts { lines.append(L10n.text("sms.state.noContacts", fallback: "Names hidden until Contacts is allowed on the device")) }
            if status.sims.count > 1 {
                lines.append(String(format: L10n.text("sms.state.sims", fallback: "SIMs: %@"), status.sims.map(simTitle).joined(separator: ", ")))
            }
            return lines.joined(separator: ". ")
        }
    }
}

/// Text messages > On this Mac: the cache and deleting it.
struct TextMessagesStorageCard: View {
    let model: SettingsModel
    let actions: SettingsActions
    @State private var confirmDelete = false

    var body: some View {
        SettingsCard(title: L10n.text("sms.onThisMac", fallback: "On this Mac")) {
            SettingsToggle(title: L10n.text("sms.keep", fallback: "Keep conversations on this Mac"),
                           divider: false, isOn: model.smsKeepOnMac, set: actions.setSmsKeepOnMac)
            SettingsRow(title: L10n.text("sms.delete", fallback: "Delete messages on this Mac"), divider: true) {
                Button(L10n.text("sms.delete.button", fallback: "Delete")) { confirmDelete = true }
                    .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
            }
        }
        .confirmationDialog(L10n.text("sms.delete.confirm", fallback: "Delete messages on this Mac?"), isPresented: $confirmDelete) {
            Button(L10n.text("sms.delete.button", fallback: "Delete"), role: .destructive, action: actions.deleteMessages)
        } message: {
            Text(L10n.text("sms.delete.detail", fallback: "Your device keeps every message."))
        }
    }
}
