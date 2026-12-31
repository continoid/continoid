import AppKit
import SwiftUI
import UniformTypeIdentifiers

/*
 * Control > Mac actions: the switch for this Mac, which actions phones may use, which phones are allowed
 * (the Devices row), then in More options the apps and Shortcuts they may open, and the
 * private action log. Drawn from `SettingsModel`, so the screenshots render it from sample state.
 */

struct MacActionsCards: View {
    let model: SettingsModel
    let actions: SettingsActions
    @State private var confirmClear = false
    @State private var choosingShortcut = false

    var body: some View {
        let toggle = featureToggle(.macActions, model, actions)
        let on = toggle.isOn
        FeatureCard(card: .macActions, toggle: toggle,
                    info: L10n.text("actions.footnote", fallback: "Allowed devices can run only the actions you enable below.")) {
            SyncStatusLine(key: .featureMacActions, model: model, actions: actions)
            ForEach([MacActionSwitch.lock, .volume, .sleep, .screensaver]) { item in switchRow(item, on: on) }
            if on && model.macActions.isOn(.lock) && !model.accessibilityTrusted {
                SettingsRow(title: L10n.text("remote.accessibility", fallback: "Accessibility access"),
                            subtitle: L10n.text("actions.lock.accessibilityShort", fallback: "Needed for Lock screen"),
                            subtitleIsWarning: true) {
                    Button(L10n.text("remote.accessibility.open", fallback: "Open System Settings"), action: actions.openAccessibilitySettings)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                }
                // Remote control's card has a row of the same name in this group: search tells them apart by card.
                .settingsSearchScope(SettingsCardID.macActions.rawValue)
            }
            if model.showsDeviceChoices {
                DeviceChoicesRow(feature: SettingsCardID.macActions.title, chips: DeviceChoices.macActions(model, actions),
                               anchor: L10n.text("actions.devices", fallback: "Devices allowed to use Mac actions"),
                               subtitle: !on && model.trustedDevices.contains(where: { model.deviceFeatures[$0.id]?[.macActions] == true })
                                   ? L10n.text("actions.grant.globalOffShort", fallback: "Mac actions is off on this Mac") : nil)
            }
        } more: {
            SettingsCard(title: L10n.text("actions.apps", fallback: "Apps a device can open")) {
                ForEach(Array(model.macActions.apps.enumerated()), id: \.element.id) { index, app in
                    SettingsRow(title: app.name, subtitle: app.bundleID, divider: index > 0) {
                        Button(L10n.text("action.remove", fallback: "Remove")) { actions.removeMacActionApp(app.bundleID) }
                            .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                    }
                }
                SettingsRow(title: model.macActions.apps.isEmpty ? L10n.text("actions.apps.empty", fallback: "No apps yet") : "",
                            divider: !model.macActions.apps.isEmpty) {
                    Button(L10n.text("actions.apps.add", fallback: "Add app\u{2026}"), action: actions.addMacActionApps)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                        .disabled(!on || model.macActions.apps.count >= MacActionsConfig.maximumApps)
                }
                .settingsSearchSkip()
            }
            .settingsSearchAnchor(L10n.text("actions.apps", fallback: "Apps a device can open"))
            SettingsCard(title: L10n.text("actions.shortcuts", fallback: "Shortcuts a device can run")) {
                ForEach(Array(model.macActions.shortcuts.enumerated()), id: \.element.id) { index, shortcut in
                    SettingsRow(title: shortcut.name, divider: index > 0) {
                        Button(L10n.text("action.remove", fallback: "Remove")) { actions.removeMacActionShortcut(shortcut.id) }
                            .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                    }
                }
                SettingsRow(title: shortcutsRowTitle, subtitle: shortcutsRowSubtitle,
                            divider: !model.macActions.shortcuts.isEmpty) {
                    Button(L10n.text("actions.shortcuts.add", fallback: "Add Shortcut…")) { choosingShortcut = true }
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                        .disabled(!on || shortcutChoices.isEmpty || model.macActions.shortcuts.count >= MacActionsConfig.maximumShortcuts)
                }
                .settingsSearchSkip()
            }
            .settingsSearchAnchor(L10n.text("actions.shortcuts", fallback: "Shortcuts a device can run"))
            SettingsCard(title: L10n.text("actions.log", fallback: "Action log")) {
                if model.macActionsAudit.isEmpty {
                    SettingsRow(title: L10n.text("actions.log.empty", fallback: "No actions yet"), divider: false) { EmptyView() }
                } else {
                    ForEach(Array(model.macActionsAudit.prefix(8).enumerated()), id: \.element.id) { index, entry in
                        MacActionAuditRow(entry: entry, divider: index > 0)
                    }
                    SettingsRow(title: model.macActionsAudit.count > 8
                                    ? String(format: L10n.text("remote.log.more", fallback: "%d more in the last 30 days"), model.macActionsAudit.count - 8)
                                    : "") {
                        Button(L10n.text("remote.log.clear", fallback: "Clear log")) { confirmClear = true }
                            .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
                    }
                }
            }
            .settingsSearchSkip()
            .settingsSearchAnchor(L10n.text("actions.log", fallback: "Action log"))
        }
        .sheet(isPresented: $choosingShortcut) {
            ShortcutSelectionSheet(names: shortcutChoices, add: actions.addMacActionShortcut)
        }
        .confirmationDialog(L10n.text("actions.log.clear.title", fallback: "Clear the action log?"), isPresented: $confirmClear) {
            Button(L10n.text("action.clear", fallback: "Clear"), role: .destructive, action: actions.clearMacActionsAudit)
        } message: {
            Text(L10n.text("actions.log.clear.body", fallback: "This removes the record of past Mac actions from this Mac."))
        }
    }

    private func switchRow(_ item: MacActionSwitch, on: Bool) -> some View {
        SettingsToggle(title: macActionSwitchTitle(item),
                       isOn: model.macActions.isOn(item), set: { actions.setMacActionSwitch(item, $0) })
            .disabled(!on)
    }

    private var shortcutsRowTitle: String {
        model.macActions.shortcuts.isEmpty ? L10n.text("actions.shortcuts.empty", fallback: "No Shortcuts yet") : ""
    }

    private var shortcutChoices: [String] {
        var seen = Set(model.macActions.shortcuts.map(\.name))
        return (model.availableShortcuts ?? []).filter { seen.insert($0).inserted }
    }

    private var shortcutsRowSubtitle: String? {
        guard let names = model.availableShortcuts else {
            return L10n.text("actions.shortcuts.loading", fallback: "Loading Shortcuts…")
        }
        if names.isEmpty { return L10n.text("actions.shortcuts.none", fallback: "No Shortcuts found on this Mac") }
        return shortcutChoices.isEmpty ? L10n.text("actions.shortcuts.allAdded", fallback: "No other Shortcuts") : nil
    }
}

struct ShortcutSelectionSheet: View {
    let names: [String]
    let add: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var query = ""
    @State private var focused = true

    var body: some View {
        let matches = query.isEmpty ? names : names.filter { $0.localizedStandardContains(query) }
        let choice = matches.count == 1 ? matches.first : selection.flatMap { matches.contains($0) ? $0 : nil }
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("focus.follow.none", fallback: "Choose a Shortcut")).font(.headline)
            MacSearchField(prompt: L10n.text("actions.shortcuts.search", fallback: "Search Shortcuts"),
                           text: $query, focused: $focused)
            List(selection: Binding(get: { choice }, set: { selection = $0 })) {
                ForEach(matches, id: \.self) { name in
                    Text(name).lineLimit(1).macSelectableRow().tag(name)
                }
            }
            .listStyle(.inset)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                if matches.isEmpty {
                    Text(L10n.text("actions.shortcuts.noMatches", fallback: "No matching Shortcuts"))
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button(L10n.text("action.cancel", fallback: "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .macClickPointer()
                Button(L10n.text("actions.shortcuts.confirm", fallback: "Add")) {
                    guard let choice else { return }
                    add(choice)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .macClickPointer()
                .disabled(choice == nil)
            }
        }
        .padding(20)
        .frame(width: 400, height: 380)
    }
}

func macActionSwitchTitle(_ item: MacActionSwitch) -> String {
    switch item {
    case .lock: macSystemActionTitle(.lock)
    case .sleep: macSystemActionTitle(.sleep)
    case .screensaver: macSystemActionTitle(.screensaver)
    case .volume: L10n.text("actions.volume", fallback: "Volume")
    }
}

private struct MacActionAuditRow: View {
    let entry: MacActionAuditEntry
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
            Text(entry.at, format: .dateTime.day().month().hour().minute())
                .font(BrandFont.body(12))
                .foregroundStyle(c.on2)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .overlay(alignment: .top) { if divider { Rectangle().fill(c.olv).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let title = entry.title.isEmpty ? L10n.text("actions.unknown", fallback: "Unknown action") : entry.title
        let line = "\(title) \u{00B7} \(macActionOutcomeText(entry.outcome))"
        guard entry.times > 1 else { return line }
        return line + " \u{00B7} " + String(format: L10n.text("actions.log.times", fallback: "%d times"), entry.times)
    }
}

func macActionOutcomeText(_ outcome: String) -> String {
    switch outcome {
    case "done": L10n.text("actions.outcome.done", fallback: "Done")
    case MacActionRefusal.notAllowed.rawValue: L10n.text("actions.outcome.notAllowed", fallback: "Refused: not allowed")
    case MacActionRefusal.invalid.rawValue: L10n.text("actions.outcome.invalid", fallback: "Refused: not a valid request")
    case MacActionRefusal.rateLimited.rawValue: L10n.text("actions.outcome.rateLimited", fallback: "Refused: too many at once")
    case MacActionRefusal.busy.rawValue: L10n.text("actions.outcome.busy", fallback: "Refused: a Shortcut was still running")
    case MacActionRefusal.permissionRequired.rawValue: L10n.text("actions.outcome.permission", fallback: "Refused: Accessibility access needed")
    case MacActionRefusal.unavailable.rawValue: L10n.text("actions.outcome.unavailable", fallback: "Not available on this Mac")
    default: L10n.text("actions.outcome.failed", fallback: "Failed")
    }
}

/// Settings > Devices > [phone]: how the connection is doing. No addresses.
struct ConnectionHealthRow: View {
    let health: ConnectionHealthSnapshot
    let now: Date

    var body: some View {
        SettingsRow(title: L10n.text("health.title", fallback: "Connection health"), subtitle: lines.joined(separator: "\n")) { EmptyView() }
    }

    private var lines: [String] {
        var lines: [String] = []
        if health.connected {
            var first = [routeText(health.route)]
            if let outbound = health.outbound {
                first.append(outbound ? L10n.text("health.dialled.mac", fallback: "this Mac connected") : L10n.text("health.dialled.phone", fallback: "the device connected"))
            }
            if let since = health.connectedSince {
                first.append(String(format: L10n.text("health.since", fallback: "since %@"), since.formatted(date: .omitted, time: .shortened)))
            }
            lines.append(first.joined(separator: " \u{00B7} "))
            if let last = health.roundTripLast {
                var rtt = String(format: L10n.text("health.rtt", fallback: "Round trip %@"), roundTripText(last))
                if let median = health.roundTripMedian, health.roundTripMedian != health.roundTripLast {
                    rtt += " " + String(format: L10n.text("health.rtt.median", fallback: "(typical %@)"), roundTripText(median))
                }
                lines.append(rtt)
            } else {
                lines.append(L10n.text("health.rtt.waiting", fallback: "Measuring the round trip\u{2026}"))
            }
        } else {
            lines.append(L10n.text("health.offline", fallback: "Not connected"))
        }
        var second: [String] = []
        if let reason = health.lastDropReason {
            var text = String(format: L10n.text("health.lastDrop", fallback: "Last disconnect: %@"), dropReasonText(reason))
            if let at = health.lastDropAt { text += ", " + at.formatted(date: Calendar.current.isDate(at, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened) }
            second.append(text)
        }
        second.append(String(format: L10n.text("health.reconnects", fallback: "Reconnects today: %d"), health.reconnectsToday))
        lines.append(second.joined(separator: " \u{00B7} "))
        switch health.discovery {
        case .denied: lines.append(L10n.text("health.discovery.denied", fallback: "Discovery is not working: check Local Network access"))
        case .stopped: lines.append(L10n.text("health.discovery.stopped", fallback: "Discovery is stopped"))
        case .browsing:
            lines.append(health.discoveryVisible
                ? L10n.text("health.discovery.visible", fallback: "Seen on this network now")
                : L10n.text("health.discovery.notVisible", fallback: "Not seen on this network now"))
        }
        return lines
    }
}

/// Add app...: an open panel limited to applications. Only the bundle identifier and the name are kept.
@MainActor
func chooseAllowedApps() -> [AllowedApp] {
    let panel = NSOpenPanel()
    panel.title = L10n.text("actions.apps.choose", fallback: "Choose apps a device can open")
    panel.prompt = L10n.text("actions.apps.choose.prompt", fallback: "Allow")
    panel.allowedContentTypes = [.application]
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK else { return [] }
    return panel.urls.compactMap { url in
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return AllowedApp(bundleID: id, name: name)
    }
}

/// Settings > Devices > Battery > More options: when to say a phone's battery is low, charged, plugged or slow.
struct BatteryAlertsRow: View {
    let thresholds: BatteryAlertThresholds
    let enabled: Bool
    /// The device it is for, under the title (the Battery card lists one row per device; the card says what it does).
    var device: String?
    let set: (BatteryAlertThresholds) -> Void

    var body: some View {
        SettingsRow(title: L10n.text("battery.alerts", fallback: "Battery alerts"),
                    subtitle: device ?? L10n.text("battery.alerts.detail", fallback: "A notification when the device runs low, and when it has charged. Once per charge.")) {
            ChoiceButton(value: label(L10n.text("battery.alerts.low", fallback: "Low"), thresholds.low)) {
                BatteryAlertThresholds.lowChoices.map { value in
                    PopUpMenuItem(title: choiceTitle(value), checked: value == thresholds.low) {
                        var next = thresholds
                        next.low = value
                        set(next)
                    }
                }
            }
            ChoiceButton(value: label(L10n.text("battery.alerts.full", fallback: "Charged"), thresholds.full)) {
                BatteryAlertThresholds.fullChoices.map { value in
                    PopUpMenuItem(title: choiceTitle(value), checked: value == thresholds.full) {
                        var next = thresholds
                        next.full = value
                        set(next)
                    }
                }
            }
            ChoiceButton(value: slowLabel(thresholds.slowChargerWatts)) {
                BatteryAlertThresholds.slowChargerChoices.map { value in
                    PopUpMenuItem(title: slowChoiceTitle(value), checked: value == thresholds.slowChargerWatts) {
                        var next = thresholds
                        next.slowChargerWatts = value
                        set(next)
                    }
                }
            }
            Toggle(L10n.text("battery.alerts.plug", fallback: "Charger alerts"), isOn: Binding(
                get: { thresholds.plugAlerts },
                set: { value in
                    var next = thresholds
                    next.plugAlerts = value
                    set(next)
                }
            ))
            .toggleStyle(.checkbox)
            .font(BrandFont.body(12))
        }
        .disabled(!enabled)
    }

    private func label(_ name: String, _ value: Int) -> String { "\(name): \(choiceTitle(value))" }

    private func choiceTitle(_ value: Int) -> String {
        value == 0 ? L10n.text("battery.alerts.off", fallback: "Off") : "\(value)%"
    }

    private func slowLabel(_ watts: Int) -> String {
        "\(L10n.text("battery.alerts.slow", fallback: "Slow")): \(slowChoiceTitle(watts))"
    }

    private func slowChoiceTitle(_ watts: Int) -> String {
        watts == 0 ? L10n.text("battery.alerts.off", fallback: "Off") : "< \(watts) W"
    }
}
