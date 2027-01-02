import SwiftUI

/// "Connected to OnePlus 11", "Connecting to …" or "Not connected".
func connectionText(_ model: SettingsModel) -> String {
    if model.connectedCount > 1 {
        return String(format: L10n.text("thisMac.connectedMany", fallback: "Connected to %d devices"), model.connectedCount)
    }
    return switch model.state {
    case let .connected(_, name): String(format: L10n.text("thisMac.connected", fallback: "Connected to %@"), name)
    case let .connecting(name), let .waitingForAllow(name): String(format: L10n.text("panel.connecting", fallback: "Connecting to %@"), name)
    case let .verification(prompt): String(format: L10n.text("panel.connecting", fallback: "Connecting to %@"), prompt.peerName)
    case .failed: L10n.text("thisMac.failed", fallback: "Couldn\u{2019}t connect")
    case .idle, .paired: L10n.text("thisMac.idle", fallback: "Not connected")
    }
}

struct DeviceNameRow: View {
    let name: String
    let onSave: (String) -> Void
    var divider = false
    @State private var editing = false
    @State private var draft = ""
    @Environment(\.brand) private var c

    var body: some View {
        SettingsRow(title: L10n.text("settings.deviceName", fallback: "Device name"),
                    subtitle: editing ? nil : name,
                    divider: divider) {
            if editing {
                TextField(L10n.text("settings.deviceName", fallback: "Device name"), text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .onSubmit(save)
                Button(L10n.text("action.cancel", fallback: "Cancel")) { editing = false }
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                Button(L10n.text("action.save", fallback: "Save"), action: save)
                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                    .disabled(trimmed.isEmpty || trimmed == name)
            } else {
                Button(L10n.text("action.rename", fallback: "Rename")) {
                    draft = name
                    editing = true
                }
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
            }
        }
    }

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmed.isEmpty, trimmed != name else { return }
        onSave(trimmed)
        editing = false
    }
}

struct DeviceCard: View {
    let device: TrustedDeviceInfo
    let model: SettingsModel
    let actions: SettingsActions
    @State private var confirmForget = false
    @Environment(\.brand) private var c

    var body: some View {
        let ring = model.rings.first { $0.deviceID == device.id }
        let connected = ring?.state == .connected
        let platform = ring?.platform ?? (model.macDevices.contains(device.id) ? "macos" : nil)
        let route = connected ? routeChipText(model.health[device.id]) : nil
        let detailStatus = route ?? ring.map { ringStatusDetail($0, now: model.now) } ?? L10n.text("ring.offline", fallback: "Offline")
        let shortStatus = route ?? ring.map(ringStatusText) ?? L10n.text("ring.offline", fallback: "Offline")
        SettingsCard {
            HStack(spacing: 12) {
                DeviceIdentityView(
                    name: device.name,
                    platform: platform,
                    state: ring?.state ?? (connected ? .connected : .offline),
                    detailStatus: detailStatus,
                    shortStatus: shortStatus,
                    battery: connected ? model.batteries[device.id] : nil
                )
                .accessibilityElement(children: .combine)
                if ring?.canRetry == true {
                    Button(L10n.text("panel.retryNow", fallback: "Retry now")) { actions.retryDevice(device.id) }
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                        .help(ring.map(ringRetryHelp) ?? "")
                }
                // Phone files window (Files 2.0): PhoneFilesDeviceEntry.swift.
                PhoneFilesDeviceEntry(deviceID: device.id, model: model, actions: actions)
                if model.restrictedDevices.contains(device.id) {
                    Button(L10n.text("devices.trustAsMine", fallback: "Trust as my device")) { actions.trustAsMyDevice(device.id) }
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                        .help(L10n.text("devices.restricted.detail", fallback: "Paired over your tailnet or a server: nothing is shared with it until you trust it."))
                }
                Button(L10n.text("action.forget", fallback: "Forget")) { confirmForget = true }
                    .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
            }
            .padding(.vertical, 8)
            .settingsSearchAnchor(device.name)
            if let health = model.health[device.id] {
                ConnectionHealthRow(health: health, now: model.now)
            }
            // What this Mac shares with the device is now chosen in each feature's card (its Devices row).
        }
        // Rows here have the same titles in every device's card: search tells them apart by device.
        .settingsSearchScope(device.id)
        .confirmationDialog(
            String(format: L10n.text("devices.forget.title", fallback: "Forget %@?"), device.name),
            isPresented: $confirmForget
        ) {
            Button(L10n.text("action.forget", fallback: "Forget"), role: .destructive) { actions.forget(device.id) }
        } message: {
            Text(L10n.text("devices.forget.body", fallback: "This Mac stops trusting it. To use it again, pair and compare the code once more."))
        }
    }
}

/// Device discovery, QR pairing and the Android installer.
struct PairNewCard: View {
    let model: SettingsModel
    let actions: SettingsActions
    var showsAllowPairing = true

    var body: some View {
        let nearby = model.rings.filter { !$0.trusted }
        FeatureCard(card: .pair, headerAnchor: SettingsCardID.pair.title,
                    info: L10n.text("devices.pair.detail", fallback: "Open Continoid on both devices, on the same Wi-Fi or Tailscale network. Confirm only if the codes match.")) {
            switch model.pairingFlow {
            case .idle, .connected:
                if let request = model.pairingRequest {
                    PairingRequestContent(request: request, onAllow: actions.allowPairing, onDismiss: actions.dismissPairingRequest)
                        .settingsSearchSkip()
                }
                if showsAllowPairing {
                    AllowPairingRow(armedSeconds: model.pairingArmedSeconds, onAllow: actions.allowPairing, onStop: actions.stopAllowingPairing)
                        .settingsSearchSkip()
                }
                BluetoothPairingRow(state: model.bluetoothPairing, toggle: actions.toggleBluetoothPairing)
                    .settingsSearchSkip()
                discoveryContent(nearby: nearby)
            default:
                VStack(alignment: .leading, spacing: 12) {
                    PairingFlowContent(state: model.pairingFlow, actions: actions.pairingFlow)
                }
                .settingsSearchSkip()
            }
        }
    }

    @ViewBuilder private func discoveryContent(nearby: [DeviceRing]) -> some View {
        SettingsRow(
            title: L10n.text("devices.pair.discovery", fallback: "Find devices"),
            subtitle: model.rediscoverStatus
        ) {
            Button(L10n.text("devices.lookAgain.action", fallback: "Refresh")) { actions.lookForDevices() }
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                .disabled(model.rediscovering)
        }
        ForEach(nearby) { ring in
            SettingsRow(title: ring.name, subtitle: ringStatusText(ring)) {
                Button(L10n.text("action.pair", fallback: "Pair")) { actions.pair(ring) }
                    .accessibilityLabel(String(format: L10n.text("devices.pair.named", fallback: "Pair with %@"), ring.name))
                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                    .disabled(!ring.canConnect)
            }
            .settingsSearchSkip()
        }
        SettingsRow(title: L10n.text("localPair.title", fallback: "Pair with a QR code"),
                    subtitle: L10n.text("localPair.android.detail", fallback: "For Android devices with Continoid installed.")) {
            Button(L10n.text("localPair.short", fallback: "Show pairing QR"), action: actions.showLocalPairing)
                .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
        }
        SettingsCard(title: L10n.text("devices.pair.android", fallback: "Android app")) {
            AndroidDownloadRow()
        }
    }
}
