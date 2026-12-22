import AppKit
import Combine
import SwiftUI

/*
 * Menu bar panel. Phone status and controls stay above the clipboard and scrolling activity,
 * so a new history entry never shifts a button under the pointer.
 *
 * The view draws from a plain `PanelModel`, so screenshots render it from sample state.
 */

enum RingingState: Equatable {
    /// The phone is ringing this Mac.
    case mac(String)
    /// This Mac is ringing the phone.
    case phone(String)
}

enum NotificationPrompt: Equatable { case request, openSettings }

struct PhoneQuietDisplay: Equatable, Identifiable {
    let deviceID: String
    let deviceName: String
    let state: PhoneQuietState?
    var sharedDndActive = false
    var id: String { deviceID }

    // A full status includes the ringer and timers and supersedes the read-only Focus report.
    var dndActive: Bool { state?.dndActive ?? sharedDndActive }
    var isActive: Bool { dndActive || state?.isSilenced == true }
}

struct PanelModel {
    var onboardingDone = true
    /// Once after an update from before v0.10 setup: "See what's new and review your setup".
    var showsSetupReview = false
    var state: PairingState = .idle
    /// The pairing in progress only; drives the pairing card (PairingViews.swift).
    var pairingFlow: PairingState = .idle
    /// Allow pairing: seconds left (0: off), and a device that tried to pair while it was off.
    var pairingArmedSeconds = 0
    var pairingRequest: PairingRequest?
    var rings: [DeviceRing] = []
    var battery: RemoteBatteryStatus?
    /// Each connected phone's own battery, by device id.
    var batteries: [String: RemoteBatteryStatus] = [:]
    /// The phone single-target actions go to.
    var targetDeviceID: String?
    var transfers: [FileTransferRow] = []
    /// Folder cards drawn expanded (screenshots; in the app the card's disclosure decides).
    var expandedTransfers: Set<String> = []
    var hasTransferHistory = false
    /// Text messages: unread texts on the target phone; nil when Text messages is not available.
    var messagesUnread: Int?
    /// The Calls window is on and allowed for the selected phone at both ends.
    var callsAvailable = false
    var receivedLink: String?
    var ringing: RingingState?
    var call: RemoteCallStatus?
    /// Codes from messages and email: every live code (ten minutes each, at most five), newest first.
    var codes: [LiveCodeCard] = []
    /// Latest, use this one or Older, replaced, by card.
    var codeMarks: [String: CodeCardMark] = [:]
    /// Codes from messages > On this Mac: the model download, then "ready" until dismissed.
    var codeModel: CodeModelPanelState?
    var rows: [StreamRow] = []
    var showPreviews = true
    var now = Date()
    var available: Set<ContinoidFeature> = []
    var clipboardLine: String?
    var clipboardHidden = false
    /// Clipboard or file-send status shown inside SendBar.
    var status: String?
    /// Discovery status ("Looking for devices…") shown near the device list, never in SendBar.
    var rediscoverStatus: String?
    /// Quick-action feedback (Lock, Ping, Link, Camera, Screen, Call) shown under QuickActionBar.
    var actionStatus: String?
    var notificationPrompt: NotificationPrompt?
    var mediaPlayer: MediaPlayer = .off
    var mediaChoices: [MediaPlayer] = MediaPlayer.fixed
    var mediaDetail = ""
    var callMediaEnabled = false
    var callMediaManual = false
    /// The browser "Send the current tab" asks (Safari or Chrome), nil when none is running.
    var browserName: String?
    /// The selected phone takes photos for this Mac (camera_draft1): its name, for File > Take Photo.
    var cameraPhone: String?
    /// Phones whose screen this Mac can show (screen_draft1), by device ID, for Show Phone Screen.
    var screenPhones: Set<String> = []
    /// The selected phone's name when its screen can be shown, for File > Show Screen.
    var screenPhone: String?
    /// Quiet control availability on each connected phone, by device ID.
    var phoneQuietAvailability: [String: PhoneQuietAvailability] = [:]
    /// What is playing on the selected phone (`phone_media_draft1`), nil when nothing is.
    var phoneNowPlaying: PhoneNowPlaying?
    /// The selected phone's name, for the now-playing card.
    var phoneMediaName: String?
    /// Phones that answer "What is on the phone now" (notifications_snapshot_draft1).
    var phoneNotificationsAvailability: Set<String> = []
    /// Live quiet state for each connected phone (connection order).
    var phoneQuietStates: [PhoneQuietDisplay] = []
    /// Monotonic uptime matched to `now` when driving live quiet countdowns from `ContinoidPanel`.
    var monotonicNow: TimeInterval? = nil
    var fileTransferActive = false

    var resolvedTargetDeviceID: String? {
        if let targetDeviceID { return targetDeviceID }
        if case let .connected(deviceID, _) = state { return deviceID }
        return nil
    }

    var targetQuietState: PhoneQuietState? {
        resolvedTargetDeviceID.flatMap { id in phoneQuietStates.first { $0.deviceID == id }?.state }
    }

    var targetQuietAvailability: PhoneQuietAvailability? {
        resolvedTargetDeviceID.flatMap { phoneQuietAvailability[$0] }
    }
    /// Automatic clipboard is running for the connected device.
    var autoClipboard = false
    /// "Look for devices again" is running.
    var rediscovering = false
    /// In-app update progress (Sparkle drives it; no system windows).
    var update: UpdateFlow = .idle
    var appVersion = ""
    /// Update all: this Mac and the phones connected to it.
    var updateAll = UpdateAllDisplay()
    /// The pairing file could not be loaded; phones wait until Try again succeeds.
    var pairingStoreIssue: PairingStoreIssue?
    var shortcutKeys: [ShortcutAction: String] = [:]
    var shortcutShift = false

    func shortcutKey(for action: ShortcutAction) -> String? {
        guard let key = shortcutKeys[action],
              ShortcutSettings.keys.contains(where: { $0.0 == key }) else { return nil }
        return key
    }

    func shortcutLabel(for action: ShortcutAction) -> String? {
        shortcutKey(for: action).flatMap { ShortcutSettings.label(for: $0, shift: shortcutShift) }
    }

    func helpWithShortcut(_ help: String?, for action: ShortcutAction, fallbackTitle: String? = nil) -> String? {
        guard let label = shortcutLabel(for: action) else { return help }
        if let help, !help.isEmpty { return "\(help) (\(label))" }
        if let fallbackTitle { return "\(fallbackTitle) (\(label))" }
        return label
    }

    var connectedName: String? {
        if case let .connected(_, name) = state { return name }
        return nil
    }

    var isConnected: Bool { connectedName != nil }

    /// Sparkle's own card, unless Update all already covers this Mac's update.
    var showsUpdateCard: Bool {
        guard update.showsInPanel else { return false }
        if updateAll.activeRun?.local != nil { return false }
        if updateAll.showsPanelCard, updateAll.plan.includesLocal {
            switch update {
            case .available, .ready: return false
            default: break
            }
        }
        return true
    }

    /// True once at least one device is paired with this Mac.
    var hasPairedDevice: Bool { rings.contains { $0.trusted } }

    /// True while a pairing handshake is actively running (`connecting`, `waitingForAllow`, `verification`).
    var isActivelyPairing: Bool {
        switch pairingFlow {
        case .connecting, .waitingForAllow, .verification: true
        default: false
        }
    }

    /// True while add-device controls (unpaired nearby chips, refresh button, Allow pairing) should be shown.
    func showsAddDeviceControls(showingAddDevice: Bool) -> Bool {
        !hasPairedDevice || showingAddDevice || pairingArmedSeconds > 0 || isActivelyPairing
    }

    /// Rings shown in the menu-bar popover. Unpaired nearby devices stay hidden once a device is
    /// already paired until the user clicks Add (+), pairing is armed, or a pairing attempt runs.
    func visibleRings(showingAddDevice: Bool) -> [DeviceRing] {
        guard hasPairedDevice else { return rings }
        if showsAddDeviceControls(showingAddDevice: showingAddDevice) { return rings }
        return rings.filter { $0.trusted || $0.state == .connecting }
    }

    /// "Pairing from a phone?" shows automatically only before any device is paired, while armed, or
    /// after clicking Add (+). Never covers an active pairing card or an incoming request card.
    func showsAllowPairing(showingAddDevice: Bool) -> Bool {
        switch pairingFlow {
        case .idle, .connected: break
        default: return false
        }
        if pairingArmedSeconds > 0 { return true }
        guard pairingRequest == nil else { return false }
        return !hasPairedDevice || showingAddDevice
    }
}

struct PanelActions {
    var panelPairing: PairingCoordinator?
    var showLocalPairing: () -> Void = {}
    var openSettings: () -> Void = {}
    var quit: () -> Void = {}
    var completeOnboarding: () -> Void = {}
    var openSetupReview: () -> Void = {}
    var dismissSetupReview: () -> Void = {}
    var connect: (DeviceRing) -> Void = { _ in }
    var disconnect: () -> Void = {}
    var disconnectDevice: (String) -> Void = { _ in }
    var selectDevice: (String) -> Void = { _ in }
    /// The code prompt's buttons name the prompt they belong to (its token).
    var confirm: (String) -> Void = { _ in }
    var reject: (String) -> Void = { _ in }
    var cancel: () -> Void = {}
    var retryPairing: () -> Void = {}
    var allowPairing: () -> Void = {}
    var stopAllowingPairing: () -> Void = {}
    var dismissPairingRequest: () -> Void = {}
    var openLocalNetworkSettings: () -> Void = {}
    var sendClipboard: () -> Void = {}
    var openClipboardHistory: () -> Void = {}
    var dropFiles: ([URL]) -> Bool = { _ in false }
    var chooseFile: () -> Void = {}
    var openDropWindow: () -> Void = {}
    var showTransfers: () -> Void = {}
    var sendLink: () -> Void = {}
    var sendBrowserTab: () -> Void = {}
    var takePhoto: () -> Void = {}
    /// Show Phone Screen: nil is the selected phone.
    var showPhoneScreen: (String?) -> Void = { _ in }
    /// Lock the selected phone.
    var lockAndroid: () -> Void = {}
    var call: () -> Void = {}
    var ping: () -> Void = {}
    var find: () -> Void = {}
    var stopFinding: () -> Void = {}
    var showPhoneQuietInstructions: (String) -> Void = { _ in }
    var setPhoneDnd: (_ deviceID: String?, _ active: Bool, _ durationSeconds: Int?) -> Void = { _, _, _ in }
    var setPhoneSilence: (_ deviceID: String?, _ active: Bool, _ mode: PhoneSilenceMode, _ durationSeconds: Int?) -> Void = { _, _, _, _ in }
    var setPlayer: (MediaPlayer) -> Void = { _ in }
    var phoneMediaSeek: (Int) -> Void = { _ in }
    var phoneMediaCommand: (PhoneMediaCommand) -> Void = { _ in }
    var refreshMedia: () -> Void = {}
    var setManualCall: (Bool) -> Void = { _ in }
    var openLink: () -> Void = {}
    var dismissLink: () -> Void = {}
    var cancelTransfer: (String) -> Void = { _ in }
    var cancelAllTransfers: () -> Void = {}
    var retryTransfer: (String) -> Void = { _ in }
    var resumeTransfer: (String) -> Void = { _ in }
    var callAction: (RemoteCallAction) -> Void = { _ in }
    var copyCode: (String) -> Void = { _ in }
    var dismissCode: (String) -> Void = { _ in }
    var codeModel = CodeModelPanelActions()
    var enableNotifications: () -> Void = {}
    var retryDevice: (String) -> Void = { _ in }
    var lookForDevices: () -> Void = {}
    var update = UpdateFlowActions()
    var updateAll = UpdateAllActions()
    var retryPairingStore: () -> Void = {}
    /// Files 2.0: the Phone files window (nil: the selected phone), the History window, the Tray,
    /// a drop on one device's tile, and Show in Finder for a transfer row.
    var openPhoneFiles: (String?) -> Void = { _ in }
    var openTransferHistory: () -> Void = {}
    /// Text messages: the Messages window.
    var openMessages: () -> Void = {}
    var openCalls: () -> Void = {}
    var openTray: () -> Void = {}
    var dropFilesOnDevice: ([URL], String) -> Bool = { _, _ in false }
    var showInFinder: (URL) -> Void = { _ in }
}

struct StreamPanelView: View {
    let model: PanelModel
    let actions: PanelActions
    @State private var showingAddDevice: Bool
    @State private var editingActions = false
    @AppStorage("settings.panel.shortcuts") private var shortcuts = PanelShortcuts()
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    static let width: CGFloat = 360
    /// The stream scrolls inside this height so the panel never grows past the screen.
    static let maximumStreamHeight = StreamList.headerHeight + StreamList.rowHeight * 5

    init(model: PanelModel, actions: PanelActions, showingAddDevice: Bool = false) {
        self.model = model
        self.actions = actions
        _showingAddDevice = State(initialValue: showingAddDevice)
    }

    var body: some View {
        VStack(spacing: 0) {
            if editingActions {
                PanelShortcutEditor(model: model, shortcuts: $shortcuts) { editingActions = false }
            } else {
                if !model.onboardingDone || !model.hasPairedDevice {
                    HStack(spacing: 7) {
                        AuroraMark(size: 20)
                        Text(L10n.text("app.name", fallback: "Continoid")).font(.headline)
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                }
                if !model.onboardingDone {
                    WelcomeCard(onContinue: actions.completeOnboarding)
                        .padding(12)
                } else {
                    main
                }
                footer
            }
        }
        .frame(width: Self.width)
        .background { MacFloatingGlassBackdrop(cornerRadius: 22) }
        // Menu-bar drops: device and Tray tiles while a drag hovers (SendSheet.swift).
        .overlay { DropTilesOverlay(model: model, actions: actions) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onChange(of: model.pairingFlow) { flow in
            if case .paired = flow { showingAddDevice = false }
        }
        // The status window retains its hosting view between presentations.
        .onChange(of: actions.panelPairing != nil) { if !$0 { editingActions = false } }
        .onDisappear { showingAddDevice = false }
    }

    private func toggleAddDevice() {
        let next = !showingAddDevice
        withAnimation(BrandMotion.animation(BrandMotion.small, reduce: reduce)) {
            showingAddDevice = next
        }
        if next, !model.rediscovering, !model.rings.contains(where: { !$0.trusted }) {
            actions.lookForDevices()
        }
    }

    @ViewBuilder private var main: some View {
        let shownRings = model.visibleRings(showingAddDevice: showingAddDevice)
        let showsAddControls = model.showsAddDeviceControls(showingAddDevice: showingAddDevice)
        if shownRings.isEmpty {
            SearchingCard(rediscovering: model.rediscovering, onLookAgain: actions.lookForDevices)
                .padding(.horizontal, 12)
                .padding(.top, 12)
        } else {
            HStack(alignment: .top, spacing: 0) {
                DeviceChips(rings: shownRings, batteries: model.batteries, targetDeviceID: model.resolvedTargetDeviceID,
                            fileTransferActive: model.fileTransferActive,
                            rediscovering: model.rediscovering, now: model.now, actions: actions)
                HStack(spacing: 3) {
                    if showsAddControls {
                        DeviceHeaderButton(symbol: "arrow.clockwise.circle",
                                           label: L10n.text("panel.lookAgain", fallback: "Look for devices again"),
                                           busy: model.rediscovering, action: actions.lookForDevices)
                    }
                    if model.hasPairedDevice {
                        DeviceHeaderButton(symbol: showingAddDevice ? "xmark.circle" : "plus.circle",
                                           label: showingAddDevice
                                               ? L10n.text("panel.addDevice.hide", fallback: "Hide add device options")
                                               : L10n.text("panel.addDevice", fallback: "Add a new device"),
                                           action: toggleAddDevice)
                    }
                }
                .padding(.top, 10)
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .padding(.top, 12)
            if let rediscoverStatus = model.rediscoverStatus, !rediscoverStatus.isEmpty {
                DeviceStatusLine(text: rediscoverStatus, spinning: model.rediscovering && !showsAddControls)
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
            }
        }
        stateCard
        if let issue = model.pairingStoreIssue {
            NoticeBanner(
                symbol: "key",
                text: pairingStoreIssueText(issue),
                button: L10n.text("action.retry", fallback: "Retry"),
                action: actions.retryPairingStore
            )
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
        if model.showsSetupReview {
            SetupReviewBanner(onOpen: actions.openSetupReview, onDismiss: actions.dismissSetupReview)
                .padding(.horizontal, 12)
                .padding(.top, 12)
        }
        if let prompt = model.notificationPrompt {
            NoticeBanner(
                symbol: "bell.badge",
                text: L10n.text("panel.notifications.prompt", fallback: "Allow notifications on this Mac to see Android alerts."),
                button: prompt == .request
                    ? L10n.text("panel.notifications.enable", fallback: "Allow")
                    : L10n.text("panel.notifications.settings", fallback: "Open Settings"),
                action: actions.enableNotifications
            )
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
        LiveCards(model: model, actions: actions)
        if let playing = model.phoneNowPlaying {
            PhoneNowPlayingCard(state: playing, deviceName: model.phoneMediaName, actions: actions)
                .padding(.horizontal, 12)
                .padding(.top, 10)
        }
        if model.callMediaEnabled && model.callMediaManual && !shortcuts.pinned.contains(.macCall) {
            CallMediaManualPanelRow(active: true) { actions.setManualCall(false) }
                .padding(.horizontal, 12)
                .padding(.top, 10)
        }
        PhoneQuietCards(model: model, actions: actions)
        Group {
            // Keep the controls mounted across reconnects. Only the preview is device-specific.
            if let pairing = actions.panelPairing {
                let id = model.isConnected ? model.resolvedTargetDeviceID : nil
                PhoneGlancePanel(pairing: pairing, deviceID: id,
                                 photosAvailable: id != nil && model.available.contains(.files),
                                 notificationsAvailable: id.map(model.phoneNotificationsAvailability.contains) == true) { tab, toggle in
                    quickActions(tab: tab, toggle: toggle)
                }
            } else {
                quickActions(tab: nil, toggle: { _ in })
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        if model.isConnected, let actionStatus = model.actionStatus, !actionStatus.isEmpty {
            ActionStatusLine(text: actionStatus)
                .padding(.horizontal, 14)
                .padding(.top, 6)
        }
        SendBar(model: model, actions: actions)
            .padding(.horizontal, 12)
            .padding(.top, 6)
        StreamList(rows: model.rows, showPreviews: model.showPreviews, now: model.now, hasLiveCards: hasLiveCards)
            .padding(.bottom, 8)
    }

    private func quickActions(tab: PhoneGlanceTab?, toggle: @escaping (PhoneGlanceTab) -> Void) -> some View {
        QuickActionBar(model: model, actions: actions, shortcuts: shortcuts, glance: tab, toggleGlance: toggle,
                       edit: { editingActions = true })
    }

    private var hasLiveCards: Bool {
        !model.transfers.isEmpty || model.receivedLink != nil || model.ringing != nil || model.call != nil || !model.codes.isEmpty || model.codeModel != nil || model.showsUpdateCard || model.updateAll.showsPanelCard || model.phoneQuietStates.contains(where: \.isActive)
    }

    @ViewBuilder private var stateCard: some View {
        switch model.pairingFlow {
        case .idle, .connected:
            if let request = model.pairingRequest {
                CardShell {
                    PairingRequestContent(request: request, onAllow: actions.allowPairing, onDismiss: actions.dismissPairingRequest)
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
            }
        default:
            CardShell {
                PairingFlowContent(state: model.pairingFlow, actions: PairingFlowActions(
                    confirm: actions.confirm, reject: actions.reject, cancel: actions.cancel, retry: actions.retryPairing,
                    openLocalNetworkSettings: actions.openLocalNetworkSettings
                ))
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
        if model.showsAllowPairing(showingAddDevice: showingAddDevice) {
            AllowPairingRow(armedSeconds: model.pairingArmedSeconds, onAllow: actions.allowPairing, onStop: actions.stopAllowingPairing)
                .padding(.horizontal, 12)
                .padding(.top, 4)
            Button(L10n.text("localPair.title", fallback: "Pair with a QR code"), action: actions.showLocalPairing)
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                .padding(.horizontal, 12)
                .padding(.top, 8)
        }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Button(action: actions.openSettings) {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape")
                    Text(L10n.text("panel.settings", fallback: "Settings…"))
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .panelHover()
            Spacer()
            Button(action: actions.quit) {
                Text(L10n.text("panel.quit", fallback: "Quit Continoid"))
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .panelHover()
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 42)
        .overlay(alignment: .top) { Divider().padding(.horizontal, 16) }
    }
}

/// Midnight with two soft aurora glows. Static: no blur, nothing animates.
struct AuroraBand: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                BrandPalette.midnight
                RadialGradient(
                    colors: [BrandPalette.auroraPurple.opacity(0.30), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: max(proxy.size.width, 1) * 0.8
                )
                RadialGradient(
                    colors: [BrandPalette.auroraBlue.opacity(0.22), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: max(proxy.size.width, 1) * 0.8
                )
            }
        }
    }
}

// MARK: - Device chips

private struct DeviceChips: View {
    let rings: [DeviceRing]
    /// Each connected phone's own battery.
    let batteries: [String: RemoteBatteryStatus]
    let targetDeviceID: String?
    let fileTransferActive: Bool
    let rediscovering: Bool
    let now: Date
    let actions: PanelActions

    var body: some View {
        if rings.count > 2 {
            BoundedScroll { devices }.frame(height: 110)
        } else {
            devices
        }
    }

    private var devices: some View {
        VStack(spacing: 2) {
            ForEach(rings) { ring in chip(ring) }
        }
    }

    @ViewBuilder private func chip(_ ring: DeviceRing) -> some View {
        let content = DeviceChip(ring: ring, battery: ring.state == .connected ? ring.deviceID.flatMap { batteries[$0] } : nil,
                                 now: now, selected: rings.count > 1 && targetDeviceID != nil && ring.deviceID == targetDeviceID)
        switch ring.state {
        case _ where ring.canRetry:
            // A trusted device Continoid is still trying to reach: say so, and offer to try now.
            PopUpMenuButton(items: {
                [
                    PopUpMenuItem(
                        title: L10n.text("panel.retryNow", fallback: "Retry now"),
                        symbol: "arrow.clockwise",
                        action: { if let id = ring.deviceID { actions.retryDevice(id) } }
                    ),
                    PopUpMenuItem(
                        title: L10n.text("panel.lookAgain", fallback: "Look for devices again"),
                        enabled: !rediscovering, symbol: "dot.radiowaves.left.and.right",
                        action: actions.lookForDevices
                    ),
                ]
            }) { content }
            .panelHover()
            .help(ringRetryHelp(ring))
        case .connected:
            PopUpMenuButton(items: {
                actions.connectionMenu(for: ring, selectedID: targetDeviceID, transferActive: fileTransferActive)
            }) { content }
            .panelHover()
            .help(L10n.text("panel.chip.connected.help", fallback: "Connected. Click for options."))
        case .nearby where ring.canConnect:
            Button { actions.connect(ring) } label: { content }
                .buttonStyle(PressScaleStyle())
                .help(ring.trusted
                      ? L10n.text("panel.chip.reconnect.help", fallback: "Connect to this device")
                      : L10n.text("panel.chip.pair.help", fallback: "Pair with this device"))
        default:
            content
        }
    }
}

extension PanelActions {
    /// Phone features live in Quick Actions. The header manages only the connection.
    func connectionMenu(for ring: DeviceRing, selectedID: String?, transferActive: Bool) -> [PopUpMenuItem] {
        var items: [PopUpMenuItem] = []
        if let id = ring.deviceID, id != selectedID {
            items.append(PopUpMenuItem(title: String(format: L10n.text("panel.sendTo", fallback: "Send to %@"), ring.name),
                                       symbol: "checkmark.circle") { selectDevice(id) })
            items.append(.separator)
        }
        items.append(PopUpMenuItem(title: String(format: L10n.text("panel.disconnect", fallback: "Disconnect %@"), ring.name),
                                   enabled: !transferActive, symbol: "eject") {
            if let id = ring.deviceID { disconnectDevice(id) } else { disconnect() }
        })
        return items
    }
}

private struct DeviceHeaderButton: View {
    let symbol: String
    let label: String
    var busy = false
    let action: () -> Void
    @Environment(\.snapshotRendering) private var snapshot
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if busy && !snapshot {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol).font(.system(size: 19))
                }
            }
            .frame(width: 32, height: 32)
            .background(Circle().fill(.primary.opacity(hovered && !busy ? 0.08 : 0)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovered ? .primary : .secondary)
        .onHover { hovered = $0 }
        .disabled(busy)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// The selected phone is the panel's title. Keep the route and battery on its secondary line.
private struct DeviceChip: View {
    let ring: DeviceRing
    let battery: RemoteBatteryStatus?
    let now: Date
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            DeviceIdentityView(
                name: ring.name,
                platform: ring.platform,
                connected: ring.state == .connected,
                showChevron: ring.state == .connected || ring.canRetry,
                detailStatus: ringStatusDetail(ring, now: now),
                shortStatus: ringStatusText(ring),
                battery: battery
            )
            if selected {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.accentColor)
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Device icon, name, connection status dot, route/detail, and battery row shared by the menu bar panel and Settings.
struct DeviceIdentityView: View {
    let name: String
    let platform: String?
    let connected: Bool
    var showChevron = false
    let detailStatus: String
    let shortStatus: String
    let battery: RemoteBatteryStatus?

    var body: some View {
        HStack(spacing: 12) {
            if platform == "macos" {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(connected ? Color.primary : .secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "smartphone")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(connected ? Color.primary : .secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(name)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                    if showChevron {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                HStack(spacing: 5) {
                    if connected {
                        Circle().fill(.green).frame(width: 6, height: 6)
                    }
                    ViewThatFits(in: .horizontal) {
                        Text(detailStatus)
                        Text(shortStatus)
                    }
                    if let battery {
                        if let network = networkLabel(battery), battery.network != "wifi" {
                            Text("· \(network)").accessibilityHidden(true)
                        }
                        HStack(spacing: 4) {
                            Image(systemName: battery.isCharging ? "battery.100.bolt" : "battery.\(min(100, max(0, (battery.level + 12) / 25 * 25)))")
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(battery.isCharging ? Color.green : battery.level <= 20 ? .red : .secondary)
                                .font(.system(size: 13))
                            Text("\(battery.level)%").monospacedDigit()
                        }
                        .padding(.leading, 5)
                        .fixedSize()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(batteryText(battery))
                    }
                }
                .lineLimit(1)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func batteryText(_ battery: RemoteBatteryStatus) -> String {
        let charge = String(format: battery.isCharging
            ? L10n.text("panel.battery.charging", fallback: "Battery %d%%, charging")
            : L10n.text("panel.battery", fallback: "Battery %d%%"), battery.level)
        guard let network = networkLabel(battery) else { return charge }
        return String(format: L10n.text("panel.battery.network", fallback: "%1$@, %2$@"), charge, network)
    }

    /// "Wi-Fi", "5G", "5G · 3/4".
    private func networkLabel(_ battery: RemoteBatteryStatus) -> String? {
        guard let network = battery.network else { return nil }
        let base: String
        switch network {
        case "wifi": base = L10n.text("panel.network.wifi", fallback: "Wi-Fi")
        case "ethernet": base = L10n.text("panel.network.ethernet", fallback: "Ethernet")
        case "vpn": base = L10n.text("panel.network.vpn", fallback: "VPN")
        case "cellular":
            base = battery.networkGeneration?.uppercased() ?? L10n.text("panel.network.cellular", fallback: "Mobile")
        default:
            base = L10n.text("panel.network.other", fallback: "Network")
        }
        guard network == "cellular", let bars = battery.signalBars else { return base }
        return String(format: L10n.text("panel.network.signal", fallback: "%1$@ · %2$d/4"), base, bars)
    }
}

// MARK: - Cards

private struct CardShell<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.s1))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.olv, lineWidth: 1))
    }
}

private struct CardText: View {
    let title: String
    let detail: String?
    var detailLines = 2
    var monospacedDigits = false
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(BrandFont.body(13, .semibold))
                .foregroundStyle(c.on)
                .lineLimit(1)
            if let detail, !detail.isEmpty {
                detailView(detail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func detailView(_ detail: String) -> some View {
        let base = Text(detail)
            .font(BrandFont.body(12))
            .foregroundStyle(c.on2)
            .lineLimit(detailLines)
            .fixedSize(horizontal: false, vertical: true)
        if monospacedDigits {
            base.monospacedDigit()
        } else {
            base
        }
    }
}

private struct WelcomeCard: View {
    let onContinue: () -> Void
    @Environment(\.brand) private var c

    var body: some View {
        CardShell {
            AuroraMark(size: 36)
            Text(L10n.text("welcome.title", fallback: "Welcome to Continoid"))
                .font(BrandFont.heading(17))
                .foregroundStyle(c.on)
            Text(L10n.text(
                "welcome.body",
                fallback: "Keep both devices on the same local network. Choose a device, compare the pairing code, and confirm it on both devices. Optional permissions are requested only when you use the related feature."
            ))
            .font(BrandFont.body(12))
            .foregroundStyle(c.on2)
            .fixedSize(horizontal: false, vertical: true)
            Button(action: onContinue) {
                Text(L10n.text("welcome.continue", fallback: "Get started")).frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(kind: .gradient, height: 36))
            .accessibilityHint(L10n.text("welcome.continue.hint", fallback: "Closes the welcome guide and starts device discovery"))
        }
    }
}

private struct SearchingCard: View {
    var rediscovering = false
    var onLookAgain: () -> Void = {}

    var body: some View {
        CardShell {
            HStack(spacing: 10) {
                IconTile(symbol: "dot.radiowaves.left.and.right", tint: .blue, size: 32, corner: 10)
                CardText(
                    title: L10n.text("panel.searching", fallback: "Looking for Android devices"),
                    detail: L10n.text("panel.searching.detail", fallback: "Keep both devices on the same Wi-Fi network.")
                )
            }
            Button(L10n.text("panel.lookAgain", fallback: "Look for devices again"), action: onLookAgain)
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                .disabled(rediscovering)
        }
    }
}

/// One quiet line with an action, on a purple tint (the design's "away" banner style).
private struct NoticeBanner: View {
    let symbol: String
    let text: String
    let button: String
    let action: () -> Void
    @Environment(\.brand) private var c

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(c.tpi)
            Text(text)
                .font(BrandFont.body(12))
                .foregroundStyle(c.on)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action)
                .buttonStyle(PillButtonStyle(kind: .neutral, height: 26))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.tp))
    }
}

func pairingStoreIssueText(_ issue: PairingStoreIssue) -> String {
    switch issue {
    case .keychainAccessDenied:
        L10n.text("pairingStore.keychain", fallback: "Continoid needs Keychain access one last time to move your pairing keys into a private file. After that, updates never ask. Devices stay disconnected until then.")
    case .fileUnreadable:
        L10n.text("pairingStore.file", fallback: "Continoid can't open its pairing file, so devices stay disconnected.")
    }
}

// MARK: - Live cards

private struct LiveCards: View {
    let model: PanelModel
    let actions: PanelActions
    @Environment(\.brandReduceMotion) private var reduce

    var body: some View {
        VStack(spacing: 8) {
            if let call = model.call {
                CallLiveCard(call: call, onAction: actions.callAction)
                    .id("call")
                    .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
            }
            ForEach(model.codes) { code in
                let mark = model.codeMarks[code.id]
                LiveCard(symbol: "key.fill", tint: .blue,
                         title: String(format: L10n.text("codes.card.title", fallback: "Code %@"), code.code),
                         detail: CodeCards.detail(code, mark: mark, now: model.now), detailLines: 3) {
                    Button(L10n.text("action.dismiss", fallback: "Dismiss")) { actions.dismissCode(code.id) }
                        .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                    // An older, replaced code can still be copied, but the newer one is the one to use.
                    Button(L10n.text("codes.copy", fallback: "Copy code")) { actions.copyCode(code.id) }
                        .buttonStyle(PillButtonStyle(kind: mark == .older ? .neutral : .tonal, height: 28))
                }
                .opacity(mark == .older ? 0.6 : 1)
                .id("code:\(code.id)")
                .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
            }
            if let state = model.codeModel {
                LiveCard(symbol: CodeModelPanelText.symbol(state).name, tint: CodeModelPanelText.symbol(state).tint,
                         title: CodeModelPanelText.title(state), detail: CodeModelPanelText.detail(state),
                         modelProgress: state.download.flatMap { $0.showsBar ? .some($0.state == .verifying ? nil : $0.fraction) : nil }) {
                    CodeModelPanelButtons(state: state, actions: actions.codeModel)
                }
                .accessibilityElement(children: .contain)
                .id("codeModel")
                .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
            }
            if let ringing = model.ringing {
                LiveCard(symbol: "location.fill", tint: .purple, title: ringingTitle(ringing),
                         detail: L10n.text("panel.find.detail", fallback: "Find device")) {
                    Button(L10n.text("action.stop", fallback: "Stop"), action: actions.stopFinding)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                }
                .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
            }
            if let link = model.receivedLink {
                LiveCard(symbol: "link", tint: .blue,
                         title: String(format: L10n.text("panel.link.title", fallback: "Link from %@"), model.connectedName ?? ""),
                         detail: link) {
                    Button(L10n.text("action.dismiss", fallback: "Dismiss"), action: actions.dismissLink)
                        .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                    Button(L10n.text("action.open", fallback: "Open"), action: actions.openLink)
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                }
                .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
            }
            if model.updateAll.showsPanelCard {
                UpdateAllPanelCard(display: model.updateAll, actions: actions.updateAll)
                    .id("updateAll")
                    .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
            }
            if model.showsUpdateCard {
                let visual = updateFlowSymbol(model.update)
                LiveCard(symbol: visual.symbol, tint: visual.tint,
                         title: UpdateFlowText.title(model.update, currentVersion: model.appVersion),
                         detail: UpdateFlowText.detail(model.update),
                         progress: model.update.isBusy ? .some(model.update.progress) : nil) {
                    UpdateFlowButtons(flow: model.update, actions: actions.update)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(UpdateFlowText.line(model.update, currentVersion: model.appVersion))
                .id("update")
                .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
            }
            ForEach(model.transfers) { transfer in
                if let folder = transfer.folder {
                    FolderLiveCard(transfer: transfer, folder: folder, now: model.now, expandedAtFirst: model.expandedTransfers.contains(transfer.id),
                                   showsCancelAll: transfer.id == model.transfers.first?.id && showsCancelAll(model.transfers), actions: actions)
                        .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
                } else {
                LiveCard(symbol: transfer.queued ? "clock" : transfer.active ? "arrow.up.arrow.down" : "exclamationmark.arrow.triangle.2.circlepath",
                         tint: transfer.active ? .green : .neutral,
                         title: transfer.name, detail: transferDetail(transfer)) {
                    if transfer.id == model.transfers.first?.id, showsCancelAll(model.transfers) {
                        Button(L10n.text("transfers.cancelAll", fallback: "Cancel All"), action: actions.cancelAllTransfers)
                            .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                    } else {
                        Button(L10n.text("panel.transfer.details", fallback: "Details"), action: actions.showTransfers)
                            .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                    }
                    if transfer.active {
                        Button(L10n.text("action.cancel", fallback: "Cancel")) { actions.cancelTransfer(transfer.id) }
                            .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
                    } else {
                        if let url = transfer.localURL {
                            Button(L10n.text("phonefiles.showInFinder", fallback: "Show in Finder")) { actions.showInFinder(url) }
                                .buttonStyle(PillButtonStyle(kind: transfer.retryable ? .neutral : .tonal, height: 28))
                        }
                        if transfer.retryable {
                            Button(L10n.text("action.retry", fallback: "Retry")) { actions.retryTransfer(transfer.id) }
                                .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                        }
                    }
                }
                .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, hasCards ? 12 : 0)
        .animation(BrandMotion.animation(BrandMotion.small, reduce: reduce), value: cardKeys)
    }

    private var hasCards: Bool { !cardKeys.isEmpty }

    private var cardKeys: [String] {
        var keys: [String] = []
        if model.call != nil { keys.append("call") }
        keys += model.codes.map { "code:\($0.id)" }
        if model.codeModel != nil { keys.append("codeModel") }
        if model.ringing != nil { keys.append("ringing") }
        if model.receivedLink != nil { keys.append("link") }
        if model.updateAll.showsPanelCard { keys.append("updateAll") }
        if model.showsUpdateCard { keys.append("update") }
        keys += model.transfers.map { "transfer:\($0.id)" }
        return keys
    }

    private func ringingTitle(_ ringing: RingingState) -> String {
        switch ringing {
        case let .mac(name): String(format: L10n.text("panel.find.mac", fallback: "%@ is ringing this Mac"), name)
        case let .phone(name): String(format: L10n.text("panel.find.phone", fallback: "Ringing %@"), name)
        }
    }
}

/// Keep phone modes next to their controls, even when other live cards or media are visible.
private struct PhoneQuietCards: View {
    let model: PanelModel
    let actions: PanelActions
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.brand) private var c

    var body: some View {
        let active = model.phoneQuietStates.filter(\.isActive)
        VStack(spacing: 8) {
            ForEach(active) { entry in
                if entry.dndActive {
                    row(symbol: "moon.fill", tint: .purple,
                        title: String(format: L10n.text("panel.dnd.title", fallback: "Do Not Disturb on %@"), entry.deviceName),
                        remaining: entry.state?.remainingSeconds(for: .dnd, now: model.now, monotonicNow: model.monotonicNow)) {
                        if entry.state?.dndAccess == true {
                            Button(L10n.text("action.turnOff", fallback: "Turn Off")) {
                                actions.setPhoneDnd(entry.deviceID, false, nil)
                            }
                        }
                    }
                }
                if let state = entry.state, state.isSilenced {
                    let vibrate = state.ringerMode == .vibrate
                    let title = vibrate
                        ? L10n.text("panel.silence.vibrateTitle", fallback: "%@ is on vibrate")
                        : L10n.text("panel.silence.silentTitle", fallback: "%@ is silenced")
                    row(symbol: vibrate ? "iphone.radiowaves.left.and.right" : "bell.slash.fill", tint: .blue,
                        title: String(format: title, entry.deviceName),
                        remaining: state.remainingSeconds(for: .silence, now: model.now, monotonicNow: model.monotonicNow)) {
                        if vibrate || state.dndAccess {
                            Button(state.silenceOffTitle) {
                                actions.setPhoneSilence(entry.deviceID, false, .silent, nil)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, active.isEmpty ? 0 : 10)
        .animation(BrandMotion.animation(BrandMotion.small, reduce: reduce), value: active.map(\.id))
    }

    private func row<Buttons: View>(symbol: String, tint: TileTint, title: String, remaining: Int?,
                                    @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 8) {
            IconTile(symbol: symbol, tint: tint, size: 28, corner: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(BrandFont.body(13, .semibold)).foregroundStyle(c.on).lineLimit(2)
                if let remaining {
                    Text(String(format: L10n.text("panel.quiet.endsIn", fallback: "Ends in %@"),
                                formatPhoneQuietRemaining(seconds: remaining)))
                        .font(BrandFont.body(12).monospacedDigit()).foregroundStyle(c.on2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons().buttonStyle(PillButtonStyle(kind: .tonal, height: 28)).fixedSize()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.s1))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.tb, lineWidth: 1))
    }
}

private struct CallLiveCard: View {
    let call: RemoteCallStatus
    let onAction: (RemoteCallAction) -> Void
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                IconTile(symbol: "phone.fill", tint: .green, size: 28, corner: 8)
                CardText(title: remoteCallStatusTitle(call.type),
                         detail: call.caller.isEmpty ? call.applicationName : call.caller,
                         detailLines: 2)
            }
            let rows = splitCallActionRows(call.actions, limit: CallControlsLimits.visibleControls)
            if rows.isEmpty {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Text(L10n.text("panel.call.usePhone", fallback: "Use the device to control this call."))
                        .font(BrandFont.body(12))
                        .foregroundStyle(c.on2)
                }
            } else {
                if rows.count == 1 && rows[0].count == 1 {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        CallPanelActionButton(action: rows[0][0], fillWidth: false, perform: onAction)
                    }
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 8) {
                                ForEach(row) { action in
                                    CallPanelActionButton(action: action, fillWidth: true, perform: onAction)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.s1))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.tb, lineWidth: 1))
    }
}

private struct CallPanelActionButton: View {
    let action: RemoteCallAction
    let fillWidth: Bool
    let perform: (RemoteCallAction) -> Void

    var body: some View {
        let button = Button {
            perform(action)
        } label: {
            Label {
                Text(action.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            } icon: {
                Image(systemName: callActionSymbol(for: action))
                    .font(.system(size: 11, weight: .semibold))
            }
            .frame(maxWidth: fillWidth ? .infinity : nil)
        }
        .buttonStyle(CallLivePillStyle(action: action))
        .disabled(!action.isEnabled)

        if let active = action.isActive {
            button.accessibilityValue(active ? L10n.text("action.on", fallback: "On") : L10n.text("action.off", fallback: "Off"))
        } else {
            button
        }
    }
}

private struct CallLivePillStyle: ButtonStyle {
    let action: RemoteCallAction
    @Environment(\.brand) private var c
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.brandReduceMotion) private var reduce

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BrandFont.body(12, .semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(background)
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
            .clipShape(Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduce ? BrandMotion.pressScale : 1)
            .opacity(isEnabled ? (configuration.isPressed && reduce ? 0.8 : 1) : 0.45)
            .animation(reduce ? nil : BrandMotion.small, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch action.role {
        case .answer: c.tgi
        case .decline, .hangUp: c.warn
        case .mute where action.isActive == true:
            c.isDark ? Color(hex: 0xFFB340) : Color(hex: 0xC2410C)
        case .speaker where action.isActive == true, .other where action.isActive == true:
            c.tbi
        case .hold where action.isActive == true:
            c.tpi
        default:
            c.on
        }
    }

    private var background: Color {
        switch action.role {
        case .answer: c.tg
        case .decline, .hangUp: c.warn.opacity(c.isDark ? 0.18 : 0.12)
        case .mute where action.isActive == true:
            Color.orange.opacity(c.isDark ? 0.24 : 0.18)
        case .speaker where action.isActive == true, .other where action.isActive == true:
            c.tb
        case .hold where action.isActive == true:
            c.tp
        default:
            c.s3
        }
    }

    private var border: Color {
        switch action.role {
        case .mute where action.isActive == true:
            Color.orange.opacity(0.45)
        case .speaker where action.isActive == true, .other where action.isActive == true:
            c.pri.opacity(0.45)
        case .hold where action.isActive == true:
            BrandPalette.auroraPurple.opacity(0.45)
        default:
            .clear
        }
    }
}

/// A folder's live card: "Photos → OnePlus 11 › Pictures/Trip", a bar by bytes, "37 of 124 files · 812 MB of
/// 2.3 GB · 12 MB/s · 2 min left", and a disclosure for the current file, failures and the last names.
private struct FolderLiveCard: View {
    let transfer: FileTransferRow
    let folder: FolderRowSummary
    let now: Date
    let expandedAtFirst: Bool
    let showsCancelAll: Bool
    let actions: PanelActions
    @State private var expanded: Bool?
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    private var isExpanded: Bool { expanded ?? expandedAtFirst }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                IconTile(symbol: symbol, tint: tint, size: 28, corner: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(FolderText.title(folder))
                        .font(BrandFont.body(13, .semibold))
                        .foregroundStyle(c.on)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    status
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { expanded = !isExpanded } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(c.on2)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.text("folders.details.toggle", fallback: "Show files"))
                .accessibilityLabel(L10n.text("folders.details.toggle", fallback: "Show files"))
                .accessibilityValue(isExpanded ? L10n.text("settings.more.open", fallback: "Expanded") : L10n.text("settings.more.closed", fallback: "Collapsed"))
            }
            if showsBar {
                UpdateProgressBar(progress: folder.progress.bytesTotal > 0 ? Double(folder.progress.bytesDone) / Double(folder.progress.bytesTotal) : (folder.hashing ?? 0))
                    .padding(.leading, 38)
            }
            if isExpanded {
                FolderExpandedDetails(progress: folder.progress, maxHeight: 110)
                    .padding(.leading, 38)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if showsCancelAll {
                    Button(L10n.text("transfers.cancelAll", fallback: "Cancel All"), action: actions.cancelAllTransfers)
                        .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                } else {
                    Button(L10n.text("panel.transfer.details", fallback: "Details"), action: actions.showTransfers)
                        .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                }
                if transfer.active {
                    Button(L10n.text("action.cancel", fallback: "Cancel")) { actions.cancelTransfer(transfer.id) }
                        .buttonStyle(PillButtonStyle(kind: .danger, height: 28))
                } else {
                    if let url = transfer.localURL, !folder.canSendAgain, !folder.canResume {
                        Button(L10n.text("phonefiles.showInFinder", fallback: "Show in Finder")) { actions.showInFinder(url) }
                            .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                    }
                    if folder.canSendAgain {
                        Button(L10n.text("folders.action.sendAgain", fallback: "Send Again")) { actions.retryTransfer(transfer.id) }
                            .buttonStyle(PillButtonStyle(kind: folder.canResume ? .neutral : .tonal, height: 28))
                    }
                    if folder.canResume {
                        Button(L10n.text("folders.action.resume", fallback: "Resume")) { actions.resumeTransfer(transfer.id) }
                            .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                    }
                }
            }
            .foregroundStyle(c.on2)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.s1))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.tb, lineWidth: 1))
    }

    @ViewBuilder private var status: some View {
        if snapshot || !folder.progress.phase.hasCountdown {
            statusText(now: snapshot ? now : Date())
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in statusText(now: context.date) }
        }
    }

    private func statusText(now: Date) -> some View {
        Text(FolderText.status(folder, now: now))
            .font(BrandFont.body(12).monospacedDigit())
            .foregroundStyle(c.on2)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var showsBar: Bool {
        switch folder.state {
        case .preparing: folder.hashing != nil
        case .running: folder.progress.phase == .sending || folder.progress.phase == .completing
        default: false
        }
    }

    private var symbol: String {
        switch folder.state {
        case .queued: "clock"
        case .done: "checkmark.circle"
        case .interrupted, .incomplete: "exclamationmark.arrow.triangle.2.circlepath"
        default: "folder"
        }
    }

    private var tint: TileTint {
        switch folder.state {
        case .interrupted, .incomplete: .neutral
        case .queued: .blue
        default: .green
        }
    }
}

extension FolderPhase {
    var hasCountdown: Bool {
        switch self {
        case .waiting, .asking: true
        default: false
        }
    }
}

private struct PhoneNowPlayingCard: View {
    let state: PhoneNowPlaying
    let deviceName: String?
    let actions: PanelActions
    @Environment(\.brand) private var c
    @State private var scrubbing = false
    @State private var position = 0.0

    var body: some View {
        CardShell {
            HStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(c.on2)
                Text(L10n.text("phoneMedia.title", fallback: "Playing on the device"))
                    .font(BrandFont.body(11, .semibold))
                    .foregroundStyle(c.on2)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                if let artwork = state.artwork, let image = NSImage(data: artwork) {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                }
                CardText(title: state.title, detail: detail, detailLines: 2)
            }
            if state.canSeek, state.durationMs > 0 {
                Slider(value: Binding(get: { scrubbing ? position : Double(min(state.positionMs, state.durationMs)) },
                                      set: {
                                          position = $0
                                          if !scrubbing { actions.phoneMediaSeek(Int($0)) }
                                      }),
                       in: 0...Double(state.durationMs), onEditingChanged: { editing in
                           if editing { position = Double(min(state.positionMs, state.durationMs)) }
                           if scrubbing && !editing { actions.phoneMediaSeek(Int(position)) }
                           scrubbing = editing
                       }) { Text(L10n.text("phoneMedia.seek", fallback: "Playback position")) }
                    .labelsHidden()
            }
            HStack(spacing: 8) {
                control("backward.fill", label: L10n.text("phoneMedia.previous", fallback: "Previous"), enabled: state.canPrevious) {
                    actions.phoneMediaCommand(.previous)
                }
                control(state.playing ? "pause.fill" : "play.fill",
                        label: state.playing
                            ? L10n.text("phoneMedia.pause", fallback: "Pause")
                            : L10n.text("phoneMedia.play", fallback: "Play"),
                        enabled: state.playing ? state.canPause : state.canPlay) {
                    actions.phoneMediaCommand(state.playing ? .pause : .play)
                }
                control("forward.fill", label: L10n.text("phoneMedia.next", fallback: "Next"), enabled: state.canNext) {
                    actions.phoneMediaCommand(.next)
                }
                Spacer(minLength: 0)
                if let deviceName, !deviceName.isEmpty {
                    Text(deviceName)
                        .font(BrandFont.body(11))
                        .foregroundStyle(c.on2)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLine)
    }

    private var detail: String {
        var parts: [String] = []
        if !state.artist.isEmpty { parts.append(state.artist) }
        if !state.album.isEmpty { parts.append(state.album) }
        let position = phoneMediaPositionText(state)
        if !position.isEmpty, state.playing { parts.append(position) }
        return parts.joined(separator: " · ")
    }

    private var accessibilityLine: String {
        [state.title, detail].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func control(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? c.on : c.on2)
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(c.s2))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct LiveCard<Buttons: View>: View {
    let symbol: String
    let tint: TileTint
    let title: String
    let detail: String?
    /// Outer nil: no bar. Inner nil: a step of unknown length.
    var progress: Double?? = nil
    /// The code model's bar (transform-only fill); same meaning as `progress`.
    var modelProgress: Double?? = nil
    var detailLines = 2
    var monospacedDigits = false
    @ViewBuilder let buttons: Buttons
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                IconTile(symbol: symbol, tint: tint, size: 28, corner: 8)
                CardText(title: title, detail: detail, detailLines: detailLines, monospacedDigits: monospacedDigits)
            }
            if let progress {
                UpdateProgressBar(progress: progress)
                    .padding(.leading, 38)
            }
            if let modelProgress {
                CodeModelProgressBar(fraction: modelProgress)
                    .padding(.leading, 38)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                buttons
            }
            .foregroundStyle(c.on2)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.s1))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.tb, lineWidth: 1))
    }
}

// MARK: - Stream

private struct StreamList: View {
    let rows: [StreamRow]
    let showPreviews: Bool
    let now: Date
    let hasLiveCards: Bool
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    static let headerHeight: CGFloat = 32
    static let rowHeight: CGFloat = 36

    var body: some View {
        if rows.isEmpty {
            if !hasLiveCards { empty }
        } else {
            BoundedScroll {
                ForEach(rows) { row in
                    switch row {
                    case let .header(section):
                        Text(ActivityText.section(section))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 19)
                            .padding(.top, 6)
                            .frame(height: Self.headerHeight)
                            .accessibilityAddTraits(.isHeader)
                    case let .item(item, section):
                        StreamRowView(item: item, section: section, showPreviews: showPreviews, now: now)
                            .padding(.horizontal, 8)
                            .transition(BrandMotion.arrival(reduce: reduce).animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce)))
                    }
                }
            }
            .frame(height: height, alignment: .top)
            .clipped()
            .animation(BrandMotion.animation(BrandMotion.small, reduce: reduce), value: rows.map(\.id))
        }
    }

    /// Fixed row heights make the height exact, so the panel never jumps while it lays out.
    private var height: CGFloat {
        let content = rows.reduce(CGFloat(0)) { total, row in
            if case .header = row { return total + Self.headerHeight }
            return total + Self.rowHeight
        }
        return min(content, StreamPanelView.maximumStreamHeight)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text("stream.empty.title", fallback: "No Recent Activity"))
                .font(BrandFont.body(13, .semibold))
                .foregroundStyle(c.on)
            Text(L10n.text("stream.empty.body", fallback: "Activity from your devices appears here for 7 days."))
                .font(BrandFont.body(12))
                .foregroundStyle(c.on2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }
}

/// Icon and tint for a stream item.
func activityVisual(_ kind: ActivityKind) -> (symbol: String, tint: TileTint) {
    switch kind {
    case .clipboardSent, .clipboardReceived: ("doc.on.clipboard", .blue)
    case .fileSent, .fileReceived: ("doc.text", .green)
    case .fileFailed: ("exclamationmark.circle", .neutral)
    case .linkSent, .linkReceived: ("link", .blue)
    case .notificationsShown: ("bell", .purple)
    case .callShown, .callStarted: ("phone", .green)
    case .pingSent, .pingReceived: ("wave.3.right", .blue)
    case .findMac, .findPhone: ("location", .blue)
    case .paired: ("laptopcomputer.and.iphone", .purple)
    case .clipOfferSent, .clipOfferReceived, .clipPasted: ("doc.on.clipboard", .blue)
    case .clipPasteFailed: ("exclamationmark.circle", .neutral)
    case .folderSent, .folderReceived: ("folder", .green)
    case .folderIncomplete: ("folder.badge.questionmark", .neutral)
    case .updateAutoDone, .updateAutoStartedBy: ("arrow.down.circle", .purple)
    case .updateAutoWaiting: ("hourglass", .neutral)
    case .updateAutoSkipped, .updateAutoFailed: ("exclamationmark.circle", .neutral)
    case .settingsSynced: ("arrow.triangle.2.circlepath", .neutral)
    }
}

/// Clipboard offers take their icon from what was copied.
func activityVisual(_ item: ActivityItem) -> (symbol: String, tint: TileTint) {
    guard item.kind.isClipOffer, item.kind != .clipPasteFailed else { return activityVisual(item.kind) }
    switch item.content {
    case "image": return ("photo", .blue)
    case "file": return ("doc", .green)
    default: return ("doc.on.clipboard", .blue)
    }
}

private struct StreamRowView: View {
    let item: ActivityItem
    let section: DaySection
    let showPreviews: Bool
    let now: Date

    var body: some View {
        let visual = activityVisual(item)
        let detail = ActivityText.detail(item, showPreviews: showPreviews)
        HStack(spacing: 10) {
            Image(systemName: visual.symbol)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(ActivityText.title(item, showPreviews: showPreviews))
                    .font(.system(size: 13))
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(ActivityText.time(item.at, now: now, section: section))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 11)
        .frame(height: StreamList.rowHeight)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Quick actions

private let phoneQuietDurations: [(key: String, fallback: String, seconds: Int)] = [
    ("quick.quiet.15m", "For 15 Minutes", 900),
    ("quick.quiet.30m", "For 30 Minutes", 1_800),
    ("quick.quiet.1h", "For 1 Hour", 3_600),
    ("quick.quiet.2h", "For 2 Hours", 7_200),
    ("quick.quiet.4h", "For 4 Hours", 14_400),
]

private let phoneSilenceOnDurations: [(key: String, fallback: String, seconds: Int)] = [
    ("quick.silence.15m", "Silence for 15 Minutes", 900),
    ("quick.silence.30m", "Silence for 30 Minutes", 1_800),
    ("quick.silence.1h", "Silence for 1 Hour", 3_600),
    ("quick.silence.2h", "Silence for 2 Hours", 7_200),
]

private let phoneSilenceShortDurations: [(key: String, fallback: String, seconds: Int)] = [
    ("quick.quiet.15m", "For 15 Minutes", 900),
    ("quick.quiet.30m", "For 30 Minutes", 1_800),
    ("quick.quiet.1h", "For 1 Hour", 3_600),
    ("quick.quiet.2h", "For 2 Hours", 7_200),
]

func dndMenuItems(for deviceID: String?, active: Bool, actions: PanelActions) -> [PopUpMenuItem] {
    var items: [PopUpMenuItem] = []
    if active {
        items.append(PopUpMenuItem(
            title: L10n.text("quick.dnd.off", fallback: "Turn Off Do Not Disturb"), symbol: "moon",
            action: { actions.setPhoneDnd(deviceID, false, nil) }
        ))
    } else {
        items.append(PopUpMenuItem(
            title: L10n.text("quick.dnd.onIndefinite", fallback: "Turn On (Until Turned Off)"), symbol: "moon.fill",
            action: { actions.setPhoneDnd(deviceID, true, nil) }
        ))
    }
    items.append(.separator)
    for preset in phoneQuietDurations {
        items.append(PopUpMenuItem(
            title: L10n.text(preset.key, fallback: preset.fallback), symbol: "clock",
            action: { actions.setPhoneDnd(deviceID, true, preset.seconds) }
        ))
    }
    return items
}

func silenceMenuItems(for deviceID: String?, state: PhoneQuietState?, actions: PanelActions) -> [PopUpMenuItem] {
    if let state, state.isSilenced {
        var items: [PopUpMenuItem] = [
            PopUpMenuItem(
                title: state.silenceOffTitle, symbol: "bell",
                action: { actions.setPhoneSilence(deviceID, false, .silent, nil) }
            ),
            .separator,
        ]
        for preset in phoneSilenceOnDurations {
            items.append(PopUpMenuItem(
                title: L10n.text(preset.key, fallback: preset.fallback), symbol: "clock",
                action: { actions.setPhoneSilence(deviceID, true, .silent, preset.seconds) }
            ))
        }
        return items
    }
    var items: [PopUpMenuItem] = [
        PopUpMenuItem(
            title: L10n.text("quick.silence.onIndefinite", fallback: "Silence Device (Until Turned Off)"), symbol: "bell.slash",
            action: { actions.setPhoneSilence(deviceID, true, .silent, nil) }
        ),
    ]
    for preset in phoneSilenceShortDurations {
        items.append(PopUpMenuItem(
            title: L10n.text(preset.key, fallback: preset.fallback), symbol: "clock",
            action: { actions.setPhoneSilence(deviceID, true, .silent, preset.seconds) }
        ))
    }
    items.append(.separator)
    var vibrateItems: [PopUpMenuItem] = [
        PopUpMenuItem(
            title: L10n.text("quick.silence.vibrateIndefinite", fallback: "Until Turned Off"), symbol: "infinity",
            action: { actions.setPhoneSilence(deviceID, true, .vibrate, nil) }
        ),
    ]
    for preset in phoneSilenceShortDurations {
        vibrateItems.append(PopUpMenuItem(
            title: L10n.text(preset.key, fallback: preset.fallback), symbol: "clock",
            action: { actions.setPhoneSilence(deviceID, true, .vibrate, preset.seconds) }
        ))
    }
    items.append(PopUpMenuItem(
        title: L10n.text("quick.silence.vibrateOnly", fallback: "Vibrate Only"), symbol: "iphone.radiowaves.left.and.right",
        submenu: vibrateItems,
        action: {}
    ))
    return items
}

// MARK: - Send bar

/// The main action: send what is on the clipboard, or drop a file on the bar.
private struct SendBar: View {
    let model: PanelModel
    let actions: PanelActions
    @State private var targeted = false
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(line)
                    .font(.system(size: 13))
                    .foregroundStyle(model.clipboardLine == nil || model.clipboardHidden ? Color.secondary : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: actions.openClipboardHistory) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 14))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .panelHover()
            .help(L10n.text("clipboardHistory.open", fallback: "Clipboard history"))
            .accessibilityLabel(L10n.text("clipboardHistory.open", fallback: "Clipboard history"))
            Button(L10n.text("action.send", fallback: "Send"), action: actions.sendClipboard)
                .modifier(PanelDialogButton(prominent: true))
                .controlSize(.regular)
                .disabled(!canSendClipboard)
                .help(model.helpWithShortcut(L10n.text("send.help", fallback: "Send the clipboard"), for: .clipboard) ?? "")
                .accessibilityLabel(L10n.text("send.label", fallback: "Send clipboard"))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(shape.fill(targeted ? Color.accentColor.opacity(0.14) : c.s1))
        .overlay(shape.strokeBorder(targeted ? Color.accentColor : .clear, lineWidth: 2))
        .modifier(FileDrop(enabled: !snapshot) { urls in
            guard canDrop, !urls.isEmpty else { return false }
            return actions.dropFiles(urls)
        } targeted: { targeted = $0 && canDrop })
    }

    private var canSendClipboard: Bool { model.isConnected && model.available.contains(.clipboard) && model.clipboardLine != nil }
    private var canDrop: Bool { model.isConnected && model.available.contains(.files) }

    private var label: String {
        if let status = model.status { return status }
        guard let name = model.connectedName else {
            return model.rings.contains(where: \.trusted)
                ? L10n.text("send.connect", fallback: "Connect a device to send")
                : L10n.text("send.pair", fallback: "Pair a device to send")
        }
        if !model.available.contains(.clipboard) && !model.available.contains(.files) {
            return String(format: L10n.text("send.off", fallback: "Sending is off for %@"), name)
        }
        if model.autoClipboard {
            return L10n.text("send.hint.autoOnly", fallback: "Copies send automatically")
        }
        return model.available.contains(.files)
            ? L10n.text("panel.clipboard.drop", fallback: "Clipboard · Drop files here")
            : L10n.text("send.hint.clipboard", fallback: "Clipboard")
    }

    private var line: String {
        if model.clipboardHidden { return L10n.text("send.hidden", fallback: "Hidden (password)") }
        return model.clipboardLine ?? L10n.text("send.empty", fallback: "Nothing copied yet")
    }
}

/// Accepts dropped files; left out while ImageRenderer draws (it cannot draw drop targets).
private struct FileDrop: ViewModifier {
    let enabled: Bool
    let perform: ([URL]) -> Bool
    let targeted: (Bool) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.dropDestination(for: URL.self) { urls, _ in perform(urls) } isTargeted: { targeted($0) }
        } else {
            content
        }
    }
}

// MARK: - Live panel

/// Builds the panel from the running app's objects.
struct ContinoidPanel: View {
    @ObservedObject var discovery: BonjourDiscovery
    @ObservedObject var pairing: PairingCoordinator
    @ObservedObject var settings: ContinoidSettings
    @ObservedObject var activity: ActivityLog
    @ObservedObject var quickActions: QuickActions
    @ObservedObject var media: MediaController
    @ObservedObject var updater: AppUpdater
    @ObservedObject var codeModel: CodeModelStore
    @ObservedObject var setupCenter = SetupCenter.shared
    @ObservedObject var updateAll = UpdateAllCoordinator.shared
    @ObservedObject var browserTab: BrowserTabReader
    @ObservedObject var camera: PhoneCamera
    @ObservedObject var phoneScreen: PhoneScreen
    @ObservedObject var phoneMedia: PhoneMediaRemote
    @ObservedObject var shortcuts: ShortcutSettings
    @ObservedObject var presentation: MenuBarPanelPresentation
    let onOpenSettings: () -> Void
    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(discovery: BonjourDiscovery, pairing: PairingCoordinator, settings: ContinoidSettings, updater: AppUpdater,
         presentation: MenuBarPanelPresentation, onOpenSettings: @escaping () -> Void) {
        self.updater = updater
        self.discovery = discovery
        self.pairing = pairing
        self.settings = settings
        activity = pairing.activity
        quickActions = pairing.quickActions
        media = pairing.mediaController
        codeModel = pairing.codeModel
        browserTab = pairing.browserTab
        camera = pairing.camera
        phoneScreen = pairing.phoneScreen
        phoneMedia = pairing.phoneMedia
        shortcuts = pairing.shortcuts
        self.presentation = presentation
        self.onOpenSettings = onOpenSettings
    }

    private func selectPhoneMedia() {
        if case let .connected(id, name) = pairing.state, pairing.phoneMediaAvailable(for: id) {
            phoneMedia.select(deviceID: id, name: name)
        } else {
            phoneMedia.select(deviceID: nil, name: nil)
        }
    }

    var body: some View {
        MenuBarPanelSurface {
            BrandRoot(reduceMotion: settings.reduceMotion) {
                StreamPanelView(model: model, actions: actions)
            }
        }
        .onChange(of: presentation.isPresented) { presented in
            if presented {
                now = Date()
                codeModel.refreshSystemAvailability()
            }
        }
        .onAppear { selectPhoneMedia() }
        .onChange(of: pairing.state) { _ in selectPhoneMedia() }
        .onReceive(presentation.isPresented ? ticker.eraseToAnyPublisher() : Empty<Date, Never>().eraseToAnyPublisher()) { date in
            presentation.refreshClipboard()
            // A copied code counts down "Clears in 42 s" and a code's age ("40 s ago") moves while its card is up;
            // otherwise once a minute is enough. Only when a line would change, never per frame.
            let codesMoved = pairing.liveCodeCards.contains { card in
                card.copiedLine(now: date) != card.copiedLine(now: now)
                    || codeRelativeTime(card.postedAt, now: date) != codeRelativeTime(card.postedAt, now: now)
            }
            let hasQuietTimers = pairing.phoneQuietStates.values.contains(where: \.hasActiveTimer)
            if codesMoved || hasQuietTimers || Calendar.current.component(.minute, from: date) != Calendar.current.component(.minute, from: now) { now = date }
        }
    }

    private var model: PanelModel {        var model = PanelModel()
        model.onboardingDone = settings.hasCompletedOnboarding
        model.showsSetupReview = setupCenter.showsReviewBanner
        model.state = pairing.state
        model.pairingFlow = pairing.pairingFlow
        model.pairingArmedSeconds = pairing.armedRemainingSeconds
        model.pairingRequest = pairing.pairingRequest
        model.rings = deviceRings(trusted: pairing.trustedDevices, peers: discovery.peers + pairing.tailnetPeers, connected: pairing.connectedPhones,
                                  pairing: pairing.pairingFlow, reconnecting: pairing.reconnectStates)
        model.rediscovering = pairing.isRediscovering
        model.battery = pairing.isFeatureAvailable(.battery) ? pairing.remoteBattery : nil
        model.batteries = Dictionary(pairing.connectedPhones.compactMap { phone in
            pairing.isFeatureAvailable(.battery, for: phone.id) ? phone.state.battery.map { (phone.id, $0) } : nil
        }, uniquingKeysWith: { $1 })
        if case let .connected(deviceID, _) = pairing.state { model.targetDeviceID = deviceID }
        model.transfers = liveTransfers(pairing.fileTransfers)
        model.hasTransferHistory = !pairing.fileTransfers.isEmpty
        if let target = model.targetDeviceID, pairing.textMessagesAvailable(for: target) {
            model.messagesUnread = pairing.textMessages.unreadCount(target)
        }
        model.callsAvailable = model.targetDeviceID.map { pairing.canPlaceCalls(for: $0) } ?? false
        model.fileTransferActive = pairing.fileTransferActive
        if case let .connected(deviceID, _) = pairing.state {
            model.autoClipboard = pairing.isFeatureAvailable(.clipboard) && settings.isAutoClipboardEnabled(for: deviceID)
        }
        model.receivedLink = quickActions.receivedLink
        if case let .connected(_, name) = pairing.state {
            if pairing.macRinging { model.ringing = .mac(name) } else if pairing.androidRinging { model.ringing = .phone(name) }
        }
        model.call = pairing.remoteCall
        model.codes = Array(pairing.liveCodeCards.prefix(CodeCards.maximumLive))
        model.codeMarks = pairing.liveCodeMarks
        model.codeModel = CodeModelPanelState.shown(download: codeModel.download, finished: codeModel.justFinished)
        model.rows = streamRows(activity.items, now: now)
        model.showPreviews = settings.showActivityPreviews
        model.now = now
        model.monotonicNow = ProcessInfo.processInfo.systemUptime
        model.available = Set(ContinoidFeature.allCases.filter { pairing.isFeatureAvailable($0) })
        model.clipboardLine = presentation.clipboard.line
        model.clipboardHidden = presentation.clipboard.hidden
        let fileStatus: String? = pairing.fileTransferActive ? nil : pairing.fileTransferStatus
        let clipboardStatuses: [String?] = [pairing.clipboardStatus, fileStatus]
        model.status = clipboardStatuses.lazy.compactMap { $0 }.first.map(StatusText.localized)
        model.rediscoverStatus = pairing.rediscoverStatus.map(StatusText.localized)
        let actionStatuses: [String?] = [pairing.quietStatus, pairing.lockStatus, pairing.callStatus, pairing.pingStatus,
                                         quickActions.status, camera.status, phoneScreen.status]
        model.actionStatus = actionStatuses.lazy.compactMap { $0 }.first.map(StatusText.localized)
        if pairing.isFeatureAvailable(.notifications) && !pairing.notificationsAuthorized {
            model.notificationPrompt = pairing.notificationPermissionDetermined ? .openSettings : .request
        }
        model.mediaPlayer = media.player
        model.mediaChoices = media.choices
        model.mediaDetail = media.snapshot.detail
        model.callMediaEnabled = settings.globalFeatures[.callQuiet] == true
        model.callMediaManual = pairing.callMedia.manualActive
        model.phoneNowPlaying = phoneMedia.state
        model.phoneMediaName = phoneMedia.deviceName
        model.browserName = browserTab.browser?.name
        if case let .connected(deviceID, name) = pairing.state, pairing.cameraAvailable(for: deviceID) { model.cameraPhone = name }
        model.screenPhones = Set(pairing.connectedPhones.map(\.id).filter { pairing.screenAvailable(for: $0) })
        model.phoneNotificationsAvailability = Set(pairing.connectedPhones.map(\.id).filter { pairing.phoneNotificationsAvailable(for: $0) })
        if case let .connected(deviceID, name) = pairing.state, model.screenPhones.contains(deviceID) { model.screenPhone = name }
        model.phoneQuietAvailability = Dictionary(uniqueKeysWithValues: pairing.connectedPhones.compactMap { phone in
            pairing.phoneQuietAvailability(for: phone.id).map { (phone.id, $0) }
        })
        model.phoneQuietStates = pairing.connectedPhones.compactMap { phone in
            let state = pairing.phoneQuietStates[phone.id] ?? phone.state.quietState
            guard state != nil || phone.state.sharedDndActive else { return nil }
            return PhoneQuietDisplay(deviceID: phone.id, deviceName: phone.name, state: state,
                                     sharedDndActive: phone.state.sharedDndActive)
        }
        model.update = updater.flow
        model.updateAll = updateAll.display(now: now)
        model.appVersion = updater.shortVersion
        model.pairingStoreIssue = pairing.pairingStoreIssue
        model.shortcutKeys = shortcuts.keys
        model.shortcutShift = shortcuts.useShift
        return model
    }

    private var actions: PanelActions {
        var actions = PanelActions()
        actions.openSettings = onOpenSettings
        actions.quit = { NSApplication.shared.terminate(nil) }
        // Get started on the first-run card opens setup (SetupWindow.swift), which completes it.
        actions.completeOnboarding = { setupCenter.startSetup() }
        actions.openSetupReview = { setupCenter.openReviewBanner() }
        actions.dismissSetupReview = { setupCenter.dismissReviewBanner() }
        actions.connect = { ring in
            guard let host = ring.peer?.host, let port = ring.peer?.port else { return }
            pairing.pair(host: host, port: port, peerName: ring.name, deviceIDHint: ring.peer?.deviceIDHint,
                         addresses: ring.peer?.addresses ?? [])
        }
        actions.disconnect = { pairing.dismiss() }
        actions.disconnectDevice = { pairing.disconnect(deviceID: $0) }
        actions.selectDevice = { pairing.selectDevice($0) }
        actions.confirm = { pairing.confirm(token: $0) }
        actions.reject = { pairing.reject(token: $0) }
        actions.cancel = { pairing.cancel() }
        actions.retryPairing = { pairing.retryPairing() }
        actions.panelPairing = presentation.isPresented ? pairing : nil
        actions.showLocalPairing = { LocalPairingWindow.show(pairing: pairing) }
        actions.allowPairing = { pairing.armPairing() }
        actions.stopAllowingPairing = { pairing.disarmPairing() }
        actions.dismissPairingRequest = { pairing.dismissPairingRequest() }
        actions.openLocalNetworkSettings = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                NSWorkspace.shared.open(url)
            }
        }
        actions.sendClipboard = { pairing.sendClipboard() }
        actions.openClipboardHistory = { ClipboardHistoryWindowController.show(pairing: pairing) }
        actions.dropFiles = { pairing.sendDroppedFiles($0) }
        actions.chooseFile = { SendSheetController.show(pairing: pairing) }
        actions.openDropWindow = { pairing.showFileDropWindow() }
        actions.showTransfers = { pairing.showFileTransferWindow() }
        actions.sendLink = { quickActions.sendClipboardLink() }
        // macOS asks for Automation to the browser on first use; the Permissions explainer comes first.
        actions.sendBrowserTab = { setupCenter.explainThen(.browserAutomation) { pairing.sendBrowserTab() } }
        actions.takePhoto = { pairing.takePhoto() }
        actions.showPhoneScreen = { pairing.showPhoneScreen(with: $0) }
        actions.lockAndroid = { pairing.lockAndroid() }
        actions.call = {
            if pairing.callsWindowUseful {
                CallsWindowController.show(pairing: pairing, phoneID: model.targetDeviceID)
            } else {
                pairing.sendCallFromClipboard()
            }
        }
        actions.ping = { pairing.sendPing() }
        actions.find = { pairing.findAndroid() }
        actions.stopFinding = { pairing.stopFinding() }
        actions.showPhoneQuietInstructions = { pairing.showPhoneQuietInstructions($0) }
        actions.setPhoneDnd = { deviceID, active, durationSeconds in
            pairing.setPhoneDnd(active: active, durationSeconds: durationSeconds, for: deviceID)
        }
        actions.setPhoneSilence = { deviceID, active, mode, durationSeconds in
            pairing.setPhoneSilence(active: active, mode: mode, durationSeconds: durationSeconds, for: deviceID)
        }
        actions.setPlayer = { media.player = $0 }
        actions.phoneMediaCommand = { phoneMedia.send($0) }
        actions.phoneMediaSeek = { phoneMedia.sendSeek($0) }
        actions.refreshMedia = { media.refresh() }
        actions.setManualCall = { pairing.callMedia.setManualCall($0) }
        actions.openLink = { quickActions.openLink() }
        actions.dismissLink = { quickActions.dismissLink() }
        actions.cancelTransfer = { pairing.cancelFileTransfer(id: $0) }
        actions.cancelAllTransfers = { pairing.cancelFileTransfer() }
        actions.retryTransfer = { pairing.retryFileTransfer(id: $0) }
        actions.resumeTransfer = { pairing.resumeFolderTransfer(id: $0) }
        actions.callAction = { pairing.performRemoteCallAction($0) }
        actions.copyCode = { _ = pairing.copyCode(reference: $0) }
        actions.dismissCode = { pairing.dismissLiveCode($0) }
        actions.codeModel = CodeModelPanelActions(
            pause: { codeModel.pause() }, resume: { codeModel.resume() }, cancel: { codeModel.cancel() },
            retry: { codeModel.retry() }, dismiss: { codeModel.dismissFinished() }
        )
        actions.enableNotifications = { pairing.enableNotifications() }
        actions.retryDevice = { pairing.retryNow(deviceID: $0) }
        actions.lookForDevices = { pairing.lookForDevices() }
        actions.update = updater.flowActions
        actions.updateAll = updateAll.actions
        actions.retryPairingStore = { pairing.retryPairingStore() }
        actions.openPhoneFiles = {
            MenuBarHost.closePanel()
            PhoneFilesWindowController.show(pairing: pairing, phoneID: $0)
        }
        actions.openTransferHistory = {
            MenuBarHost.closePanel()
            TransferHistoryWindowController.show(pairing: pairing)
        }
        actions.openMessages = {
            MenuBarHost.closePanel()
            MessagesWindowController.show(pairing: pairing, phoneID: model.targetDeviceID)
        }
        actions.openCalls = {
            MenuBarHost.closePanel()
            CallsWindowController.show(pairing: pairing, phoneID: model.targetDeviceID)
        }
        actions.openTray = {
            MenuBarHost.closePanel()
            TrayController.show(pairing: pairing)
        }
        actions.dropFilesOnDevice = { pairing.sendDroppedFiles($0, to: $1) }
        actions.showInFinder = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        return actions
    }
}

/// What the send bar shows: the first line of the clipboard, never stored.
struct PasteboardPreview: Equatable {
    var changeCount = -1
    var line: String?
    var hidden = false

    @MainActor static func current(previous: PasteboardPreview? = nil) -> PasteboardPreview {
        let pasteboard = AppPasteboard.current
        if let previous, previous.changeCount == pasteboard.changeCount { return previous }
        // A clipboard offer from the phone: describe it; reading it would fetch it.
        if ClipboardOwnWrite.matches(pasteboard.changeCount) {
            return PasteboardPreview(changeCount: pasteboard.changeCount, line: ClipboardOwnWrite.description(), hidden: false)
        }
        let types = (pasteboard.types ?? []).map(\.rawValue)
        if clipboardTypesAreSecret(types) {
            return PasteboardPreview(changeCount: pasteboard.changeCount, line: "", hidden: true)
        }
        if types.contains(NSPasteboard.PasteboardType.fileURL.rawValue) {
            let names = (pasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:))?.lastPathComponent }
            if names.count > 1 {
                let line = String.localizedStringWithFormat(L10n.text("send.own.files", fallback: "%d files"), names.count)
                return PasteboardPreview(changeCount: pasteboard.changeCount, line: line, hidden: false)
            }
            if let name = names.first {
                return PasteboardPreview(changeCount: pasteboard.changeCount, line: ActivityHistory.preview(name), hidden: false)
            }
        }
        let text = pasteboard.string(forType: .string).map { String($0.prefix(2_000)) }
        if text == nil, ClipboardContentReader.imageTypes.contains(where: { types.contains($0.type.rawValue) }) {
            return PasteboardPreview(changeCount: pasteboard.changeCount, line: L10n.text("send.own.image", fallback: "Image"), hidden: false)
        }
        return PasteboardPreview(changeCount: pasteboard.changeCount, line: ActivityHistory.preview(text), hidden: false)
    }
}

private struct DeviceStatusLine: View {
    let text: String
    let spinning: Bool
    @Environment(\.brand) private var c

    var body: some View {
        HStack(spacing: 6) {
            if spinning {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(c.on2)
            }
            Text(text)
                .font(BrandFont.body(11.5))
                .foregroundStyle(c.on2)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ActionStatusLine: View {
    let text: String
    @Environment(\.brand) private var c

    var body: some View {
        Text(text)
            .font(BrandFont.body(11.5))
            .foregroundStyle(c.on2)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    @ViewBuilder func macFocusEffectDisabled() -> some View {
        if #available(macOS 14.0, *) {
            self.focusEffectDisabled()
        } else {
            self
        }
    }
}
