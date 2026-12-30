import SwiftUI

/// Privacy > Logging: Export diagnostics and Clear logs, then in More options a switch per category, content
/// switches under their category. Per Mac.
struct LoggingCard: View {
    let model: SettingsModel
    let actions: SettingsActions
    @State private var confirmClear = false

    private var policy: LoggingPolicy { model.logging }

    private func set(_ change: (inout LoggingPolicy) -> Void) {
        var next = policy
        change(&next)
        actions.setLogging(next)
    }

    var body: some View {
        FeatureCard(card: .logging,
                    info: L10n.text("settings.logging.note", fallback: "Logs stay on this device; you choose what goes into exported diagnostics. Names and text only reach the local log.")) {
            SettingsRow(title: L10n.text("settings.diagnostics.export", fallback: "Save Logs"),
                        info: L10n.text("settings.diagnostics.detail", fallback: "Saves logs from this Mac and connected devices in one JSON file. Excludes clipboard and notification content, file names, addresses and device identifiers.")) {
                Button(L10n.text("action.export", fallback: "Export\u{2026}"), action: actions.exportDiagnostics)
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
            }
            SettingsRow(title: L10n.text("settings.logging.clear", fallback: "Clear logs")) {
                Button(L10n.text("action.clear", fallback: "Clear")) { confirmClear = true }
                    .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
            }
        } more: {
            Group {
            SettingsToggle(title: L10n.text("settings.logging.connection", fallback: "Connection events"),
                           info: L10n.text("settings.logging.connection.detail", fallback: "Discovery, pairing, connects and reconnects"),
                           isOn: policy.connection) { on in set { $0.connection = on } }
            SettingsToggle(title: L10n.text("settings.logging.calls", fallback: "Call events"),
                           info: L10n.text("settings.logging.calls.detail", fallback: "Call states and the caller\u{2019}s name, so call problems can be traced"),
                           isOn: policy.calls) { on in set { $0.calls = on } }
            SettingsToggle(title: L10n.text("settings.logging.callNumbers", fallback: "Include phone numbers"),
                           info: L10n.text("settings.logging.callNumbers.detail", fallback: "Off masks numbers in call events"),
                           isOn: policy.callNumbers) { on in set { $0.callNumbers = on } }
                .disabled(!policy.calls)
                .padding(.leading, 16)
            SettingsToggle(title: L10n.text("settings.logging.notifications", fallback: "Notification events"),
                           info: L10n.text("settings.logging.notifications.detail", fallback: "Which app posted and what happened to it"),
                           isOn: policy.notifications) { on in set { $0.notifications = on } }
            SettingsToggle(title: L10n.text("settings.logging.notificationContent", fallback: "Notification titles and text"),
                           info: L10n.text("settings.logging.notificationContent.detail", fallback: "Adds what the notification says"),
                           isOn: policy.notificationContent) { on in set { $0.notificationContent = on } }
                .disabled(!policy.notifications)
                .padding(.leading, 16)
            }
            Group {
            SettingsToggle(title: L10n.text("settings.logging.clipboard", fallback: "Clipboard events"),
                           info: L10n.text("settings.logging.clipboard.detail", fallback: "Sends and receipts, without the content"),
                           isOn: policy.clipboard) { on in set { $0.clipboard = on } }
            SettingsToggle(title: L10n.text("settings.logging.clipboardPreviews", fallback: "Clipboard previews"),
                           info: L10n.text("settings.logging.clipboardPreviews.detail", fallback: "Adds the first 40 characters"),
                           isOn: policy.clipboardPreviews) { on in set { $0.clipboardPreviews = on } }
                .disabled(!policy.clipboard)
                .padding(.leading, 16)
            SettingsToggle(title: L10n.text("settings.logging.fileNames", fallback: "File names"),
                           info: L10n.text("settings.logging.fileNames.detail", fallback: "Adds file and folder names to transfer events"),
                           isOn: policy.fileNames) { on in set { $0.fileNames = on } }
            SettingsToggle(title: L10n.text("settings.logging.remote", fallback: "Remote control sessions"),
                           info: L10n.text("settings.logging.remote.detail", fallback: "When a session ends and why; the remote control audit keeps its own record"),
                           isOn: policy.remoteControl) { on in set { $0.remoteControl = on } }
            }
        }
        .confirmationDialog(L10n.text("settings.logging.clear.title", fallback: "Clear logs?"), isPresented: $confirmClear) {
            Button(L10n.text("action.clear", fallback: "Clear"), role: .destructive, action: actions.clearLogs)
        } message: {
            Text(L10n.text("settings.logging.clear.body", fallback: "This deletes the diagnostics log on this Mac. Your other devices keep their own."))
        }
    }
}

struct AboutPane: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Environment(\.brand) private var c
    /// "2 more clicks to open the developer settings", for a moment after each click near the end of the count.
    @State private var tapNote: String?

    var body: some View {
        FeatureCard(card: .about, showsHeader: false, disclosureTitle: L10n.text("licences.title", fallback: "Licences")) {
            HStack(spacing: 14) {
                AuroraMark(size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Edition.displayName).font(BrandFont.heading(17)).foregroundStyle(c.on)
                    // Five clicks enable developer settings. Subsequent clicks open them.
                    Button(action: versionTapped) {
                        Text(String(format: L10n.text("updates.version", fallback: "Version %@"), model.versionDescription))
                            .font(BrandFont.body(12)).foregroundStyle(c.on2)
                    }
                    .buttonStyle(MacActionStyle())
                    if let tapNote {
                        Text(tapNote).font(BrandFont.body(11)).foregroundStyle(c.pri)
                    }
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsSearchAnchor(SettingsSearchRegistry.version)
            SettingsRow(title: L10n.text("about.guides", fallback: "Help")) {
                HStack(spacing: 8) {
                    Button(L10n.text("about.guides.open", fallback: "User guide")) { actions.openURL(Edition.userGuideURL) }
                        .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                    Button(L10n.text("about.guides.trouble", fallback: "Troubleshooting")) { actions.openURL(Edition.troubleshootingURL) }
                        .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                }
            }
        } more: {
            LicencesCard()
        }
    }

    private func versionTapped() {
        switch actions.versionTapped() {
        case .counting:
            tapNote = nil
        case let .remaining(left):
            tapNote = L10n.plural("developer.tapsLeft", fallback: "%d more clicks to open the developer settings", left)
        case .unlocked:
            tapNote = L10n.text("developer.on", fallback: "Developer and experimental settings are on")
        case .open:
            tapNote = nil
        }
    }
}

/// Developer settings and diagnostics, hidden until enabled in About.
struct DeveloperPane: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Environment(\.brand) private var c

    var body: some View {
        FeatureCard(card: .developer) {
            SpeedTestCard(phones: model.speedPhones)
            PerfTestPanel()
            // Transfer diagnostics are informational.
            SettingsCard(title: L10n.text("developer.transfers", fallback: "How files travel now")) {
                if model.transferPaths.isEmpty {
                    SettingsRow(title: L10n.text("developer.noPhones", fallback: "No Android device connected"), subtitle: nil, divider: false) { EmptyView() }
                }
                ForEach(Array(model.transferPaths.enumerated()), id: \.element.id) { index, path in
                    SettingsRow(title: path.name, subtitle: Self.describe(path), divider: index > 0) { EmptyView() }
                }
            }
            .settingsSearchSkip()
            SettingsRow(title: L10n.text("developer.hide", fallback: "Hide developer settings"),
                        info: L10n.text("developer.hide.detail", fallback: "Click the version in About five times to bring it back")) {
                Button(L10n.text("developer.hide.action", fallback: "Hide"), action: actions.turnOffDeveloper)
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
            }
        }
    }

    static func describe(_ path: TransferPathRow) -> String {
        let how = path.fast
            ? L10n.text("developer.path.fast", fallback: "Fast transfers: 256 KiB binary frames")
            : L10n.text("developer.path.json", fallback: "24 KiB chunks inside messages, as before fast transfers")
        let route: String
        switch path.tunnelRoute {
        case nil: route = L10n.text("developer.route.local", fallback: "Local network")
        case "relay": route = L10n.text("developer.route.relay", fallback: "Away from home, through a relay")
        default: route = L10n.text("developer.route.direct", fallback: "Away from home, direct")
        }
        return "\(how). \(route)"
    }
}
