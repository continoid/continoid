import SwiftUI

extension CallMediaMode {
    var title: String {
        switch self {
        case .pauseThenMute: L10n.text("callMedia.mode.pauseMute", fallback: "Pause, then mute what cannot pause")
        case .pauseOnly: L10n.text("callMedia.mode.pause", fallback: "Pause only")
        case .muteOnly: L10n.text("callMedia.mode.mute", fallback: "Mute only")
        }
    }
}

extension CallMediaRestoration {
    /// Temporary Mac mutes always release at call end. Keep the old stored key readable,
    /// but do not offer two choices with the same sound-only behavior.
    static let macChoices: [CallMediaRestoration] = [.restoreAndResume, .restoreSound]
    var title: String {
        switch self {
        case .restoreAndResume: L10n.text("callMedia.restore.resume", fallback: "Restore sound and resume playback")
        case .restoreSound: L10n.text("callMedia.restore.sound", fallback: "Restore sound, leave playback paused")
        case .leaveAsIs: L10n.text("callMedia.restore.macManual", fallback: "Restore sound, resume playback manually")
        }
    }
}

struct CallMediaSettingsCard: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Environment(\.brand) private var c

    private var enabled: Bool { featureToggle(.callQuiet, model, actions).isOn }
    private var devices: [TrustedDeviceInfo] { model.trustedDevices.filter { !model.restrictedDevices.contains($0.id) } }

    var body: some View {
        let cardInfo = [
            ContinoidFeature.callQuiet.subtitle,
            L10n.text("callMedia.limits", fallback: "Music and Spotify have independent controls; other apps may be limited. Call audio is protected. Mac calls without an integration use the manual mark below."),
        ].joined(separator: "\n\n")
        FeatureCard(card: .callQuiet, toggle: featureToggle(.callQuiet, model, actions),
                    info: cardInfo) {
            SettingsRow(title: L10n.text("callMedia.mode", fallback: "During a call"),
                        info: L10n.text("callMedia.audioAccess", fallback: "Mac muting needs macOS 14.2 or later and System Audio Recording access. Audio stays in memory and is discarded; nothing is recorded or sent."),
                        stackWhenNarrow: true) {
                Picker("", selection: Binding(get: { model.callMediaMode }, set: actions.setCallMediaMode)) {
                    ForEach(CallMediaMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().macClickPointer().accessibilityLabel(L10n.text("callMedia.mode", fallback: "During a call")).frame(minWidth: 270)
            }.disabled(!enabled)
            SettingsRow(title: L10n.text("callMedia.restore", fallback: "After the last call"),
                        info: L10n.text("callMedia.ownership", fallback: "Only changes made by Continoid are restored. Later playback, volume and output choices stay yours."),
                        stackWhenNarrow: true) {
                Picker("", selection: Binding(get: { model.callMediaRestoration == .leaveAsIs ? .restoreSound : model.callMediaRestoration }, set: actions.setCallMediaRestoration)) {
                    ForEach(CallMediaRestoration.macChoices, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().macClickPointer().accessibilityLabel(L10n.text("callMedia.restore", fallback: "After the last call")).frame(minWidth: 270)
            }.disabled(!enabled)
            if model.showsDeviceChoices {
                DeviceChoicesRow(feature: SettingsCardID.callQuiet.title, chips: DeviceChoices.callQuiet(model, actions))
            }
        } more: {
            SettingsRow(title: L10n.text("callMedia.manual", fallback: "This Mac's call status"),
                        info: L10n.text("callMedia.manual.detail", fallback: "A manual mark for FaceTime, Zoom or browser calls. It never answers or ends an actual call.")) {
                Button(model.callMediaManual ? L10n.text("callMedia.offCall", fallback: "I'm off the call") : L10n.text("callMedia.onCall", fallback: "I'm on a call")) {
                    actions.setManualCall(!model.callMediaManual)
                }.buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
            }.disabled(!enabled)
            if !devices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(devices) { device in
                        Text(device.name + ": " + (model.callMediaStatuses[device.id] ?? L10n.text("callMedia.waiting", fallback: "Waiting for this device's playback result")))
                            .font(BrandFont.body(12))
                            .foregroundStyle(c.on2)
                    }
                }.padding(.vertical, 8).settingsSearchSkip()
            }
            if !model.callMediaRecovery.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.callMediaRecovery) { item in
                        Label(item.temporaryMute ? String(format: L10n.text("callMedia.recovery.temporary",
                            fallback: "Continoid could not finish sound recovery for %@. Try Restore sound."), item.appName) :
                            String(format: L10n.text("callMedia.recovery", fallback: "Open %@, restore its volume (previously %d%%), then check sound recovery or retry Reset Everything."),
                                     item.appName, item.originalVolume), systemImage: "exclamationmark.triangle")
                            .font(BrandFont.body(12)).foregroundStyle(c.warn)
                    }
                    Button(L10n.text("callMedia.recovery.check", fallback: "Check sound recovery"), action: actions.checkCallMediaRecovery)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                }.padding(.vertical, 6).settingsSearchSkip()
            }
            if model.callMediaCanRestoreSound {
                SettingsRow(title: L10n.text("callMedia.restore.backup", fallback: "Restore sound"),
                    info: L10n.text("callMedia.restore.backup.detail", fallback: "Remove Continoid's temporary mute without starting playback. This also works during a call.")) {
                    Button(L10n.text("callMedia.restore.backup", fallback: "Restore sound"), action: actions.restoreCallMediaSound)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                }
            }
        }
    }
}

/// Uses the existing panel/PillButton treatments and remains reachable without selecting a phone.
struct CallMediaManualPanelRow: View {
    let active: Bool
    let toggle: () -> Void
    @State private var showingInfo = false
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    var body: some View {
        let infoText = L10n.text("callMedia.manual.info", fallback: "Mutes or pauses media playing on your device while you’re on a call on this Mac.")
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: active ? "phone.fill" : "phone").foregroundStyle(c.on2)
                Text(L10n.text("callMedia.manual.short", fallback: "This Mac's call"))
                    .font(BrandFont.body(12)).foregroundStyle(c.on2)
                Spacer(minLength: 6)
                Button(active ? L10n.text("callMedia.offCall", fallback: "I'm off the call") : L10n.text("callMedia.onCall", fallback: "I'm on a call"), action: toggle)
                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                Button {
                    withAnimation(BrandMotion.animation(BrandMotion.small, reduce: reduce)) { showingInfo.toggle() }
                } label: {
                    Image(systemName: showingInfo ? "info.circle.fill" : "info.circle")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(showingInfo ? c.tbi : c.on2)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(showingInfo ? c.tb : c.s2))
                        .contentShape(Circle())
                }
                .buttonStyle(MacActionStyle(radius: 100))
                .help(infoText)
                .accessibilityLabel(L10n.text("callMedia.manual.info.label", fallback: "About This Mac's call"))
            }
            .frame(minHeight: 34)
            if showingInfo {
                Text(infoText)
                    .font(BrandFont.body(11.5))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(c.s2))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(c.olv, lineWidth: 1))
            }
        }
        .help(L10n.text("callMedia.manual.detail", fallback: "A manual mark for FaceTime, Zoom or browser calls. It never answers or ends an actual call."))
    }
}
