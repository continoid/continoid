import AppKit
import Combine
import SwiftUI

/*
 * The Settings window (direction A, 26 Nov 2026): a sidebar with search and six groups (SettingsGroup), and the
 * chosen group's feature cards on the right (SettingsGroupViews.swift). The cards draw from a plain
 * `SettingsModel`, so screenshots render them from sample state.
 */

/// The panes Settings had before the six groups. They stay as ids: deep links, notifications (their raw value is in
/// the notification's userInfo), setup's More options and the test hooks name them. Each maps to a group and the
/// card it scrolls to (SettingsCards.swift).
enum SettingsPane: String, CaseIterable, Identifiable {
    case thisMac, devices, clipboard, notifications, messages, calls, files, media, remoteControl, privacy, updates, general, about
    /// Were Privacy sub-pages; now cards in Privacy.
    case permissions, reset
    /// Was a Devices sub-page; now a card in Devices.
    case away
    /// The card at the end of App, while the version in About has been clicked five times (DeveloperMenu.swift).
    case developer

    var id: String { rawValue }

    /// The pane's name: setup's More options heading.
    var title: String {
        switch self {
        case .thisMac: L10n.text("settings.thisMac", fallback: "This Mac")
        case .devices: L10n.text("settings.devicesPermissions", fallback: "Devices and permissions")
        case .clipboard: L10n.text("settings.clipboard", fallback: "Clipboard")
        case .notifications: L10n.text("settings.notifications", fallback: "Notifications")
        case .messages: L10n.text("sms.title", fallback: "Text messages")
        case .calls: L10n.text("settings.calls", fallback: "Calls")
        case .files: L10n.text("settings.files", fallback: "Files")
        case .media: L10n.text("settings.mediaActions", fallback: "Media and quick actions")
        case .remoteControl: L10n.text("settings.remoteControl", fallback: "Remote control")
        case .privacy: L10n.text("settings.privacy", fallback: "Privacy")
        case .updates: L10n.text("settings.updates", fallback: "Updates")
        case .general: L10n.text("settings.general", fallback: "General")
        case .about: L10n.text("settings.about", fallback: "About")
        case .permissions: L10n.setup("permissions.title", fallback: "Permissions")
        case .reset: L10n.setup("reset.title", fallback: "Reset Continoid on this device")
        case .away: "Tailscale"
        case .developer: L10n.text("settings.developer", fallback: "Developer and experimental")
        }
    }
}

/// A link to an old pane: the card to show. `token` makes the same link scroll again.
struct SettingsCardRequest: Equatable {
    let card: SettingsCardID
    var token = UUID()
}

struct SettingsModel {
    var deviceName = "Mac"
    var state: PairingState = .idle
    /// The pairing in progress only.
    var pairingFlow: PairingState = .idle
    var pairingRequest: PairingRequest?
    var pairingArmedSeconds = 0
    /// Connected phones; more than one shows as a count.
    var connectedCount = 0
    var trustedDevices: [TrustedDeviceInfo] = []
    /// Devices that get nothing here (a server, or paired over the tailnet and not trusted yet).
    var restrictedDevices: Set<String> = []
    var rings: [DeviceRing] = []
    /// Connected phones that can run the speed test (they advertise files_fast_draft1).
    var speedPhones: [SpeedPhone] = []
    /// The hidden Developer and experimental pane is on (DeveloperMenu.swift); never synced.
    var developerMenu = false
    /// Developer pane: how files travel to each connected phone.
    var transferPaths: [TransferPathRow] = []
    var globalFeatures: [ContinoidFeature: Bool] = [:]
    var deviceFeatures: [String: [ContinoidFeature: Bool]] = [:]
    var remoteFeatures: [ContinoidFeature: Bool] = [:]
    /// Each connected phone's own feature state.
    var phoneFeatures: [String: [ContinoidFeature: Bool]] = [:]
    var autoClipboard = true
    var autoClipboardDevices: [String: Bool] = [:]
    var clipboardFiles = true
    var clipboardEagerLimit: ClipboardEagerLimit = .default
    /// Clipboard > Keep clipboard history: this Mac only, never synced (ClipboardHistory.swift).
    var clipboardHistory = false
    /// Clipboard > Send screenshots automatically: this Mac only, never synced (ScreenshotAutoSync.swift).
    var autoScreenshotSync = false
    /// Media > Use the media keys for the phone: this Mac only, never synced (PhoneMediaRemote.swift).
    var phoneMediaKeys = false
    /// Clipboard > Let Continoid handle copy and paste (HandoffTakeover.swift) and what Handoff is now.
    var handoff = HandoffDisplay()
    var folderIncludeHidden = false
    var folderIncludeSystem = false
    var folderReceiveMode: MacFolderReceiveMode = .fixed
    var folderConflictPolicy: MacFolderConflictPolicy = .ask
    var tagReceivedFiles = false
    var autoResumeFiles = true
    var launchAtLogin = false
    var loginItemNeedsApproval = false
    var loginItemMessage: String?
    var receiveFolderPath = ""
    var notificationsAuthorized = true
    var notificationPermissionDetermined = true
    var shareActivityStatus = true
    var historyEnabled = false
    var history: [NotificationHistoryItem] = []
    /// Notifications > Codes from messages.
    var codesEnabled = false
    var codesAutoCopy = false
    /// Also read codes in email (on until chosen).
    var codesEmail = true
    var codesFloat: CodeFloatSetting = .default
    var localAgentCodeOptions = LocalAgentCodeOptions()
    var localAgentCodesUnavailable = false


    /// On this Mac: the model's download and state.
    var codeModel = CodeModelDisplay()
    var codeAccess: CodeAccessDisplay = .noPhone
    var codeLinkStatus: String?
    var codeAccessMessage: String? {
        guard codesEnabled, codeAccess != .status(.allowed) else { return nil }
        return codeLinkStatus ?? codeAccess.issue
    }
    var shortcutKeys: [ShortcutAction: String] = [:]
    var shortcutShift = false
    var shortcutError: String?
    var mediaPlayer: MediaPlayer = .off
    var mediaChoices: [MediaPlayer] = MediaPlayer.fixed
    var pauseForCalls = false
    var callMediaMode: CallMediaMode = .pauseThenMute
    var callMediaRestoration: CallMediaRestoration = .restoreAndResume
    var callMediaStatuses: [String: String] = [:]
    var callMediaRecovery: [CallMediaRecoveryItem] = []
    var callMediaCanRestoreSound = false
    var ringForCalls = true
    var otherAppCallPolicy: MacOtherAppCallPolicy = .ask
    var logging = LoggingPolicy()
    var mediaDetail = ""
    var showPreviews = true
    var reduceMotion = false
    var panelMoves = true
    /// General > Show icon in the menu bar.
    var menuBarIconHidden = false
    /// Privacy > Unlock to reveal, and Notifications > Mute phone notifications.
    var revealAuth: RevealAuthPolicy = .never
    var notificationQuiet: NotificationQuietDuration = .off
    /// "Quiet until 14:30", shown under the quiet row while it is on.
    var notificationQuietSummary: String?
    var activityCount = 0
    var channel: UpdateChannel = .stable
    var automaticallyChecks = false
    var lastCheck: Date?
    var updatesAvailable = false
    var canCheckForUpdates = false
    var updateFlow: UpdateFlow = .idle
    var updateDeferral: UpdateDeferral?
    /// Update all: this Mac and its connected phones; and whether phones may start this Mac's update.
    var updateAll = UpdateAllDisplay()
    var remoteStartUpdates = true
    /// Update all devices automatically: the switch and its status lines.
    var autoUpdate = AutoUpdateDisplay()
    var shortVersion = "Development"
    var versionDescription = "Development"
    var phoneLinkStatus: String?
    /// "Look for devices again": running, and its feedback line.
    var rediscovering = false
    var rediscoverStatus: String?
    var now = Date()
    /// Remote control: the running session, Accessibility, and the private session log.
    var remoteSession: RemoteInputHost.ActiveSession?
    var accessibilityTrusted = false
    var remoteAudit: [RemoteControlAuditEntry] = []
    /// Permissions and Reset (SetupCenter).
    var setup = SetupSettingsModel()
    /// Media and actions > Mac actions: what phones may run, the Shortcuts on this Mac (nil until
    /// read), and the private action log.
    var macActions = MacActionsConfig()
    var availableShortcuts: [String]?
    var macActionsAudit: [MacActionAuditEntry] = []
    /// Media and actions > Open links from phones right away.
    var openLinksRightAway = true
    /// Media and actions > Browsers (BrowserSupport.swift).
    var browserSupport = BrowserSupportDisplay()
    /// Devices > [phone] > Connection health.
    var health: [String: ConnectionHealthSnapshot] = [:]
    /// Each connected phone's battery, by device id.
    var batteries: [String: RemoteBatteryStatus] = [:]
    /// Battery alerts for each phone; a missing phone uses the defaults.
    var batteryAlerts: [String: BatteryAlertThresholds] = [:]
    /// Notifications > Focus.
    var focusSync = FocusSyncSettings()
    /// Files > Copy photos from the phone camera to the clipboard.
    var cameraCopyToClipboard = false
    /// Remote control > This Mac's screen (screen_control_draft1): what each device gets now, Off when missing.
    var screenGrants: [String: MacScreenGrantMode] = [:]
    /// Each device's own choice; a missing device is on Default (it follows Unattended access).
    var screenGrantChoices: [String: MacScreenGrantMode] = [:]
    /// Unattended access: devices on Default see this Mac without asking when enabled.
    var screenUnattended = MacScreenGrants.unattendedDefault
    var screenDisplays: [ScreenDisplayChoice] = []
    var screenDisplayID: UInt32?
    var screenRecordingAllowed = false
    var screenSession: MacScreenShare.Session?
    /// Connected phones that advertise screen_control_draft1.
    var phoneScreenControl: [String: Bool] = [:]
    /// Settings > Text messages (draft sms_draft1).
    var smsEnabled = false
    var smsKeepOnMac = true
    var smsPhoneStates: [String: SmsPhoneDisplay] = [:]
    var smsDevices: [TrustedDeviceInfo] {
        trustedDevices.filter { !restrictedDevices.contains($0.id) && !macDevices.contains($0.id) }
    }
    /// Settings > Calls > Calls window (draft dialer_draft1).
    var callsWindow = CallsWindowSettings()
    /// Paired devices known to be Macs (they cannot place calls).
    var macDevices: Set<String> = []
    /// General > Sync settings with paired devices, and each phone's own switch (missing is on).
    var settingsSyncEnabled = true
    var settingsSyncDevices: [String: Bool] = [:]
    /// Each connected phone's settings_sync_draft1, once its features arrived.
    var phoneSettingsSync: [String: Bool] = [:]
    /// Choose what syncs: settings kept on this Mac.
    var syncExcluded: Set<SyncKey> = []
    /// What each synced row shows under it (waiting for permission, different on a phone).
    var syncStatus: [SyncKey: SyncRowStatus] = [:]
    /// A paired device turned Codes from messages on; it waits for this Mac's own consent.
    var codesPendingSync = false
    var tailscaleSetup = TailscaleSetupDisplay()
    /// Devices > Agents on <phone> (agents_mirror_draft1, AgentsView.swift).
    var agents = AgentsDisplay()

    var connectedDeviceID: String? {
        if case let .connected(id, _) = state { return id }
        return nil
    }

    /// The per-device Devices rows and their chips only matter when more than one device is paired; with one device
    /// (connected now or paired before) every feature applies to it alone.
    var showsDeviceChoices: Bool { trustedDevices.count > 1 }

    func isEnabled(_ feature: ContinoidFeature, for deviceID: String) -> Bool {
        if feature == .dialer { return true }
        if feature.needsDeviceGrant { return globalFeatures[feature] == true && deviceFeatures[deviceID]?[feature] == true }
        return globalFeatures[feature] != false && deviceFeatures[deviceID]?[feature] != false
    }

    /// Remote control is granted to each phone on its own; nothing is granted by default.
    func remoteGrant(for deviceID: String) -> Bool {
        deviceFeatures[deviceID]?[.remoteInput] == true
    }

    func isAutoClipboardEnabled(for deviceID: String) -> Bool {
        autoClipboard && autoClipboardDevices[deviceID] != false
    }

    func isSettingsSyncEnabled(for deviceID: String) -> Bool {
        settingsSyncEnabled && settingsSyncDevices[deviceID] != false
    }

    /// The row's value is kept the same on paired devices (sync on, and the setting not kept on this Mac).
    func syncs(_ key: SyncKey?) -> Bool {
        guard let key else { return false }
        return settingsSyncEnabled && !syncExcluded.contains(key)
    }
}

struct SettingsActions {
    var setShareActivityStatus: (Bool) -> Void = { _ in }
    var setDeviceName: (String) -> Void = { _ in }
    var disconnect: () -> Void = {}
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var openLoginItems: () -> Void = {}
    var setGlobal: (ContinoidFeature, Bool) -> Void = { _, _ in }
    var setForDevice: (String, ContinoidFeature, Bool) -> Void = { _, _, _ in }
    var setAutoClipboard: (Bool) -> Void = { _ in }
    var setAutoClipboardForDevice: (String, Bool) -> Void = { _, _ in }
    var setClipboardFiles: (Bool) -> Void = { _ in }
    var setClipboardEagerLimit: (ClipboardEagerLimit) -> Void = { _ in }
    var setClipboardHistory: (Bool) -> Void = { _ in }
    var setAutoScreenshotSync: (Bool) -> Void = { _ in }
    var setPhoneMediaKeys: (Bool) -> Void = { _ in }
    var setHandoffTakeover: (Bool) -> Void = { _ in }
    var reapplyHandoffTakeover: () -> Void = {}
    var setFolderIncludeHidden: (Bool) -> Void = { _ in }
    var setFolderIncludeSystem: (Bool) -> Void = { _ in }
    var selectFolderReceiveMode: (MacFolderReceiveMode) -> Void = { _ in }
    var setFolderConflictPolicy: (MacFolderConflictPolicy) -> Void = { _ in }
    var setTagReceivedFiles: (Bool) -> Void = { _ in }
    var setAutoResumeFiles: (Bool) -> Void = { _ in }
    /// Opens the Phone files window on a phone (Devices page).
    var openPhoneFiles: (String) -> Void = { _ in }
    var forget: (String) -> Void = { _ in }
    var pair: (DeviceRing) -> Void = { _ in }
    /// Pair by a tailnet name or address typed in Pair a new device.
    var pairAddress: (String) -> Void = { _ in }
    var pairingFlow = PairingFlowActions()
    var allowPairing: () -> Void = {}
    var stopAllowingPairing: () -> Void = {}
    var dismissPairingRequest: () -> Void = {}
    var trustAsMyDevice: (String) -> Void = { _ in }
    var retryDevice: (String) -> Void = { _ in }
    var lookForDevices: () -> Void = {}
    var showLocalPairing: () -> Void = {}
    var openTailscaleSetup: () -> Void = {}
    var checkTailscale: () -> Void = {}
    var enableNotifications: () -> Void = {}
    var setHistoryEnabled: (Bool) -> Void = { _ in }
    var setCodesEnabled: (Bool) -> Void = { _ in }
    var setCodesAutoCopy: (Bool) -> Void = { _ in }
    var setCodesEmail: (Bool) -> Void = { _ in }
    var setCodesFloat: (CodeFloatSetting) -> Void = { _ in }
    var setLocalAgentCodes: (LocalAgentCodeOptions) -> Void = { _ in }

    /// Records the acceptance of the model's terms, then downloads the newest model.
    var acceptAndDownloadCodeModel: () -> Void = {}
    /// An update whose terms were already accepted.
    var downloadCodeModel: () -> Void = {}
    var pauseCodeModel: () -> Void = {}
    var resumeCodeModel: () -> Void = {}
    var cancelCodeModel: () -> Void = {}
    var retryCodeModel: () -> Void = {}
    var removeCodeModel: () -> Void = {}
    var testCodeModel: () -> Void = {}
    /// Free space and the manifest (for updates), when the card appears.
    var refreshCodeModel: () -> Void = {}
    var linkPhone: () -> Void = {}
    var clearHistory: () -> Void = {}
    var setShortcut: (ShortcutAction, String) -> Void = { _, _ in }
    var setShortcutShift: (Bool) -> Void = { _ in }
    var setPlayer: (MediaPlayer) -> Void = { _ in }
    var setPauseForCalls: (Bool) -> Void = { _ in }
    var setCallMediaMode: (CallMediaMode) -> Void = { _ in }
    var setCallMediaRestoration: (CallMediaRestoration) -> Void = { _ in }
    var checkCallMediaRecovery: () -> Void = {}
    var restoreCallMediaSound: () -> Void = {}
    var setRingForCalls: (Bool) -> Void = { _ in }
    var setOtherAppCallPolicy: (MacOtherAppCallPolicy) -> Void = { _ in }
    var setLogging: (LoggingPolicy) -> Void = { _ in }
    var clearLogs: () -> Void = {}
    var refreshPlayer: () -> Void = {}
    var setShowPreviews: (Bool) -> Void = { _ in }
    var clearActivity: () -> Void = {}
    var exportDiagnostics: () -> Void = {}
    var setReduceMotion: (Bool) -> Void = { _ in }
    var setPanelMoves: (Bool) -> Void = { _ in }
    var setMenuBarIconHidden: (Bool) -> Void = { _ in }
    var setRevealAuth: (RevealAuthPolicy) -> Void = { _ in }
    var setNotificationQuiet: (NotificationQuietDuration) -> Void = { _ in }
    var usePhoneLinks: () -> Void = {}
    var setChannel: (UpdateChannel) -> Void = { _ in }
    var setAutomaticallyChecks: (Bool) -> Void = { _ in }
    var checkForUpdates: () -> Void = {}
    var update = UpdateFlowActions()
    var updateAll = UpdateAllActions()
    var setRemoteStartUpdates: (Bool) -> Void = { _ in }
    var setAutoUpdate: (Bool) -> Void = { _ in }
    var openURL: (URL) -> Void = { _ in }
    var stopRemoteControl: () -> Void = {}
    var openAccessibilitySettings: () -> Void = {}
    var clearRemoteAudit: () -> Void = {}
    /// Permissions, Reset and Run setup again (SetupCenter).
    var setup = SetupSettingsActions()
    var setMacActionSwitch: (MacActionSwitch, Bool) -> Void = { _, _ in }
    var addMacActionApps: () -> Void = {}
    var removeMacActionApp: (String) -> Void = { _ in }
    var addMacActionShortcut: (String) -> Void = { _ in }
    var removeMacActionShortcut: (String) -> Void = { _ in }
    var clearMacActionsAudit: () -> Void = {}
    var setOpenLinksRightAway: (Bool) -> Void = { _ in }
    var installBrowserSupport: () -> Void = {}
    var removeBrowserSupport: () -> Void = {}
    var openBrowserGuide: () -> Void = {}
    var setBatteryAlerts: (String, BatteryAlertThresholds) -> Void = { _, _ in }
    var setFocusSync: ((inout FocusSyncSettings) -> Void) -> Void = { _ in }
    var setCameraCopyToClipboard: (Bool) -> Void = { _ in }
    /// Remote control > This Mac's screen: a device's choice, nil for Default; and Unattended access.
    var setScreenGrant: (String, MacScreenGrantMode?) -> Void = { _, _ in }
    var setScreenUnattended: (Bool) -> Void = { _ in }
    var setScreenDisplay: (UInt32) -> Void = { _ in }
    var openScreenRecordingSettings: () -> Void = {}
    var stopScreenShare: () -> Void = {}
    /// Settings > Text messages.
    var setSmsEnabled: (Bool) -> Void = { _ in }
    var setSmsKeepOnMac: (Bool) -> Void = { _ in }
    var deleteMessages: () -> Void = {}
    /// The Messages window, on a phone and conversation when given (the history's Reply).
    var openMessages: (String?, Int?) -> Void = { _, _ in }
    /// Settings > Calls > Calls window.
    var setCallsSim: (CallsSimPreference) -> Void = { _ in }
    var setCallsDefaultTab: (CallsTab) -> Void = { _ in }
    var setCallsMacContacts: (Bool) -> Void = { _ in }
    var setCallsRecentCount: (Int) -> Void = { _ in }
    var setSettingsSync: (Bool) -> Void = { _ in }
    var setSettingsSyncForDevice: (String, Bool) -> Void = { _, _ in }
    /// Choose what syncs.
    var setSyncs: (SyncKey, Bool) -> Void = { _, _ in }
    var setSyncSelection: (Set<SyncKey>) -> Void = { _ in }
    /// "Different on <phone>": send this Mac's value to every phone.
    var applyToAll: (SyncKey) -> Void = { _ in }
    /// "On, waiting for permission": open where it is allowed.
    var allowPermission: (SyncKey) -> Void = { _ in }
    /// Agents on <phone>: a permission switch (phone, agent, grant, on, window); the phone applies it.
    var setAgentGrant: (String, String, AgentGrantKey, Bool, AgentGrantWindow?) -> Void = { _, _, _, _, _ in }
    /// About > Version: counts toward the Developer and experimental pane, or opens it once on.
    var versionTapped: () -> DeveloperMenu.Tap = { .counting }
    /// Developer and experimental > Hide this pane.
    var turnOffDeveloper: () -> Void = {}
}

enum SettingsLinks {
    static let releases = URL(string: "https://github.com/continoid/continoid/releases")!
}

struct SettingsWindowView: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Binding var group: SettingsGroup
    /// A link to an old pane: the card to scroll to (screenshots start the group at it).
    let request: SettingsCardRequest?
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.brandReduceMotion) private var reduce
    @State private var query: String
    @State private var selected: Int
    @State private var target: SettingsSearchTarget?
    @State private var searchFocused = false
    @StateObject private var keys = SettingsSearchKeys()
    /// Screenshots draw the search field as focused.
    private let showsSearchFocus: Bool

    static let size = CGSize(width: 880, height: 600)

    /// `searchQuery`, `searchSelection` and `searchTarget` start the window mid-search, for screenshots.
    init(model: SettingsModel, actions: SettingsActions, group: Binding<SettingsGroup>, request: SettingsCardRequest? = nil,
         searchQuery: String = "", searchSelection: Int = 0, searchTarget: SettingsSearchTarget? = nil, showsSearchFocus: Bool = false) {
        self.model = model
        self.actions = actions
        _group = group
        self.request = request
        _query = State(initialValue: searchQuery)
        _selected = State(initialValue: searchSelection)
        _target = State(initialValue: searchTarget)
        self.showsSearchFocus = showsSearchFocus
    }

    /// The window opened at an old pane: its group, scrolled to its card.
    init(model: SettingsModel, actions: SettingsActions, pane: Binding<SettingsPane>,
         searchQuery: String = "", searchSelection: Int = 0, searchTarget: SettingsSearchTarget? = nil, showsSearchFocus: Bool = false) {
        let start = pane.wrappedValue
        self.init(model: model, actions: actions, group: .constant(start.group),
                  request: start.card == start.group.cards(developer: true).first ? nil : SettingsCardRequest(card: start.card),
                  searchQuery: searchQuery, searchSelection: searchSelection, searchTarget: searchTarget, showsSearchFocus: showsSearchFocus)
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let outcome = searching ? SettingsSearchOutcome.run(query, entries: SettingsSearchRegistry.entries(model)) : SettingsSearchOutcome()
        let content = MacSplitView(width: 224, minimum: 188, maximum: 260) {
            SettingsSidebar(model: model, group: $group, query: $query, focused: $searchFocused, showsFocus: showsSearchFocus || searchFocused,
                            outcome: outcome, selected: selected, open: open, hover: { if !outcome.isEmpty { selected = $0 } },
                            choose: { target = nil })
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                if snapshot || !usesNavigationTitle {
                    detailHeader
                }
                ScrollViewReader { proxy in
                    BoundedScroll {
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 16) {
                                SettingsGroupView(group: group, model: model, actions: actions,
                                                  startCard: snapshot ? (request?.card ?? target?.card) : nil)
                            }
                            .frame(maxWidth: 760)
                            .padding(.horizontal, 20)
                            .padding(.top, 20)
                            .padding(.bottom, 24)
                            .frame(maxWidth: .infinity)
                            .id(group)
                            .transition(reduce ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
                        }
                    }
                    .onChange(of: target) { shown in reveal(shown, proxy: proxy) }
                }
                if group == .app { releaseNotesFooter }
            }
            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(group.title)
            .environment(\.settingsSearchHighlight, target?.group == group ? target : nil)
        }
        .macWindowBackdrop()
        Group {
            if snapshot {
                content.frame(width: Self.size.width, height: Self.size.height)
            } else {
                content.frame(minWidth: 700, maxWidth: .infinity, minHeight: 500, maxHeight: .infinity)
            }
        }
        .onChange(of: query) { _ in
            selected = -1
            keys.hasQuery = searching
        }
        .onChange(of: searchFocused) { keys.fieldFocused = $0 }
        .onChange(of: request) { showCard($0) }
        .onReceive(keys.commands) { command in handle(command, outcome: outcome) }
        #if DEBUG
        .task(id: SettingsTestHooks.Probe(query: query, selected: selected, pane: group.rawValue, target: target?.title,
                                          fieldFocused: searchFocused, choosable: outcome.choosable.map(\.id))) {
            if TestInstance.enabled {
                SettingsTestHooks.shared.probe = SettingsTestHooks.Probe(query: query, selected: selected, pane: group.rawValue, target: target?.title,
                                                                         fieldFocused: searchFocused, choosable: outcome.choosable.map(\.id))
            }
        }
        #endif
        .onAppear {
            if !snapshot {
                keys.install()
                showCard(request)
            }
        }
        .onDisappear { keys.remove() }
    }

    private var usesNavigationTitle: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    private var detailHeader: some View {
        Text(group.title)
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .frame(maxWidth: .infinity)
    }

    private var releaseNotesFooter: some View {
        HStack {
            Spacer()
            Button(L10n.text("updates.releaseNotes", fallback: "Release notes")) { actions.openURL(SettingsLinks.releases) }
                .buttonStyle(MacLinkStyle())
                .font(BrandFont.body(12, .semibold))
                .foregroundStyle(c.pri)
        }
        .padding(.horizontal, 28)
        .frame(height: 40)
        .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
    }

    // MARK: Search

    /// Opens the result's group and shows its row, opening its card's More options first when the row is in them; the
    /// results stay, as in System Settings, until Escape.
    private func open(_ row: SettingsSearchRow) {
        let entry = row.entry
        withAnimation(BrandMotion.animation(BrandMotion.small, reduce: reduce)) { group = entry.group }
        // A row hidden until its switch is on (the Calls window's options) shows that switch instead.
        target = SettingsSearchTarget(group: entry.group, scope: entry.scope, title: entry.anchorTitle(in: model), card: entry.card,
                                      expand: entry.expands(in: model))
    }

    /// A link to an old pane: its group, scrolled to the top of its card.
    private func showCard(_ request: SettingsCardRequest?) {
        guard let request else { return }
        group = request.card.group
        target = SettingsSearchTarget(group: request.card.group, card: request.card)
    }

    /// Scrolls the found row to the middle (or a linked card to the top) once its group has laid out; the row pulses
    /// by itself (SearchPulse). The highlight is dropped after it has faded, so coming back later shows no stale mark.
    private func reveal(_ shown: SettingsSearchTarget?, proxy: ScrollViewProxy) {
        guard let shown else { return }
        let id: AnyHashable?
        let anchor: UnitPoint
        if let title = shown.title {
            id = SearchAnchorID(scope: shown.scope, title: title)
            anchor = .center
        } else if let card = shown.card {
            id = SettingsCardScrollID(card: card)
            anchor = .top
        } else {
            id = nil
            anchor = .top
        }
        if let id {
            // An agent's card opens first (AgentBlock), and so do More options: their rows exist only once they have.
            let settle = shown.scope?.hasPrefix("agent:") == true ? 0.45 : shown.expand != nil ? 0.3 : 0.12
            DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                if reduce {
                    proxy.scrollTo(id, anchor: anchor)
                } else {
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: anchor) }
                    // An animation that cannot run (the window hidden behind the lock screen or another Space) leaves the
                    // group where it was: land on the row anyway once the animation would have ended.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        if target?.token == shown.token { proxy.scrollTo(id, anchor: anchor) }
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            if target?.token == shown.token { target = nil }
        }
    }

    private func handle(_ command: SettingsSearchKeys.Command, outcome: SettingsSearchOutcome) {
        let rows = outcome.choosable
        switch command {
        case .focus:
            searchFocused = true
        case let .move(delta):
            guard !rows.isEmpty else { return }
            selected = min(max(selected + delta, 0), rows.count - 1)
        case .submit:
            if let row = outcome.submittedRow(at: selected) {
                if selected < 0 { selected = 0 }
                open(row)
            }
        case .clear:
            query = ""
            target = nil
        }
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    let model: SettingsModel
    @Binding var group: SettingsGroup
    @Binding var query: String
    @Binding var focused: Bool
    let showsFocus: Bool
    let outcome: SettingsSearchOutcome
    let selected: Int
    let open: (SettingsSearchRow) -> Void
    let hover: (Int) -> Void
    /// A group chosen from the list: the search highlight is dropped.
    let choose: () -> Void
    @Environment(\.snapshotRendering) private var snapshot

    private func groupLabel(_ item: SettingsGroup) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: item.symbol, tint: item.tint, size: 26, corner: 7)
            Text(item.title).font(.body.weight(.medium))
        }
        .frame(minHeight: 32)
    }

    private var selection: Binding<SettingsGroup?> {
        Binding(get: { group }, set: { item in
            guard let item else { return }
            choose()
            group = item
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacSearchField(prompt: L10n.text("settings.search", fallback: "Search"), text: $query,
                           focused: snapshot ? .constant(showsFocus) : $focused,
                           label: L10n.text("settings.search.label", fallback: "Search settings"))
                .padding(12)
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                SettingsSearchResultsList(query: query, outcome: outcome, selected: selected, open: open, hover: hover)
                    .padding(.horizontal, 8)
            } else if snapshot {
                ForEach(SettingsGroup.allCases) { item in
                    groupLabel(item)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(item == group ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(.horizontal, 10)
                Spacer()
            } else {
                List(selection: selection) {
                    ForEach(SettingsGroup.allCases) { item in
                        groupLabel(item)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .badge(item == .devices ? model.trustedDevices.count : 0)
                            .macSelectableRow()
                            .tag(item)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            HStack(spacing: 9) {
                AuroraMark(size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Edition.displayName).font(.body.weight(.medium))
                    Text(UpdateFlowText.label(model.shortVersion)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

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

// MARK: - Building blocks

/// A box of rows. Inside a feature card (`settingsCardFlat`) it draws as a section of that card instead: its title
/// as a small label, its rows, its footnote, under a hairline.
struct SettingsCard<Content: View>: View {
    var title: String?
    var info: String?
    var footnote: String?
    @ViewBuilder let content: Content
    @Environment(\.brand) private var c
    @Environment(\.settingsCardFlat) private var flat

    var body: some View {
        if flat { section } else { box }
    }

    private var section: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 6) {
                    Text(title)
                        .font(BrandFont.body(12, .semibold))
                        .foregroundStyle(c.on2)
                        .accessibilityAddTraits(.isHeader)
                    if let info, !info.isEmpty {
                        SettingsInfoButton(title: title, text: info)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 2)
            }
            content
            if let footnote {
                Text(footnote)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 6) {
                    Text(title)
                        .font(BrandFont.body(13, .semibold))
                        .foregroundStyle(c.on2)
                    if let info, !info.isEmpty {
                        SettingsInfoButton(title: title, text: info)
                    }
                }
                .padding(.bottom, 6)
            }
            SettingsGroupBox {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let footnote {
                Text(footnote)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A small "i" button beside a setting or card title that shows its full explanation in a popover.
struct SettingsInfoButton: View {
    let title: String
    let text: String
    @State private var open = false
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    var body: some View {
        Button {
            open.toggle()
        } label: {
            Image(systemName: open ? "info.circle.fill" : "info.circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(open ? c.pri : c.on2)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(MacActionStyle(radius: 100))
        .fixedSize()
        .environment(\.isEnabled, true)
        .accessibilityLabel(String(format: L10n.text("settings.info.label", fallback: "About %@"), title))
        .help(L10n.text("settings.info.help", fallback: "More info"))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(BrandFont.body(13, .semibold))
                    .foregroundStyle(c.on)
                Text(text)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
            .padding(14)
            .frame(width: 300, alignment: .leading)
            .environment(\.brand, c)
            .environment(\.brandReduceMotion, reduce)
        }
    }
}

/// A row: title and optional subtitle on the left, a control on the right; a hairline above
/// every row but the first.
struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var subtitleIsWarning = false
    var info: String?
    var divider = true
    var stackWhenNarrow = false
    @ViewBuilder let trailing: Trailing
    @Environment(\.brand) private var c

    var body: some View {
        let label = RowText(title: title, subtitle: subtitle, warning: subtitleIsWarning, info: info)
        Group {
            if stackWhenNarrow {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { label; trailing.fixedSize() }
                    VStack(alignment: .leading, spacing: 6) { label; trailing }
                }
            } else {
                HStack(spacing: 12) { label; trailing }
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .settingsSearchAnchor(title)
        .overlay(alignment: .top) { if divider { Rectangle().fill(c.olv).frame(height: 1) } }
    }
}

struct RowText: View {
    let title: String
    var subtitle: String?
    var warning = false
    var info: String?
    /// Pass clicks on static text through to the switch row, keeping the info button independent.
    var switchLabel = false
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(BrandFont.body(13, .medium))
                    .foregroundStyle(c.on)
                    .allowsHitTesting(!switchLabel)
                if let info, !info.isEmpty {
                    SettingsInfoButton(title: title, text: info)
                }
            }
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(BrandFont.body(12))
                    .foregroundStyle(warning ? c.warn : c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .allowsHitTesting(!switchLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A switch row.
struct SettingsToggle: View {
    let title: String
    var subtitle: String?
    var subtitleIsWarning = false
    var info: String?
    var divider = true
    let isOn: Bool
    let set: (Bool) -> Void
    @Environment(\.brand) private var c
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 12) {
            RowText(title: title, subtitle: subtitle, warning: subtitleIsWarning, info: info, switchLabel: true)
                .opacity(isEnabled ? 1 : 0.55)
            Toggle(isOn: Binding(get: { isOn }, set: set)) { EmptyView() }
                .labelsHidden()
                .toggleStyle(BrandSwitchStyle())
                .fixedSize()
                .accessibilityLabel(title)
                .accessibilityValue(isOn ? L10n.text("action.on", fallback: "On") : L10n.text("action.off", fallback: "Off"))
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .macSwitchRow(isOn: isOn, set: set)
        .settingsSearchAnchor(title)
        .overlay(alignment: .top) { if divider { Rectangle().fill(c.olv).frame(height: 1) } }
    }
}

/// A value with a chevron that opens a native menu of choices.
struct ChoiceButton: View {
    let value: String
    let items: () -> [PopUpMenuItem]
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if snapshot {
            HStack(spacing: 6) {
                Text(value).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(c.s3, in: RoundedRectangle(cornerRadius: 6))
        } else {
            Menu(value) {
                ForEach(Array(items().enumerated()), id: \.offset) { _, item in
                    if item.isSeparator {
                        Divider()
                    } else {
                        Button(action: item.action) {
                            if item.checked { Label(item.title, systemImage: "checkmark") }
                            else { Text(item.title) }
                        }
                        .disabled(!item.enabled)
                    }
                }
            }
            .macClickPointer()
            .fixedSize()
        }
    }
}

// MARK: - Panes

/// What an old pane held: its cards, in order (setup's More options, screenshots of one feature).
struct SettingsPaneView: View {
    let pane: SettingsPane
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        SettingsCardsView(cards: pane.cards.filter { $0 != .developer || model.developerMenu }, model: model, actions: actions)
    }
}

struct AutoClipboardToggle: View {
    let isOn: Bool
    var subtitle: String?
    var subtitleIsWarning = false
    let set: (Bool) -> Void

    var body: some View {
        SettingsToggle(title: L10n.text("settings.autoClipboard", fallback: "Automatic clipboard"),
                       subtitle: subtitle,
                       subtitleIsWarning: subtitleIsWarning,
                       info: L10n.text("settings.autoClipboard.detail", fallback: "Copy on one device, paste on the other."),
                       isOn: isOn, set: set)
    }
}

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
/// Media and actions > Browsers: install or remove browser support (docs/browser-extensions.md).
struct BrowserSupportCard: View {
    let display: BrowserSupportDisplay
    let actions: SettingsActions

    var body: some View {
        let statusSubtitle = BrowserSupportText.subtitle(display)
        let showsStatus = display.problem != nil || (display.enabled && !display.browsers.isEmpty)
        SettingsCard {
            SettingsRow(title: BrowserSupportText.title,
                        subtitle: showsStatus ? statusSubtitle : nil,
                        subtitleIsWarning: display.problem != nil && display.problem != .unavailable,
                        info: BrowserSupportText.detail,
                        divider: false) {
                if display.problem != .unavailable && display.problem != .translocated {
                    if display.enabled {
                        if display.problem == .noBrowser {
                            Button(L10n.text("browser.support.installConnector", fallback: "Install Mac connector"), action: actions.installBrowserSupport)
                                .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                        } else {
                            Button(L10n.text("browser.support.guide", fallback: "Get the extension"), action: actions.openBrowserGuide)
                                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                        }
                        Button(L10n.text("browser.support.removeConnector", fallback: "Remove connector"), action: actions.removeBrowserSupport)
                            .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                    } else {
                        Button(L10n.text("browser.support.installConnector", fallback: "Install Mac connector"), action: actions.installBrowserSupport)
                            .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                    }
                }
            }
        }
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

@MainActor
private func chooseReceiveFolder(current: URL) -> URL? {
    let panel = NSOpenPanel()
    panel.title = L10n.text("settings.receiveFolder.choose", fallback: "Choose where Continoid saves received files and folders")
    panel.prompt = L10n.text("settings.receiveFolder.prompt", fallback: "Choose")
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = current
    return panel.runModal() == .OK ? panel.url : nil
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
        let prefix = ShortcutSettings.prefix(shift: model.shortcutShift)
        SettingsCard(title: L10n.text("settings.shortcut", fallback: "Keyboard shortcut"),
                     info: shortcutDetail,
                     footnote: model.shortcutError) {
            ForEach(Array(only.enumerated()), id: \.element) { index, action in
                SettingsRow(title: action.displayTitle, divider: index > 0) {
                    ChoiceButton(value: shortcutLabel(action)) {
                        [PopUpMenuItem(title: L10n.text("shortcut.off", fallback: "Off"), checked: key(action) == "Off") { actions.setShortcut(action, "Off") }]
                            + ShortcutSettings.keys.map { entry in
                                PopUpMenuItem(title: prefix + entry.0, checked: key(action) == entry.0) { actions.setShortcut(action, entry.0) }
                            }
                    }
                }
            }
        }
    }

    private func key(_ action: ShortcutAction) -> String { model.shortcutKeys[action] ?? "Off" }

    private func shortcutLabel(_ action: ShortcutAction) -> String {
        ShortcutSettings.label(for: key(action), shift: model.shortcutShift) ?? L10n.text("shortcut.off", fallback: "Off")
    }

    private var shortcutDetail: String {
        model.shortcutShift
            ? L10n.text("settings.shortcuts.detail.shift", fallback: "Shortcuts use Control + Option + Shift and the key you choose.")
            : L10n.text("settings.shortcuts.detail", fallback: "Shortcuts use Control + Option and the key you choose.")
    }
}

extension ShortcutAction {
    var displayTitle: String {
        switch self {
        case .clipboard: L10n.text("shortcut.clipboard", fallback: "Send clipboard")
        case .call: L10n.text("shortcut.call", fallback: "Call the copied number")
        case .link: L10n.text("shortcut.link", fallback: "Send the copied link")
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
        case .media: L10n.text("feature.media.detail", fallback: "Control this Mac’s music from the device")
        case .calls: L10n.text("feature.calls.detail", fallback: "Start calls on the device from this Mac")
        case .callQuiet: L10n.text("callMedia.detail", fallback: "Quiet supported media on allowed devices when a call starts. Later manual playback stays allowed.")
        case .remoteInput: L10n.text("feature.remoteInput.detail", fallback: "Let a device you allow move the pointer, type and change slides")
        case .macActions: L10n.text("feature.macActions.detail", fallback: "Lock, sleep, volume, apps and Shortcuts from a device you allow")
        case .dialer: L10n.text("calls.window.detail", fallback: "A keypad, your device’s contacts and recent calls. Calls go through the device.")
        }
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
            ConnectionHealthRow(health: model.health[device.id], now: model.now)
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

struct MediaPlayerRow: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        SettingsRow(title: L10n.text("settings.media.player", fallback: "Player"),
                    info: L10n.text("settings.media.player.detail", fallback: "Automatic follows whatever is playing on this Mac. Or pick one app.")) {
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
            SettingsRow(title: L10n.text("settings.logging.clear", fallback: "Clear logs"),
                        info: L10n.text("settings.logging.clear.detail", fallback: "Deletes the diagnostics log on this Mac")) {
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

/// Developer and experimental (hidden, DeveloperMenu.swift): tests and facts for people chasing a problem, then the
/// experiments Rahul turns on before they are ready for everyone, then the way to hide the card again.
struct DeveloperPane: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Environment(\.brand) private var c

    var body: some View {
        FeatureCard(card: .developer) {
            SpeedTestCard(phones: model.speedPhones)
            PerfTestPanel()
            // Facts and an empty list, not settings: search skips them.
            SettingsCard(title: L10n.text("developer.transfers", fallback: "How files travel now")) {
                if model.transferPaths.isEmpty {
                    SettingsRow(title: L10n.text("developer.noPhones", fallback: "No Android device connected"), subtitle: nil, divider: false) { EmptyView() }
                }
                ForEach(Array(model.transferPaths.enumerated()), id: \.element.id) { index, path in
                    SettingsRow(title: path.name, subtitle: Self.describe(path), divider: index > 0) { EmptyView() }
                }
            }
            .settingsSearchSkip()
            SettingsCard(title: L10n.text("developer.experimental", fallback: "Experimental features")) {
                SettingsRow(title: L10n.text("developer.experimental.empty", fallback: "Nothing to try right now. New experiments show up here before everyone gets them."),
                            subtitle: nil, divider: false) { EmptyView() }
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

// MARK: - Live settings

@MainActor
final class SettingsWindowController {
    private let discovery: BonjourDiscovery
    private let pairing: PairingCoordinator
    private let settings: ContinoidSettings
    private let updater: AppUpdater
    private var window: NSWindow?

    init(discovery: BonjourDiscovery, pairing: PairingCoordinator, settings: ContinoidSettings, updater: AppUpdater) {
        self.discovery = discovery
        self.pairing = pairing
        self.settings = settings
        self.updater = updater
    }

    func show() {
        if window == nil {
            let content = LiveSettingsView(discovery: discovery, pairing: pairing, settings: settings, updater: updater)
            let hosting = NSHostingController(rootView: content)
            hosting.sizingOptions = []
            let created = SettingsWindow.make(content: hosting,
                                              title: L10n.text("settings.window", fallback: "Continoid Settings"))
            window = created
        }
        ContinoidWindows.activateAndShow(window)
        (window as? SettingsWindow)?.trace("show")
    }

    /// Opens Settings at `pane` (a notification that points at a setting, such as the email code model prompt).
    func show(pane: SettingsPane) {
        SettingsPaneRequest.shared.pane = pane
        show()
    }
}

/// A pane the Settings window should switch to; the window takes it and clears it.
@MainActor
final class SettingsPaneRequest: ObservableObject {
    static let shared = SettingsPaneRequest()
    @Published var pane: SettingsPane?
}

struct LiveSettingsView: View {
    @ObservedObject var discovery: BonjourDiscovery
    @ObservedObject var pairing: PairingCoordinator
    @ObservedObject var settings: ContinoidSettings
    @ObservedObject var updater: AppUpdater
    @ObservedObject var activity: ActivityLog
    @ObservedObject var media: MediaController
    @ObservedObject var shortcuts: ShortcutSettings
    @ObservedObject var remoteInput: RemoteInputHost
    @ObservedObject var remoteAudit: RemoteControlAuditLog
    @ObservedObject var codeModel: CodeModelStore
    @ObservedObject var setupCenter = SetupCenter.shared
    /// The setup window (SetupWindow.swift) shows the same live settings, one group at a time.
    let inSetup: Bool
    @ObservedObject var macActions: MacActionsHost
    @ObservedObject var macActionsAudit: MacActionsAuditLog
    @ObservedObject var batteryAlerts: BatteryAlerts
    @ObservedObject var focusSync: FocusSync
    @ObservedObject var camera: PhoneCamera
    @ObservedObject var settingsSync: SettingsSyncController
    @ObservedObject var updateAll = UpdateAllCoordinator.shared
    @ObservedObject var autoUpdate = AutoUpdateCoordinator.shared
    @ObservedObject var handoff = HandoffTakeover.shared
    @ObservedObject var macScreen: MacScreenShare
    @ObservedObject var agentsMirror: AgentsMirror
    @ObservedObject var localAgentCodes: LocalAgentCodes
    @ObservedObject var browserSupport: BrowserSupport
    @State private var group: SettingsGroup = .devices
    /// A link to an old pane (a notification, setup, Allow on a sync line): the card to scroll to.
    @State private var cardRequest: SettingsCardRequest?
    @State private var availableShortcuts: [String]?
    @State private var phoneLinkStatus: String?
    /// While Remote control is open: notices Accessibility being allowed in System Settings.
    private let accessibilityTicker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(discovery: BonjourDiscovery, pairing: PairingCoordinator, settings: ContinoidSettings, updater: AppUpdater, inSetup: Bool = false) {
        self.discovery = discovery
        self.pairing = pairing
        self.settings = settings
        self.updater = updater
        self.inSetup = inSetup
        activity = pairing.activity
        media = pairing.mediaController
        shortcuts = pairing.shortcuts
        remoteInput = pairing.remoteInput
        remoteAudit = pairing.remoteInput.audit
        codeModel = pairing.codeModel
        macActions = pairing.macActions
        macActionsAudit = pairing.macActions.audit
        batteryAlerts = pairing.batteryAlerts
        focusSync = pairing.focusSync
        camera = pairing.camera
        macScreen = pairing.macScreen
        settingsSync = pairing.settingsSync
        agentsMirror = pairing.agentsMirror
        localAgentCodes = pairing.localAgentCodes
        browserSupport = pairing.browserSupport
    }

    private var codeModelDisplay: CodeModelDisplay {
        var display = CodeModelDisplay()
        display.available = codeModel.isAvailable
        if !display.available {
            display.unavailableReason = .diagnose(supported: localCodeModelSupported())
        }
        display.appleIntelligenceAvailable = codeModel.appleIntelligenceAvailable
        display.appleIntelligencePreparing = codeModel.systemAvailability == .preparing
        display.manifest = codeModel.manifest
        display.installed = codeModel.installed
        display.download = codeModel.download
        display.update = codeModel.update
        display.availableSpace = codeModel.availableSpace
        display.testResult = codeModel.testResult
        display.testing = codeModel.testing
        display.acceptance = settings.codeModelAcceptances.last
        display.acceptanceCovers = codeModel.manifest.map { settings.codeModelAcceptance(for: $0) != nil } ?? false
        return display
    }

    var body: some View {
        BrandRoot(reduceMotion: settings.reduceMotion) {
            if inSetup {
                SetupWindowView.live(model: model, actions: actions, center: setupCenter)
            } else {
                SettingsWindowView(model: model, actions: actions, group: $group, request: cardRequest)
            }
        }
        .onAppear {
            codeModel.refreshSystemAvailability()
            if inSetup { handoff.refresh() } else { handoff.watch(group == .sharing) }
            pairing.refreshNotificationAuthorization()
            settings.refreshLoginItemStatus()
            remoteInput.refreshAccessibility()
            remoteAudit.prune()
            macActionsAudit.prune()
            Task { await pairing.refreshTailnet() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            codeModel.refreshSystemAvailability()
            settings.refreshLoginItemStatus()
            if (group == .phone || inSetup), focusSync.settings.follow { loadShortcuts() }
        }
        .onReceive(accessibilityTicker) { _ in
            if group == .control { remoteInput.refreshAccessibility() }
            if group == .control { macScreen.refreshDisplays() }
        }
        .onChange(of: group) { shown in
            if shown == .devices { Task { await pairing.refreshTailnet() } }
            if shown == .phone { codeModel.refreshSystemAvailability() }
            if shown == .control || shown == .phone { loadShortcuts() }
            if !inSetup { handoff.watch(shown == .sharing) }
        }
        .onDisappear { handoff.watch(false) }
        .onReceive(SettingsPaneRequest.shared.$pane.compactMap { $0 }) { requested in
            guard !inSetup else { return }
            open(requested)
            SettingsPaneRequest.shared.pane = nil
        }
    }

    private var model: SettingsModel {
        var model = SettingsModel()
        model.deviceName = settings.deviceName
        model.state = pairing.state
        model.pairingFlow = pairing.pairingFlow
        model.pairingRequest = pairing.pairingRequest
        model.pairingArmedSeconds = pairing.armedRemainingSeconds
        model.connectedCount = pairing.connectedPhones.count
        model.trustedDevices = pairing.trustedDevices
        model.restrictedDevices = settings.agentDevices
        model.rings = deviceRings(trusted: pairing.trustedDevices, peers: discovery.peers + pairing.tailnetPeers, connected: pairing.connectedPhones,
                                  pairing: pairing.pairingFlow, reconnecting: pairing.reconnectStates)
        model.speedPhones = pairing.speedPhones.map { SpeedPhone(id: $0.id, name: $0.name) }
        model.developerMenu = DeveloperMenu.shared.enabled
        model.transferPaths = model.developerMenu ? pairing.transferPaths : []
        model.rediscovering = pairing.isRediscovering
        model.rediscoverStatus = pairing.rediscoverStatus
        model.globalFeatures = settings.globalFeatures
        model.deviceFeatures = settings.deviceFeatures
        model.remoteFeatures = pairing.remoteFeatures
        model.phoneFeatures = Dictionary(pairing.connectedPhones.map { ($0.id, $0.state.remoteFeatures) }, uniquingKeysWith: { $1 })
        model.autoClipboard = settings.autoClipboardEnabled
        model.autoClipboardDevices = settings.autoClipboardDevices
        model.clipboardFiles = settings.clipboardFilesEnabled
        model.clipboardHistory = ClipboardHistory.shared.enabled
        model.autoScreenshotSync = ScreenshotAutoSync.shared.enabled
        model.phoneMediaKeys = pairing.phoneMedia.mediaKeysEnabled
        model.handoff = HandoffDisplay(takeover: handoff.takeover, state: handoff.state, overridden: handoff.overridden, failed: handoff.failed)
        model.folderIncludeHidden = settings.folderIncludeHidden
        model.folderIncludeSystem = settings.folderIncludeSystem
        model.folderReceiveMode = settings.folderReceiveMode
        model.folderConflictPolicy = settings.folderConflictPolicy
        model.tagReceivedFiles = settings.tagReceivedFiles
        model.autoResumeFiles = settings.autoResumeFiles
        model.clipboardEagerLimit = ClipboardEagerLimit(bytes: settings.clipboardEagerLimit)
        model.launchAtLogin = settings.launchAtLogin
        model.loginItemNeedsApproval = settings.loginItemNeedsApproval
        model.loginItemMessage = settings.loginItemMessage
        model.receiveFolderPath = settings.receiveFolderPath
        model.notificationsAuthorized = pairing.notificationsAuthorized
        model.notificationPermissionDetermined = pairing.notificationPermissionDetermined
        model.historyEnabled = settings.notificationHistoryEnabled
        model.shareActivityStatus = settings.shareActivityStatus
        model.history = pairing.notificationHistory
        model.codesEnabled = settings.codesEnabled
        model.codesAutoCopy = settings.codesAutoCopy
        model.codesEmail = settings.codesEmail
        model.codesFloat = settings.codesFloat
        model.localAgentCodeOptions = localAgentCodes.options
        model.browserSupport = browserSupport.display
        model.localAgentCodesUnavailable = localAgentCodes.unavailable


        model.codeModel = codeModelDisplay
        model.codeAccess = pairing.codeAccessForSelectedPhone
        model.codeLinkStatus = pairing.codeLinkStatus
        model.shortcutKeys = shortcuts.keys
        model.shortcutShift = shortcuts.useShift
        model.shortcutError = shortcuts.error
        model.mediaPlayer = media.player
        model.mediaChoices = media.choices
        model.pauseForCalls = media.pauseForCalls
        model.callMediaMode = settings.callMediaMode
        model.callMediaRestoration = settings.callMediaRestoration
        model.callMediaStatuses = Dictionary(uniqueKeysWithValues: pairing.trustedDevices.map { ($0.id, pairing.callMedia.resultSummary($0.id)) })
        model.callMediaRecovery = pairing.callMedia.recoveryItems
        model.callMediaCanRestoreSound = pairing.callMedia.canRestoreSound
        model.ringForCalls = settings.ringForIncomingCalls
        model.otherAppCallPolicy = settings.otherAppCallPolicy
        model.logging = settings.logging
        model.mediaDetail = media.snapshot.detail
        model.showPreviews = settings.showActivityPreviews
        model.reduceMotion = settings.reduceMotion
        model.panelMoves = settings.panelMotion == .move
        model.menuBarIconHidden = settings.menuBarIconHidden
        model.revealAuth = settings.revealAuth
        model.notificationQuiet = settings.notificationQuietEffective
        model.notificationQuietSummary = settings.notificationQuietSummary(now: Date())
        model.activityCount = activity.items.count
        model.channel = updater.channel
        model.automaticallyChecks = updater.automaticallyChecks
        model.lastCheck = updater.lastCheck
        model.updatesAvailable = updater.isAvailable
        model.canCheckForUpdates = updater.canCheckForUpdates
        model.updateFlow = updater.flow
        model.updateDeferral = updater.deferral
        model.updateAll = updateAll.display()
        model.remoteStartUpdates = updateAll.remoteStartAllowed
        model.autoUpdate = AutoUpdateDisplay(enabled: autoUpdate.enabled, choice: autoUpdate.storedChoice, available: updater.isAvailable,
                                             checksOff: !updater.automaticallyChecks, channel: updater.channel,
                                             decision: autoUpdate.decision, lastRun: autoUpdate.lastRun, now: Date())
        model.shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        model.versionDescription = updater.versionDescription
        model.phoneLinkStatus = phoneLinkStatus
        model.now = Date()
        model.remoteSession = remoteInput.active
        model.accessibilityTrusted = remoteInput.accessibilityTrusted
        model.remoteAudit = remoteAudit.entries
        model.setup = setupCenter.settingsModel
        model.macActions = macActions.config
        model.availableShortcuts = availableShortcuts
        model.macActionsAudit = macActionsAudit.entries
        model.openLinksRightAway = settings.openLinksRightAway
        model.health = pairing.connectionHealth
        model.batteries = Dictionary(pairing.connectedPhones.compactMap { phone in
            pairing.isFeatureAvailable(.battery, for: phone.id) ? phone.state.battery.map { (phone.id, $0) } : nil
        }, uniquingKeysWith: { $1 })
        model.focusSync = focusSync.settings
        model.cameraCopyToClipboard = camera.copyToClipboard
        _ = macScreen.grantsVersion
        model.screenGrants = Dictionary(uniqueKeysWithValues: pairing.trustedDevices.map { ($0.id, macScreen.grantMode(for: $0.id)) })
        model.screenGrantChoices = Dictionary(uniqueKeysWithValues: pairing.trustedDevices.compactMap { device in
            macScreen.explicitGrant(for: device.id).map { (device.id, $0) }
        })
        model.screenUnattended = macScreen.unattended
        model.screenDisplays = macScreen.displayList.map { ScreenDisplayChoice(id: $0.id, name: $0.name) }
        model.screenDisplayID = macScreen.selectedDisplay?.id
        model.screenRecordingAllowed = macScreen.environment.captureAllowed()
        model.screenSession = macScreen.active
        model.phoneScreenControl = Dictionary(pairing.connectedPhones.filter(\.state.featureStateReceived).map { ($0.id, $0.state.remoteScreenControl) },
                                              uniquingKeysWith: { $1 })
        model.smsEnabled = settings.smsEnabled
        model.smsKeepOnMac = settings.smsKeepOnMac
        if model.smsEnabled && model.showsDeviceChoices {
            for phone in pairing.connectedPhones {
                model.smsPhoneStates[phone.id] = pairing.textMessagesDisplay(for: phone)
            }
        }
        model.callsWindow = CallsWindowSettings(defaultTab: settings.callsDefaultTab,
                                                sim: settings.callsSim,
                                                includeMacContacts: settings.callsMacContacts,
                                                recentCount: settings.callsRecentCount)
        model.macDevices = Set(model.rings.filter { $0.platform == "macos" }.compactMap(\.deviceID))
            .union(pairing.connectedPhones.filter { $0.state.remoteHandoffTakeover || $0.state.smsPlatform == .macos }.map(\.id))
        model.settingsSyncEnabled = settingsSync.enabled
        model.settingsSyncDevices = settingsSync.devices
        model.syncExcluded = settingsSync.excluded
        model.codesPendingSync = pairing.codesSyncGate.pending
        model.syncStatus = Dictionary(uniqueKeysWithValues: SyncKey.allCases.map { ($0, settingsSync.status($0)) })
        model.phoneSettingsSync = Dictionary(pairing.connectedPhones.filter(\.state.featureStateReceived).map { ($0.id, $0.state.remoteSettingsSync) },
                                             uniquingKeysWith: { $1 })
        model.tailscaleSetup = pairing.tailscaleSetup
        model.agents = AgentsDisplay(phones: agentsMirror.phones, pending: agentsMirror.pending, codeReads: agentsMirror.codeReads,
                                     live: pairing.agentsMirrorPhones)
        model.batteryAlerts = Dictionary(uniqueKeysWithValues: pairing.trustedDevices.map { ($0.id, batteryAlerts.thresholds(for: $0.id)) })
        return model
    }

    private var actions: SettingsActions {
        var actions = SettingsActions()
        actions.versionTapped = {
            let tap = DeveloperMenu.shared.tap()
            if tap == .unlocked || tap == .open { open(.developer) }
            return tap
        }
        actions.turnOffDeveloper = {
            DeveloperMenu.shared.turnOff()
            open(.about)
        }
        actions.setDeviceName = { name in
            settings.setDeviceName(name)
            pairing.updateDeviceName(settings.deviceName)
            discovery.updateDeviceName(settings.deviceName)
        }
        actions.disconnect = { pairing.dismiss() }
        actions.setLaunchAtLogin = { settings.setLaunchAtLogin($0) }
        actions.openLoginItems = { settings.openLoginItemSettings() }
        actions.setGlobal = { feature, enabled in
            settings.setGlobal(feature, enabled: enabled)
            if feature == .remoteInput { remoteControlChanged(enabled: enabled) }
        }
        actions.setForDevice = { deviceID, feature, enabled in
            settings.setForDevice(deviceID, feature: feature, enabled: enabled)
            if feature == .remoteInput { remoteControlChanged(enabled: enabled) }
        }
        actions.stopRemoteControl = { remoteInput.stopLocally() }
        actions.openAccessibilitySettings = { NSWorkspace.shared.open(AccessibilityAccess.settingsURL) }
        actions.clearRemoteAudit = { remoteAudit.clear() }
        actions.setMacActionSwitch = { item, enabled in
            macActions.setSwitch(item, enabled: enabled)
            // Lock needs Accessibility: macOS asks once, when Lock is turned on, never at launch. The
            // Permissions explainer comes first, as for remote control.
            if item == .lock && enabled {
                remoteInput.refreshAccessibility()
                if !remoteInput.accessibilityTrusted { setupCenter.requestAccessibility { AccessibilityAccess.request() } }
            }
        }
        actions.addMacActionApps = { macActions.addApps(chooseAllowedApps()) }
        actions.removeMacActionApp = { macActions.removeApp(bundleID: $0) }
        actions.addMacActionShortcut = { macActions.addShortcut(named: $0) }
        actions.removeMacActionShortcut = { macActions.removeShortcut(id: $0) }
        actions.clearMacActionsAudit = { macActionsAudit.clear() }
        actions.setOpenLinksRightAway = { settings.setOpenLinksRightAway($0) }
        actions.setBatteryAlerts = { id, thresholds in batteryAlerts.setThresholds(thresholds, for: id) }
        actions.setCameraCopyToClipboard = { camera.setCopyToClipboard($0) }
        actions.setScreenGrant = { id, mode in _ = macScreen.setGrant(mode, for: id) }
        actions.setScreenUnattended = { _ = macScreen.setUnattended($0) }
        actions.setScreenDisplay = { macScreen.setSelectedDisplay($0) }
        actions.openScreenRecordingSettings = { NSWorkspace.shared.open(ScreenRecordingAccess.settingsURL) }
        actions.stopScreenShare = { macScreen.stopLocally() }
        actions.setSmsEnabled = { pairing.setTextMessagesEnabled($0) }
        actions.setSmsKeepOnMac = { pairing.setTextMessagesKeepOnMac($0) }
        actions.deleteMessages = { pairing.deleteTextMessagesOnMac() }
        actions.openMessages = { phoneID, threadID in MessagesWindowController.show(pairing: pairing, phoneID: phoneID, threadID: threadID) }
        actions.setCallsSim = { settings.setCallsSim($0) }
        actions.setCallsDefaultTab = { settings.setCallsDefaultTab($0) }
        actions.setCallsMacContacts = { settings.setCallsMacContacts($0) }
        actions.setCallsRecentCount = { settings.setCallsRecentCount($0) }
        actions.setSettingsSync = { settingsSync.setEnabled($0) }
        actions.setSettingsSyncForDevice = { id, on in settingsSync.setEnabled(on, for: id) }
        actions.setSyncs = { key, on in settingsSync.setSyncs(key, on) }
        actions.setSyncSelection = { settingsSync.setSyncSelection($0) }
        actions.applyToAll = { settingsSync.applyToAll($0) }
        // Codes waits for its own consent step on its card; the others for a system permission.
        actions.allowPermission = { key in show(key == .codesEnabled ? .codes : .permissions) }
        actions.setAgentGrant = { phone, agent, key, on, window in pairing.setAgentGrant(phone: phone, agent: agent, key: key, on: on, window: window) }
        actions.setFocusSync = { change in
            focusSync.update(change)
            if focusSync.settings.follow { loadShortcuts() }
        }
        actions.setAutoClipboard = { settings.setAutoClipboard($0) }
        actions.setAutoClipboardForDevice = { deviceID, enabled in settings.setAutoClipboard(enabled, for: deviceID) }
        actions.setClipboardFiles = { settings.setClipboardFilesEnabled($0) }
        actions.setClipboardHistory = { ClipboardHistory.shared.requestEnabled($0) }
        actions.setAutoScreenshotSync = { ScreenshotAutoSync.shared.setEnabled($0) }
        actions.setPhoneMediaKeys = { pairing.phoneMedia.setMediaKeysEnabled($0) }
        actions.setHandoffTakeover = { handoff.set($0) }
        actions.reapplyHandoffTakeover = { handoff.reapply() }
        actions.setFolderIncludeHidden = { settings.setFolderIncludeHidden($0) }
        actions.setFolderIncludeSystem = { settings.setFolderIncludeSystem($0) }
        actions.selectFolderReceiveMode = { settings.selectFolderReceiveMode($0, chooseFolder: chooseReceiveFolder) }
        actions.setFolderConflictPolicy = { settings.setFolderConflictPolicy($0) }
        actions.setTagReceivedFiles = { settings.setTagReceivedFiles($0) }
        actions.setAutoResumeFiles = { settings.setAutoResumeFiles($0) }
        actions.setClipboardEagerLimit = { settings.setClipboardEagerLimit($0) }
        actions.forget = { pairing.forget(deviceID: $0) }
        actions.openPhoneFiles = { PhoneFilesWindowController.show(pairing: pairing, phoneID: $0) }
        actions.pair = { ring in
            guard let host = ring.peer?.host, let port = ring.peer?.port else { return }
            pairing.pair(host: host, port: port, peerName: ring.name, deviceIDHint: ring.peer?.deviceIDHint,
                         addresses: ring.peer?.addresses ?? [])
        }
        actions.pairAddress = { address in
            pairing.pairTailnet(address)
            // The verification code and any connection errors appear in the pairing card.
            if !inSetup { show(.pair) }
        }
        actions.pairingFlow = .live(pairing)
        actions.allowPairing = { pairing.armPairing() }
        actions.stopAllowingPairing = { pairing.disarmPairing() }
        actions.dismissPairingRequest = { pairing.dismissPairingRequest() }
        actions.trustAsMyDevice = { pairing.trustAsMyDevice($0) }
        actions.retryDevice = { pairing.retryNow(deviceID: $0) }
        actions.lookForDevices = { pairing.lookForDevices() }
        actions.showLocalPairing = { LocalPairingWindow.show(pairing: pairing) }
        actions.openTailscaleSetup = { pairing.openTailscaleSetup() }
        actions.checkTailscale = { Task { await pairing.refreshTailnet() } }
        actions.enableNotifications = { pairing.enableNotifications() }
        actions.setShareActivityStatus = { settings.setShareActivityStatus($0) }
        actions.setHistoryEnabled = { settings.setNotificationHistoryEnabled($0) }
        actions.setCodesEnabled = { on in
            // Off from the row that reads on while it waits: the wait ends and the off syncs as a normal edit.
            if !on { pairing.codesSyncGate.turnedOffLocally() }
            settings.setCodesEnabled(on)
        }
        actions.setCodesAutoCopy = { settings.setCodesAutoCopy($0) }
        actions.setCodesEmail = { settings.setCodesEmail($0) }
        actions.setCodesFloat = { settings.setCodesFloat($0) }
        actions.setLocalAgentCodes = { localAgentCodes.set($0) }
        actions.installBrowserSupport = { browserSupport.install() }
        actions.removeBrowserSupport = { browserSupport.remove() }
        actions.openBrowserGuide = { NSWorkspace.shared.open(BrowserSupport.guideURL) }
        actions.acceptAndDownloadCodeModel = {
            guard let manifest = codeModel.manifest else { return }
            settings.recordCodeModelAcceptance(manifest)
            codeModel.start()
        }
        actions.downloadCodeModel = {
            guard let manifest = codeModel.manifest, settings.codeModelAcceptance(for: manifest) != nil else { return }
            codeModel.start()
        }
        actions.pauseCodeModel = { codeModel.pause() }
        actions.resumeCodeModel = { codeModel.resume() }
        actions.cancelCodeModel = { codeModel.cancel() }
        actions.retryCodeModel = { codeModel.retry() }
        actions.removeCodeModel = {
            codeModel.refreshSystemAvailability()
            codeModel.remove()
            if !codeModel.isReady { settings.setCodesEnabled(false) }
        }
        actions.testCodeModel = { codeModel.runTest() }
        actions.refreshCodeModel = {
            codeModel.refreshSystemAvailability()
            codeModel.refreshSpace()
            Task { await codeModel.refreshManifest() }
        }
        actions.linkPhone = { pairing.requestCompanionLink() }
        actions.clearHistory = { pairing.clearNotificationHistory() }
        actions.setShortcut = { action, key in shortcuts.setKey(key, for: action) }
        actions.setShortcutShift = { shortcuts.setShift($0) }
        actions.setPlayer = { media.player = $0 }
        actions.setPauseForCalls = { media.pauseForCalls = $0 }
        actions.setCallMediaMode = { settings.setCallMediaMode($0) }
        actions.setCallMediaRestoration = { settings.setCallMediaRestoration($0) }
        actions.checkCallMediaRecovery = { pairing.callMedia.checkSoundRecovery() }
        actions.restoreCallMediaSound = { pairing.callMedia.restoreSoundNow() }
        actions.setRingForCalls = { enabled in
            settings.setRingForIncomingCalls(enabled)
            pairing.refreshCallRinging()
        }
        actions.setOtherAppCallPolicy = { settings.setOtherAppCallPolicy($0) }
        actions.refreshPlayer = { media.refresh() }
        actions.setShowPreviews = { settings.setShowActivityPreviews($0) }
        actions.setLogging = { settings.setLogging($0) }
        actions.clearLogs = { pairing.clearDiagnostics() }
        actions.clearActivity = { pairing.clearActivity() }
        actions.exportDiagnostics = { pairing.exportDiagnostics() }
        actions.setReduceMotion = { settings.setReduceMotion($0) }
        actions.setPanelMoves = { settings.setPanelMotion($0 ? .move : .fade) }
        actions.setMenuBarIconHidden = { hidden in
            settings.setMenuBarIconHidden(hidden)
            MenuBarHost.setIconHidden(hidden)
        }
        actions.setRevealAuth = { settings.setRevealAuth($0) }
        actions.setNotificationQuiet = { settings.setNotificationQuiet($0) }
        actions.usePhoneLinks = { makeDefaultPhoneLinkHandler() }
        actions.setChannel = { updater.setChannel($0) }
        actions.setAutomaticallyChecks = { updater.setAutomaticallyChecks($0) }
        actions.checkForUpdates = { updater.checkForUpdates() }
        actions.update = updater.flowActions
        actions.updateAll = updateAll.actions
        actions.setRemoteStartUpdates = { updateAll.setRemoteStartAllowed($0) }
        actions.setAutoUpdate = { autoUpdate.setEnabled($0) }
        actions.openURL = { NSWorkspace.shared.open($0) }
        return setupCenter.hooked(actions, showPane: { open($0) }, inSetup: inSetup)
    }

    /// Shows an old pane: its group, scrolled to its card.
    private func open(_ pane: SettingsPane) { show(pane.card) }

    private func show(_ card: SettingsCardID) {
        group = card.group
        cardRequest = SettingsCardRequest(card: card)
    }

    /// A session whose grant went away ends now. Turning remote control on asks macOS for
    /// Accessibility, once it is usable (on for this Mac and allowed for a phone).
    private func remoteControlChanged(enabled: Bool) {
        remoteInput.policyChanged()
        let grants = settings.deviceFeatures.mapValues { $0[.remoteInput] == true }
        if enabled, remoteControlEffectivelyEnabled(globalEnabled: settings.globalFeatures[.remoteInput] == true, deviceGrants: grants) {
            setupCenter.requestAccessibility { remoteInput.remoteControlEnabled() }
        }
    }

    /// The Shortcuts on this Mac, read with `shortcuts list` off the main thread.
    private func loadShortcuts() {
        DispatchQueue.global(qos: .userInitiated).async {
            let names = ShortcutsCLI.list() ?? []
            DispatchQueue.main.async { availableShortcuts = names }
        }
    }

    private func makeDefaultPhoneLinkHandler() {
        let applicationURL = Bundle.main.bundleURL
        guard applicationURL.pathExtension == "app" else {
            phoneLinkStatus = L10n.text("settings.phoneLinks.notBundle", fallback: "Could not register: run the installed Continoid app.")
            return
        }
        NSWorkspace.shared.setDefaultApplication(at: applicationURL, toOpenURLsWithScheme: "tel") { error in
            DispatchQueue.main.async {
                phoneLinkStatus = error.map {
                    String(format: L10n.text("settings.phoneLinks.failed", fallback: "Could not register Continoid: %@"), $0.localizedDescription)
                } ?? L10n.text("settings.phoneLinks.done", fallback: "Continoid now opens phone links.")
            }
        }
    }
}
