import Foundation

/// The state displayed by Settings. Setup and screenshots can supply their own values.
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
    /// Media > Control Android playback with Mac media keys: this Mac only, never synced (PhoneMediaRemote.swift).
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
    var shortcutModifiers: [ShortcutAction: UInt] = [:]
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
    var browserSupportProblem: BrowserSupportProblem?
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

/// The operations exposed to the views. Previews and tests can override individual actions.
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
    var setShortcut: (ShortcutAction, String, UInt?) -> Void = { _, _, _ in }
    var setShortcutRecording: (Bool) -> Void = { _ in }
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
    var getBrowserExtension: () -> Void = {}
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
    static let repository = URL(string: "https://github.com/continoid/continoid")!
    static let buyMeACoffee = URL(string: "https://buymeacoffee.com/continoid")!
}
