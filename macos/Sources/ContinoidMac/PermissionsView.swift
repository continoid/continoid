import AppKit
import SwiftUI

/*
 * The permission explainer (shown before macOS asks) and Settings > Privacy > Permissions.
 */

/// "Allow Local Network?": why, what breaks without it, Continue or Not now.
struct PermissionExplainerView: View {
    let permission: SetupPermission
    var onContinue: () -> Void = {}
    var onNotNow: () -> Void = {}
    @Environment(\.brand) private var c

    static let width: CGFloat = 440

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IconTile(symbol: permission.symbol, tint: permission.tint, size: 48, corner: 14)
            Text(permission.explainerTitle)
                .font(BrandFont.heading(20))
                .foregroundStyle(c.on)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                ExplainerLine(label: L10n.setup("permission.why", fallback: "Why:"), text: permission.why)
                ExplainerLine(label: L10n.setup("permission.without", fallback: "Without it:"), text: permission.without)
            }
            Text(L10n.setup("permission.explainer.next", fallback: "Continue opens the macOS prompt or System Settings. You can change it there at any time."))
                .font(BrandFont.body(12))
                .foregroundStyle(c.on2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button(L10n.setup("action.notNow", fallback: "Not now"), action: onNotNow)
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 32))
                    .keyboardShortcut(.cancelAction)
                Button(L10n.setup("action.continue", fallback: "Continue"), action: onContinue)
                    .buttonStyle(PillButtonStyle(kind: .gradient, height: 32))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(width: Self.width, alignment: .leading)
        .macWindowBackdrop()
    }
}

private struct ExplainerLine: View {
    let label: String
    let text: String
    @Environment(\.brand) private var c

    var body: some View {
        (Text(label + " ").font(BrandFont.body(13, .semibold)).foregroundColor(c.on)
            + Text(text).font(BrandFont.body(13)).foregroundColor(c.on))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The state chip: Allowed, Not allowed, Not needed yet, Not on this device.
struct PermissionChipView: View {
    let chip: PermissionChip
    @Environment(\.brand) private var c

    var body: some View {
        Text(chip.title)
            .font(BrandFont.body(11, .semibold))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(background))
    }

    private var foreground: Color {
        switch chip {
        case .allowed: c.tgi
        case .notAllowed: c.warn
        case .notNeededYet, .notOnThisDevice: c.on2
        }
    }

    private var background: Color {
        switch chip {
        case .allowed: c.tg
        case .notAllowed: c.warn.opacity(c.isDark ? 0.16 : 0.1)
        case .notNeededYet, .notOnThisDevice: c.s3
        }
    }
}

/// macOS owns these grants. Go straight to the corresponding pane without requesting access again.
struct RevokeAccessButton: View {
    let permission: SetupPermission
    let openURL: (URL) -> Void

    var body: some View {
        Button(L10n.setup("permissions.revoke", fallback: "Revoke access…")) {
            openURL(permission.settingsURL)
        }
        .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
        .fixedSize()
        .help(L10n.setup("permissions.revoke.help", fallback: "Open System Settings to turn off access for Continoid."))
        .accessibilityLabel(String(format: L10n.setup("permissions.revoke.named", fallback: "Revoke access to %@ in System Settings"), permission.name))
    }
}

/// Privacy > Permissions: what Continoid can use on this Mac and why.
struct PermissionsPane: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Environment(\.brand) private var c

    var body: some View {
        FeatureCard(card: .permissions, headerAnchor: SettingsCardID.permissions.title,
                    info: L10n.setup("permissions.note", fallback: "Continoid asks for access when a feature needs it. Choose Revoke access to open System Settings, then turn off access for Continoid.")) {
            ForEach(model.setup.permissions, id: \.id) { status in
                PermissionRow(status: status, divider: true, openURL: actions.openURL,
                              manage: { actions.setup.managePermission(status.permission) },
                              explain: { actions.setup.explainPermission(status.permission) })
            }
        }
        .onAppear(perform: actions.setup.refreshPermissions)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            actions.setup.refreshPermissions()
        }
    }
}

struct PermissionRow: View {
    let status: PermissionStatus
    var divider = true
    let openURL: (URL) -> Void
    let manage: () -> Void
    let explain: () -> Void
    @Environment(\.brand) private var c

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: status.permission.symbol, tint: status.permission.tint, size: 30, corner: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.permission.name)
                    .font(BrandFont.body(13, .medium))
                    .foregroundStyle(c.on)
                Text(status.permission.why)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: explain) {
                Image(systemName: "info.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(c.on2)
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MacActionStyle())
            .help(L10n.setup("permissions.why.help", fallback: "Why Continoid asks"))
            .accessibilityLabel(String(format: L10n.setup("permissions.why.label", fallback: "Why Continoid asks for %@"), status.permission.name))
            PermissionChipView(chip: status.chip)
            if status.chip == .allowed {
                RevokeAccessButton(permission: status.permission, openURL: openURL)
            } else {
                Button(L10n.setup("permissions.manage", fallback: "Manage"), action: manage)
                    .accessibilityLabel(String(format: L10n.setup("permissions.manage.named", fallback: "Manage %@"), status.permission.name))
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                    .disabled(status.manage == .none)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .settingsSearchAnchor(status.permission.name)
        .overlay(alignment: .top) { if divider { Rectangle().fill(c.olv).frame(height: 1) } }
    }
}

// MARK: - Rows hidden inside setup

/// Hides rows that make no sense inside setup (Reset, Run setup again).
private struct SetupModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var setupMode: Bool {
        get { self[SetupModeKey.self] }
        set { self[SetupModeKey.self] = newValue }
    }
}

/// General: Run setup again (not inside setup).
struct RunSetupAgainCard: View {
    let actions: SettingsActions
    @Environment(\.setupMode) private var setupMode

    var body: some View {
        if !setupMode {
            SettingsCard {
                SettingsRow(title: L10n.setup("setup.again", fallback: "Run setup again"),
                            info: L10n.setup("setup.again.detail", fallback: "Go through setup from the start. Pairings and settings are kept."), divider: false) {
                    Button(L10n.setup("setup.again.action", fallback: "Run setup"), action: actions.setup.runSetupAgain)
                        .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                }
            }
        }
    }
}

// MARK: - Model and actions the Settings panes use

struct SetupSettingsModel {
    var permissions: [PermissionStatus] = SetupPermission.allCases.map {
        PermissionStatus(permission: $0, system: .notDetermined, needed: PermissionNeeds().needed($0))
    }
    /// "Activity and logs deleted", after a reset.
    var resetMessage: String?
}

struct SetupSettingsActions {
    var showPane: (SettingsPane) -> Void = { _ in }
    var managePermission: (SetupPermission) -> Void = { _ in }
    var explainPermission: (SetupPermission) -> Void = { _ in }
    var refreshPermissions: () -> Void = {}
    /// Opens the confirm dialog for a choice.
    var confirmReset: (ResetChoice) -> Void = { _ in }
    var runSetupAgain: () -> Void = {}
}
