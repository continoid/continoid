import SwiftUI

/// Connect away from home: the state line under the switch.
func connectStatusText(_ display: ConnectDisplay, enabled: Bool) -> String {
    if !display.available { return L10n.text("connect.status.unavailable", fallback: "Not available in this build") }
    if !enabled { return L10n.text("connect.status.off", fallback: "Off. Tailscale still works.") }
    if !display.controlConfigured && display.presence != "online" {
        return L10n.text("connect.status.noService", fallback: "On, for the same Wi-Fi and private networks only. This build has no Continoid service.")
    }
    if !display.running { return L10n.text("connect.status.starting", fallback: "Starting\u{2026}") }
    switch display.presence {
    case "online": return L10n.text("connect.status.online", fallback: "On. Your devices can reach this Mac from other networks.")
    case "disabled": return L10n.text("connect.status.noService", fallback: "On, for the same Wi-Fi and private networks only. This build has no Continoid service.")
    case "unreachable": return L10n.text("connect.status.unreachable", fallback: "On, but the Continoid service can't be reached. Same Wi-Fi and private networks still work; Continoid keeps trying.")
    default: return L10n.text("connect.status.connecting", fallback: "On. Reaching the Continoid service\u{2026}")
    }
}

/// Status is read from the official client, never inferred from installation or a generic VPN.
func tailscaleStatusText(_ display: TailscaleSetupDisplay) -> String {
    switch display.state {
    case .checking: return L10n.text("tailscale.status.checking", fallback: "Checking Tailscale…")
    case .notInstalled: return L10n.text("tailscale.status.notInstalled", fallback: "Set up Tailscale")
    case .needsLogin: return L10n.text("tailscale.status.needsLogin", fallback: "Sign in to Tailscale")
    case .stopped: return L10n.text("tailscale.status.stopped", fallback: "Tailscale is disconnected")
    case .needsApproval: return L10n.text("tailscale.status.needsApproval", fallback: "Waiting for device approval")
    case .starting: return L10n.text("tailscale.status.starting", fallback: "Tailscale is connecting…")
    case .running: return L10n.text("tailscale.status.running", fallback: "Tailscale is connected")
    case .unavailable: return L10n.text("tailscale.status.unavailable", fallback: "Couldn’t check Tailscale")
    }
}

func tailscaleSetupDetail(_ display: TailscaleSetupDisplay) -> String {
    if display.hasCommandLine && !display.hasApplication {
        return L10n.text("tailscale.detail.cli", fallback: "A command-line installation is detected. Connect it to your Tailscale network, then check again. Continoid does not change its settings.")
    }
    switch display.state {
    case .checking: return L10n.text("tailscale.detail.checking", fallback: "Checking the official Tailscale app on this Mac.")
    case .notInstalled: return L10n.text("tailscale.detail.notInstalled", fallback: "Install the official Tailscale app on both devices and sign in to the same Tailscale network.")
    case .needsLogin: return L10n.text("tailscale.detail.needsLogin", fallback: "Open Tailscale and sign in. Use the same Tailscale network on your other device, then return here.")
    case .stopped: return L10n.text("tailscale.detail.stopped", fallback: "Open Tailscale and connect. Keep it connected on both devices, then return here.")
    case .needsApproval: return L10n.text("tailscale.detail.needsApproval", fallback: "Your Tailscale administrator needs to approve this Mac before it can connect.")
    case .starting: return L10n.text("tailscale.detail.starting", fallback: "Tailscale is starting. Check again in a moment; Wi-Fi connections keep working.")
    case .running: return L10n.text("tailscale.detail.running", fallback: "Continoid looks for devices on this Tailscale network automatically. Open Continoid on the other device and allow pairing, then compare the codes.")
    case .unavailable: return L10n.text("tailscale.detail.unavailable", fallback: "Open Tailscale to check its connection, then try again. Continoid has not changed your Tailscale settings.")
    }
}

struct TailscaleSetupCard: View {
    let display: TailscaleSetupDisplay
    let actions: SettingsActions
    var pairingFlow: PairingState = .idle
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduceMotion

    var body: some View {
        FeatureCard(card: .tailscale,
                    detail: L10n.text("tailscale.away.detail", fallback: "Use Tailscale to connect paired devices on different networks."),
                    headerAnchor: "Tailscale") {
            VStack(alignment: .leading, spacing: 10) {
                Text(tailscaleStatusText(display))
                    .font(BrandFont.body(13, .semibold))
                    .foregroundStyle(c.on)
                    .accessibilityIdentifier("tailscale-status")
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: display.state)
                Text(tailscaleSetupDetail(display))
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: display.state)
                HStack(spacing: 8) {
                    Button(primaryTitle, action: actions.openTailscaleSetup)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                        .disabled(display.state == .checking)
                        .accessibilityIdentifier("tailscale-open")
                    Button(L10n.text("tailscale.action.check", fallback: "Check again"), action: actions.checkTailscale)
                        .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                        .disabled(display.refreshing)
                        .accessibilityIdentifier("tailscale-check")
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
            switch pairingFlow {
            case .idle, .connected:
                PairAddressRow(actions: actions)
            default:
                EmptyView()
            }
        }
    }

    private var primaryTitle: String {
        if display.hasApplication { return L10n.text("tailscale.action.open", fallback: "Open Tailscale") }
        if display.hasCommandLine { return L10n.text("tailscale.action.help", fallback: "Setup guide") }
        return L10n.text("tailscale.action.install", fallback: "Get Tailscale")
    }
}

/// Tailscale pairing by name or address for a device on your tailnet that is not listed (the other device
/// taps Allow pairing, or runs continoid pair --allow; both then show the same code).
private struct PairAddressRow: View {
    let actions: SettingsActions
    @State private var address = ""
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.brand) private var c

    var body: some View {
        SettingsRow(title: L10n.text("devices.pair.address", fallback: "Tailscale name or IP address"),
                    subtitle: L10n.text("devices.pair.address.detail", fallback: "Allow pairing on the other device first."), stackWhenNarrow: true) {
            if snapshot {
                // ImageRenderer cannot draw an AppKit text field: screenshots show its placeholder instead.
                Text(L10n.text("devices.pair.address.placeholder", fallback: "work or 100.64.0.10"))
                    .font(BrandFont.body(13))
                    .foregroundStyle(c.on2)
                    .padding(.horizontal, 8)
                    .frame(width: 170, height: 24, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(c.s2))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(c.ol, lineWidth: 1))
            } else {
                TextField(L10n.text("devices.pair.address.placeholder", fallback: "work or 100.64.0.10"), text: $address)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("tailscale-address")
                    .frame(width: 170)
                    .accessibilityLabel(L10n.text("devices.pair.address", fallback: "Tailscale name or IP address"))
                    .onSubmit { submit() }
            }
            Button(L10n.text("action.pair", fallback: "Pair")) { submit() }
                .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func submit() {
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        actions.pairAddress(typed)
        address = ""
    }
}

/// "Same Wi-Fi", "Private network", "Direct" or "Relay (Mumbai)" next to a connected device.
struct RouteChip: View {
    let text: String
    @Environment(\.brand) private var c

    var body: some View {
        Text(text)
            .font(BrandFont.body(11, .semibold))
            .foregroundStyle(c.tbi)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(c.tb))
            .fixedSize()
            .accessibilityLabel(String(format: L10n.text("connect.route.accessibility", fallback: "Connected through %@"), text))
    }
}
