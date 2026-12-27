import SwiftUI

/*
 * Control > Remote control: the switch for this Mac, Accessibility (why and where), how to stop, which
 * phones may control this Mac (the Devices row), and the private session log. Drawn from `SettingsModel`, so
 * the screenshots render it from sample state.
 */

struct RemoteControlCard: View {
    let model: SettingsModel
    let actions: SettingsActions
    @State private var confirmClear = false
    @Environment(\.brand) private var c

    var body: some View {
        FeatureCard(card: .remoteControl, toggle: featureToggle(.remoteInput, model, actions),
                    info: L10n.text("remote.footnote", fallback: "Allow each device that may control this Mac. Typing, keys and slides use a short list of keys; shortcuts such as Quit or Lock are never sent.")) {
            SyncStatusLine(key: .featureRemoteInput, model: model, actions: actions)
            if let session = model.remoteSession {
                SettingsRow(title: String(format: L10n.text("remote.pill.title", fallback: "%@ is controlling this Mac"), session.deviceName),
                            subtitle: String(format: L10n.text("remote.active.detail", fallback: "%@, since %@"),
                                             modeTitle(session.mode), session.startedAt.formatted(date: .omitted, time: .shortened))) {
                    Button(L10n.text("action.stop", fallback: "Stop"), action: actions.stopRemoteControl)
                        .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
                }
                .settingsSearchSkip()
            }
            AccessibilityRow(trusted: model.accessibilityTrusted, openURL: actions.openURL, open: actions.openAccessibilitySettings)
            SettingsRow(title: L10n.text("remote.stop.title", fallback: "Stop at any time"),
                        info: L10n.text("remote.stop.detail", fallback: "Press Control-Option-Escape, or Stop in the pill at the top of the screen. The pill shows for the whole session.")) {
                KeyCap(text: "\u{2303}\u{2325}\u{238B}")
            }
            if model.showsDeviceChoices {
                DeviceChoicesRow(feature: SettingsCardID.remoteControl.title, chips: DeviceChoices.remoteControl(model, actions),
                               anchor: L10n.text("remote.devices", fallback: "Devices allowed to control this Mac"),
                               subtitle: model.globalFeatures[.remoteInput] != true && model.trustedDevices.contains(where: { model.remoteGrant(for: $0.id) })
                                   ? L10n.text("remote.grant.globalOffShort", fallback: "Remote control is off on this Mac") : nil)
            }
        } more: {
            SettingsCard(title: L10n.text("remote.log", fallback: "Session log"),
                         info: L10n.text("remote.log.detail", fallback: "Kept only on this Mac, for 30 days. It records which device controlled this Mac, when, for how long and how many moves, clicks and keys, never what was typed.")) {
                if model.remoteAudit.isEmpty {
                    SettingsRow(title: L10n.text("remote.log.empty", fallback: "No remote control yet"), divider: false) { EmptyView() }
                } else {
                    ForEach(Array(model.remoteAudit.prefix(8).enumerated()), id: \.element.id) { index, entry in
                        AuditRow(entry: entry, divider: index > 0)
                    }
                    SettingsRow(title: model.remoteAudit.count > 8
                                    ? String(format: L10n.text("remote.log.more", fallback: "%d more in the last 30 days"), model.remoteAudit.count - 8)
                                    : "") {
                        Button(L10n.text("remote.log.clear", fallback: "Clear log")) { confirmClear = true }
                            .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
                    }
                }
            }
            .settingsSearchSkip()
            .settingsSearchAnchor(L10n.text("remote.log", fallback: "Session log"))
        }
        .confirmationDialog(L10n.text("remote.log.clear.title", fallback: "Clear the session log?"), isPresented: $confirmClear) {
            Button(L10n.text("action.clear", fallback: "Clear"), role: .destructive, action: actions.clearRemoteAudit)
        } message: {
            Text(L10n.text("remote.log.clear.body", fallback: "This removes the record of past remote control sessions from this Mac."))
        }
    }
}

private struct AccessibilityRow: View {
    let trusted: Bool
    let openURL: (URL) -> Void
    let open: () -> Void

    var body: some View {
        SettingsRow(title: L10n.text("remote.accessibility", fallback: "Accessibility access"),
                    subtitle: trusted ? nil : L10n.text("remote.accessibility.shortOff", fallback: "Needed to move the pointer and type"),
                    subtitleIsWarning: !trusted,
                    info: trusted
                        ? L10n.text("remote.accessibility.on", fallback: "macOS requires it for any app that moves the pointer or types; Continoid uses it only during a session you can see.")
                        : L10n.text("remote.accessibility.off", fallback: "Needed to move the pointer and type. macOS asks when you first allow a device. If you said no, turn on Continoid in Privacy & Security > Accessibility.")) {
            if trusted {
                PermissionChipView(chip: .allowed)
                RevokeAccessButton(permission: .accessibility, openURL: openURL)
            } else {
                Button(L10n.text("remote.accessibility.open", fallback: "Open System Settings"), action: open)
                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
            }
        }
    }
}

private struct AuditRow: View {
    let entry: RemoteControlAuditEntry
    let divider: Bool
    @Environment(\.brand) private var c

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.deviceName)
                    .font(BrandFont.body(13, .medium))
                    .foregroundStyle(c.on)
                Text(detail)
                    .font(BrandFont.body(12))
                    .foregroundStyle(entry.accepted ? c.on2 : c.tpi)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(entry.startedAt, format: .dateTime.day().month().hour().minute())
                .font(BrandFont.body(12))
                .foregroundStyle(c.on2)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .overlay(alignment: .top) { if divider { Rectangle().fill(c.olv).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let reason = auditReasonText(entry)
        guard entry.accepted else { return reason }
        var parts = [remoteDurationText(entry.duration)]
        let counts = auditCountsText(entry.counts)
        if !counts.isEmpty { parts.append(counts) }
        parts.append(reason)
        return parts.joined(separator: " \u{00B7} ")
    }
}

private struct KeyCap: View {
    let text: String
    @Environment(\.brand) private var c

    var body: some View {
        Text(text)
            .font(BrandFont.body(13, .medium))
            .foregroundStyle(c.on)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(c.s3))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(c.ol, lineWidth: 1))
            .accessibilityLabel(L10n.text("remote.stop.shortcut", fallback: "Control-Option-Escape"))
    }
}

func modeTitle(_ mode: RemoteInputMode) -> String {
    switch mode {
    case .touchpad: L10n.text("remote.mode.touchpad", fallback: "Touchpad")
    case .presentation: L10n.text("remote.mode.presentation", fallback: "Presentation")
    }
}

/// How a session ended, or why a start was refused, in plain words.
func auditReasonText(_ entry: RemoteControlAuditEntry) -> String {
    // A phone that watched this Mac's screen (MacScreenShare) has its own reasons.
    if entry.mode == MacScreenShare.auditMode { return displayAuditReasonText(entry.endReason) }
    return switch entry.reason {
    case .user: L10n.text("remote.reason.user", fallback: "Stopped on the device")
    case .leftScreen: L10n.text("remote.reason.leftScreen", fallback: "Closed on the device")
    case .screenOff: L10n.text("remote.reason.screenOff", fallback: "Device screen turned off")
    case .localStop: L10n.text("remote.reason.localStop", fallback: "Stopped on this Mac")
    case .timeout: L10n.text("remote.reason.timeout", fallback: "Ended after 6 seconds without input")
    case .disabled: entry.accepted
        ? L10n.text("remote.reason.disabled", fallback: "Ended: permission turned off")
        : L10n.text("remote.reason.refusedDisabled", fallback: "Refused: not allowed for this device")
    case .permissionRequired: entry.accepted
        ? L10n.text("remote.reason.permissionLost", fallback: "Ended: Accessibility access was removed")
        : L10n.text("remote.reason.refusedPermission", fallback: "Refused: Accessibility access needed")
    case .busy: L10n.text("remote.reason.busy", fallback: "Refused: another device was in control")
    case .invalid: L10n.text("remote.reason.invalid", fallback: "Refused: the request was not valid")
    case .unsupported: L10n.text("remote.reason.unsupported", fallback: "Refused: not supported")
    case .disconnected: L10n.text("remote.reason.disconnected", fallback: "Connection lost")
    case .replaced: L10n.text("remote.reason.replaced", fallback: "Restarted from the device")
    case nil: entry.endReason
    }
}

/// "Moves: 2140 · Clicks: 36": only types that happened, in a fixed order.
func auditCountsText(_ counts: [String: Int]) -> String {
    let labels: [(RemoteInputEventType, String)] = [
        (.pointer, L10n.text("remote.count.pointer", fallback: "Moves: %d")),
        (.button, L10n.text("remote.count.button", fallback: "Clicks: %d")),
        (.scroll, L10n.text("remote.count.scroll", fallback: "Scrolls: %d")),
        (.drag, L10n.text("remote.count.drag", fallback: "Drags: %d")),
        (.key, L10n.text("remote.count.key", fallback: "Keys: %d")),
        (.text, L10n.text("remote.count.text", fallback: "Texts: %d")),
        (.present, L10n.text("remote.count.present", fallback: "Slide actions: %d")),
    ]
    return labels.compactMap { type, format in
        counts[type.rawValue].flatMap { $0 > 0 ? String(format: format, $0) : nil }
    }.joined(separator: " \u{00B7} ")
}

func remoteDurationText(_ seconds: TimeInterval) -> String {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .abbreviated
    formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : seconds >= 60 ? [.minute, .second] : [.second]
    formatter.maximumUnitCount = 2
    return formatter.string(from: max(1, seconds.rounded())) ?? ""
}



/// Settings > Remote control > This Mac's screen (screen_control_draft1): Unattended access (on by default), each
/// device's choice (Default follows the switch), which display, and Screen Recording. Servers and agents are not listed:
/// they never get access.
enum MacScreenSettings {
    /// Search scope of the card, so its phone rows are told apart from the remote control ones.
    static let scope = "display-share"
    static var cardTitle: String { L10n.text("display.settings.card", fallback: "This Mac\u{2019}s screen") }
    static var footnote: String {
        L10n.text("display.settings.note", fallback: "Seeing and controlling are separate: a device controls this screen only if it may also use Remote control. While a device watches, the pill at the top of the screen names it, with Stop.")
    }
    static var displayTitle: String { L10n.text("display.settings.display", fallback: "Screen to share") }
    static var recordingTitle: String { L10n.text("display.settings.recording", fallback: "Screen Recording access") }
    static var grantTitle: String { L10n.text("display.grant.title", fallback: "See this Mac\u{2019}s screen") }
    static var unattendedTitle: String { L10n.text("display.unattended.title", fallback: "Unattended access") }
    static var unattendedDetail: String {
        L10n.text("display.unattended.detail", fallback: "Paired devices set to Default can see this Mac without asking. Servers and agents never can.")
    }
    static var defaultTitle: String { L10n.text("display.grant.default", fallback: "Default") }

    /// The menu's value: the device's own choice, or "Default (Allow without asking)" with what Default gives it now.
    static func choiceTitle(_ choice: MacScreenGrantMode?, now effective: MacScreenGrantMode) -> String {
        if let choice { return modeTitle(choice) }
        return String(format: L10n.text("display.grant.defaultValue", fallback: "Default (%@)"), modeTitle(effective))
    }

    /// The devices the card lists: every paired device but servers and agents.
    static func devices(_ model: SettingsModel) -> [TrustedDeviceInfo] {
        model.trustedDevices.filter { !model.restrictedDevices.contains($0.id) }
    }

    static func modeTitle(_ mode: MacScreenGrantMode) -> String {
        switch mode {
        case .off: L10n.text("display.grant.off", fallback: "Off")
        case .ask: L10n.text("display.grant.ask", fallback: "Ask each time")
        case .always: L10n.text("display.grant.always", fallback: "Allow without asking")
        }
    }

    /// Why a phone with a choice still cannot see this Mac.
    static func note(device: TrustedDeviceInfo, model: SettingsModel) -> String? {
        guard (model.screenGrants[device.id] ?? .off) != .off else { return nil }
        if model.phoneScreenControl[device.id] == false {
            return String(format: L10n.text("display.grant.phoneOff", fallback: "Screen viewing is unavailable on %@. Update Continoid there."), device.name)
        }
        if !model.screenRecordingAllowed {
            return L10n.text("display.grant.recordingOff", fallback: "Needs Screen Recording access")
        }
        return nil
    }
}

struct ScreenDisplayChoice: Identifiable, Equatable {
    let id: UInt32
    let name: String
}

/// Control > This Mac's screen: Unattended access, the display, Screen Recording, then each device's choice (Default,
/// Off, Ask each time, Allow without asking), kept as its menu.
struct MacScreenSettingsCard: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        let devices = MacScreenSettings.devices(model)
        // No header switch: Unattended access is not an off switch for the screen, so it stays a row of its own.
        FeatureCard(card: .macScreen, info: MacScreenSettings.footnote) {
            if let session = model.screenSession {
                SettingsRow(title: session.controlling
                                ? String(format: L10n.text("display.pill.controlling", fallback: "%@ is viewing and controlling this screen"), session.deviceName)
                                : String(format: L10n.text("display.pill.viewing", fallback: "%@ is viewing this screen"), session.deviceName),
                            subtitle: String(format: L10n.text("display.active.since", fallback: "Since %@"),
                                             session.startedAt.formatted(date: .omitted, time: .shortened))) {
                    Button(L10n.text("action.stop", fallback: "Stop"), action: actions.stopScreenShare)
                        .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
                }
                .settingsSearchSkip()
            }
            if devices.count == 1, let device = devices.first {
                // Keep Off / Ask / Allow available without a second, named override row.
                MacScreenGrantRow(device: device, model: model, actions: actions)
            }
            SettingsRow(title: MacScreenSettings.displayTitle) {
                ChoiceButton(value: model.screenDisplays.first { $0.id == model.screenDisplayID }?.name
                                 ?? L10n.text("display.name.fallback", fallback: "Display")) {
                    model.screenDisplays.map { display in
                        PopUpMenuItem(title: display.name, checked: display.id == model.screenDisplayID) { actions.setScreenDisplay(display.id) }
                    }
                }
            }
            ScreenRecordingRow(allowed: model.screenRecordingAllowed, openURL: actions.openURL, open: actions.openScreenRecordingSettings)
            SettingsToggle(title: MacScreenSettings.unattendedTitle, subtitle: MacScreenSettings.unattendedDetail,
                           isOn: model.screenUnattended, set: actions.setScreenUnattended)
            if devices.isEmpty {
                SettingsRow(title: L10n.text("devices.none", fallback: "No paired devices yet")) { EmptyView() }
                    .settingsSearchSkip()
            }
            if devices.count > 1 {
                ForEach(devices, id: \.id) { device in
                    MacScreenGrantRow(device: device, model: model, actions: actions, title: device.name)
                }
            }
        }
        .settingsSearchScope(MacScreenSettings.scope)
    }
}

/// One device's choice: Default (it follows Unattended access), Off, Ask each time or Allow without asking, in This
/// Mac's screen.
struct MacScreenGrantRow: View {
    let device: TrustedDeviceInfo
    let model: SettingsModel
    let actions: SettingsActions
    var title: String?
    var divider = true

    var body: some View {
        let choice = model.screenGrantChoices[device.id]
        let now: MacScreenGrantMode = model.screenGrants[device.id] ?? (model.screenUnattended ? .always : .off)
        let warning = MacScreenSettings.note(device: device, model: model)
        SettingsRow(title: title ?? MacScreenSettings.grantTitle, subtitle: warning, subtitleIsWarning: warning != nil, divider: divider) {
            ChoiceButton(value: MacScreenSettings.choiceTitle(choice, now: now)) {
                [PopUpMenuItem(title: MacScreenSettings.defaultTitle, checked: choice == nil) { actions.setScreenGrant(device.id, nil) }]
                    + MacScreenGrantMode.allCases.map { mode in
                        PopUpMenuItem(title: MacScreenSettings.modeTitle(mode), checked: choice == mode) { actions.setScreenGrant(device.id, mode) }
                    }
            }
        }
    }
}

private struct ScreenRecordingRow: View {
    let allowed: Bool
    let openURL: (URL) -> Void
    let open: () -> Void

    var body: some View {
        SettingsRow(title: MacScreenSettings.recordingTitle,
                    subtitle: allowed ? nil : L10n.text("display.grant.recordingOff", fallback: "Needs Screen Recording access"),
                    subtitleIsWarning: !allowed,
                    info: allowed
                        ? L10n.text("display.settings.recording.on", fallback: "Continoid captures the screen only while a device you allow is watching.")
                        : L10n.text("display.settings.recording.off", fallback: "Needed to share this screen. Turn on Continoid in Privacy & Security > Screen & System Audio Recording.")) {
            if allowed {
                PermissionChipView(chip: .allowed)
                RevokeAccessButton(permission: .screenRecording, openURL: openURL)
            } else {
                Button(L10n.text("remote.accessibility.open", fallback: "Open System Settings"), action: open)
                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
            }
        }
    }
}
