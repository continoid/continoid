import AppKit
import Combine
import SwiftUI

/// Connects the Settings and Setup views to the running app's services.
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
    @ObservedObject private var clipboardHistory = ClipboardHistory.shared
    @State private var group: SettingsGroup = .devices
    /// A link to an old pane (a notification, setup, Allow on a sync line): the card to scroll to.
    @State private var cardRequest: SettingsCardRequest?
    @State private var availableShortcuts: [String]?
    @State private var phoneLinkStatus: String?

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
        .task(id: group) {
            guard group == .control else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                remoteInput.refreshAccessibility()
                macScreen.refreshDisplays()
            }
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
                                  pairing: pairing.pairingFlow, reconnecting: pairing.reconnectStates, disconnected: pairing.disconnectedDeviceIDs)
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
        model.clipboardHistory = clipboardHistory.enabled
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
        model.browserSupportProblem = browserSupport.problem
        model.localAgentCodesUnavailable = localAgentCodes.unavailable


        model.codeModel = codeModelDisplay
        model.codeAccess = pairing.codeAccessForSelectedPhone
        model.codeLinkStatus = pairing.codeLinkStatus
        model.shortcutKeys = shortcuts.keys
        model.shortcutShift = shortcuts.useShift
        model.shortcutModifiers = shortcuts.recordedModifiers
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
        actions.getBrowserExtension = { browserSupport.getExtension { NSWorkspace.shared.open($0) } }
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
        actions.setShortcut = { action, key, modifiers in shortcuts.setKey(key, for: action, modifiers: modifiers) }
        actions.setShortcutRecording = { shortcuts.setRecording($0) }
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
