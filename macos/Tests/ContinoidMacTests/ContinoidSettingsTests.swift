import ServiceManagement
import XCTest
@testable import ContinoidMac

final class ContinoidSettingsTests: XCTestCase {
    private let otherAppsKey = "settings.calls.otherApps"
    /// `ContinoidSettings()` reads and settles keys in the test runner's own defaults; put them back afterwards.
    private let connectAwayKey = "settings.connect.away"
    private let codesEmailKey = "settings.codes.email"
    private lazy var touchedKeys = [otherAppsKey, "settings.codes.engine", connectAwayKey, codesEmailKey, "settings.presence.share"]
    private var savedValues: [String: Any] = [:]

    override func setUp() {
        savedValues = touchedKeys.reduce(into: [:]) { $0[$1] = UserDefaults.standard.object(forKey: $1) }
        UserDefaults.standard.removeObject(forKey: otherAppsKey)
        UserDefaults.standard.removeObject(forKey: connectAwayKey)
        UserDefaults.standard.removeObject(forKey: codesEmailKey)
        UserDefaults.standard.removeObject(forKey: "settings.presence.share")
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedValues[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        ContinoidLog.policy = LoggingPolicy()
    }

    @MainActor
    func testReceiveFolderSelectionOnlyCommitsAfterConfirmation() throws {
        let suite = "ReceiveFolder.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ContinoidSettings(defaults: defaults)
        let original = settings.receiveFolderPath
        settings.selectFolderReceiveMode(.ask) { _ in
            XCTFail("Ask each time should not open the picker")
            return nil
        }
        settings.selectFolderReceiveMode(.fixed) { current in
            XCTAssertEqual(current.path, original)
            return nil
        }
        let cancelled = ContinoidSettings(defaults: defaults)
        XCTAssertEqual(cancelled.folderReceiveMode, .ask)
        XCTAssertEqual(cancelled.receiveFolderPath, original)

        let folder = FileManager.default.temporaryDirectory
        settings.selectFolderReceiveMode(.fixed) { _ in folder }
        let saved = ContinoidSettings(defaults: defaults)
        XCTAssertEqual(saved.folderReceiveMode, .fixed)
        XCTAssertEqual(saved.receiveFolderPath, folder.path)
        let replacement = folder.deletingLastPathComponent()
        saved.selectFolderReceiveMode(.fixed) { current in
            XCTAssertEqual(current.path, folder.path)
            return replacement
        }
        XCTAssertEqual(saved.receiveFolderPath, replacement.path)
    }

    @MainActor
    func testCallsDefaultTabSurvivesReloadAndAppliesOnNextOpen() throws {
        let suite = "CallsDefaultTab.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ContinoidSettings(defaults: defaults)
        XCTAssertEqual(settings.callsDefaultTab, .recent)
        let selection = CallsSelection()
        for tab in CallsTab.allCases {
            settings.setCallsDefaultTab(tab)
            let reloaded = ContinoidSettings(defaults: defaults)
            XCTAssertEqual(reloaded.callsDefaultTab, tab)
            selection.open(defaultTab: reloaded.callsDefaultTab)
            selection.selectPhone("phone-\(tab.rawValue)")
            XCTAssertEqual(selection.tab, tab)
            let other: CallsTab = tab == .contacts ? .recent : .contacts
            selection.tab = other
            selection.open(defaultTab: tab)
            XCTAssertEqual(selection.tab, other, "Refocusing an open window preserves the current tab")
            selection.close()
            selection.open(defaultTab: reloaded.callsDefaultTab)
            XCTAssertEqual(selection.tab, tab)
            selection.close()
        }
        defaults.set("unknown", forKey: "settings.calls.window.defaultTab")
        XCTAssertEqual(ContinoidSettings(defaults: defaults).callsDefaultTab, .recent)
    }

    @MainActor
    func testActivitySharingDefaultsOnAndAnExplicitOffSurvivesReload() {
        let settings = ContinoidSettings()
        XCTAssertTrue(settings.shareActivityStatus)
        settings.setShareActivityStatus(false)
        XCTAssertFalse(ContinoidSettings().shareActivityStatus)
        settings.setShareActivityStatus(true)
        XCTAssertTrue(ContinoidSettings().shareActivityStatus)
    }

    /// Security review 1.0: while a phone controls this Mac, grants that let a device control or act on it cannot be
    /// turned on (the phone could otherwise allow itself in Settings); turning them off still works.
    @MainActor
    func testGrantsCannotBeRaisedWhileThisMacIsControlled() {
        let device = "7e57d00d-0000-4000-8000-00000000cafe"
        let globalKey = "settings.global.\(ContinoidFeature.remoteInput.rawValue)"
        let savedGlobal = UserDefaults.standard.object(forKey: globalKey)
        defer {
            if let savedGlobal { UserDefaults.standard.set(savedGlobal, forKey: globalKey) } else { UserDefaults.standard.removeObject(forKey: globalKey) }
            for feature in ContinoidFeature.allCases { UserDefaults.standard.removeObject(forKey: "settings.device.\(device).\(feature.rawValue)") }
        }
        let settings = ContinoidSettings()
        settings.setGlobal(.remoteInput, enabled: false)
        var controlled = true
        settings.raisingBlocked = { controlled }
        settings.setForDevice(device, feature: .remoteInput, enabled: true)
        settings.setForDevice(device, feature: .macActions, enabled: true)
        settings.setGlobal(.remoteInput, enabled: true)
        XCTAssertNotEqual(settings.deviceFeatures[device]?[.remoteInput], true)
        XCTAssertNotEqual(settings.deviceFeatures[device]?[.macActions], true)
        XCTAssertNotEqual(settings.globalFeatures[.remoteInput], true)
        // Other features are not grants and change as before.
        settings.setForDevice(device, feature: .clipboard, enabled: true)
        XCTAssertEqual(settings.deviceFeatures[device]?[.clipboard], true)
        controlled = false
        settings.setForDevice(device, feature: .remoteInput, enabled: true)
        XCTAssertEqual(settings.deviceFeatures[device]?[.remoteInput], true)
        controlled = true
        settings.setForDevice(device, feature: .remoteInput, enabled: false)
        XCTAssertEqual(settings.deviceFeatures[device]?[.remoteInput], false, "turning off always works")
    }

    func testGlobalSwitchOverridesDeviceSetting() {
        XCTAssertFalse(effectiveFeatureEnabled(globalEnabled: false, deviceEnabled: true))
        XCTAssertFalse(effectiveFeatureEnabled(globalEnabled: false, deviceEnabled: nil))
    }

    func testDeviceSwitchOverridesEnabledGlobalDefault() {
        XCTAssertFalse(effectiveFeatureEnabled(globalEnabled: true, deviceEnabled: false))
        XCTAssertTrue(effectiveFeatureEnabled(globalEnabled: true, deviceEnabled: true))
        XCTAssertTrue(effectiveFeatureEnabled(globalEnabled: true, deviceEnabled: nil))
    }

    func testSendingAnAlertOnlyRequiresTheReceiverToAllowIt() {
        for feature in [ContinoidFeature.findDevice, .ping] {
            for local in [false, true] {
                XCTAssertTrue(feature.canSend(localEnabled: local, remoteEnabled: true))
                XCTAssertFalse(feature.canSend(localEnabled: local, remoteEnabled: false))
            }
        }
        XCTAssertFalse(ContinoidFeature.files.canSend(localEnabled: false, remoteEnabled: true))
    }

    func testFeatureRequiresBothDevicesToOfferIt() {
        XCTAssertTrue(effectiveFeatureAvailable(localEnabled: true, remoteEnabled: true))
        XCTAssertFalse(effectiveFeatureAvailable(localEnabled: true, remoteEnabled: false))
        XCTAssertFalse(effectiveFeatureAvailable(localEnabled: false, remoteEnabled: true))
    }


    func testNewerFeaturesAreOffForLegacyPeers() {
        XCTAssertFalse(featureEnabledByLegacyPeer(.calls))
        XCTAssertFalse(featureEnabledByLegacyPeer(.ping))
        XCTAssertTrue(featureEnabledByLegacyPeer(.battery))
    }

    /// Connect away from home is off until chosen; nobody chose, so it is not a choice to sync.
    @MainActor
    func testConnectAwayIsOffForAFreshInstall() {
        let settings = ContinoidSettings()
        XCTAssertFalse(settings.connectAway)
        XCTAssertNil(settings.connectAwayChoice)
        let synced = SettingsSyncController.connectAwaySetting(settings)
        XCTAssertEqual(synced.read(), .bool(false))
        XCTAssertEqual(synced.followsDefault(), true)
        XCTAssertNil(settingsSyncStoredValues(UserDefaults.standard.dictionaryRepresentation())[.connectAway])
        XCTAssertEqual(SyncKey.connectAway.defaultValue, .bool(false))
    }

    /// An explicit off is stored, survives a restart or an upgrade, and is a choice the upgrade stamp keeps.
    @MainActor
    func testAnExplicitConnectAwayOffStaysOff() {
        ContinoidSettings().setConnectAway(false)
        let reloaded = ContinoidSettings()
        XCTAssertFalse(reloaded.connectAway)
        XCTAssertEqual(reloaded.connectAwayChoice, false)
        XCTAssertEqual(SettingsSyncController.connectAwaySetting(reloaded).followsDefault(), false)
        XCTAssertEqual(settingsSyncStoredValues(UserDefaults.standard.dictionaryRepresentation())[.connectAway], .bool(false))
        // A synced value counts as a choice too.
        SettingsSyncController.connectAwaySetting(reloaded).write(.bool(true))
        XCTAssertEqual(ContinoidSettings().connectAwayChoice, true)
    }

    /// Also read codes in email is on until chosen (Rahul, 2026-10-31); an explicit off is a choice that stays.
    @MainActor
    func testCodesFromEmailIsOnUntilChosen() {
        let settings = ContinoidSettings()
        XCTAssertTrue(settings.codesEmail)
        XCTAssertNil(settings.codesEmailChoice)
        XCTAssertEqual(SettingsSyncController.codesEmailSetting(settings).followsDefault(), true)
        settings.setCodesEmail(false)
        let reloaded = ContinoidSettings()
        XCTAssertFalse(reloaded.codesEmail)
        XCTAssertEqual(reloaded.codesEmailChoice, false)
        XCTAssertEqual(SettingsSyncController.codesEmailSetting(reloaded).followsDefault(), false)
        XCTAssertEqual(settingsSyncStoredValues(UserDefaults.standard.dictionaryRepresentation())[.codesEmail], .bool(false))
    }

    @MainActor
    func testCallsFromOtherAppsAskByDefault() {
        XCTAssertEqual(ContinoidSettings().otherAppCallPolicy, .ask)
    }

    @MainActor
    func testCallsFromOtherAppsPolicyIsRemembered() {
        let settings = ContinoidSettings()
        for policy in MacOtherAppCallPolicy.allCases {
            settings.setOtherAppCallPolicy(policy)
            XCTAssertEqual(settings.otherAppCallPolicy, policy)
            XCTAssertEqual(UserDefaults.standard.string(forKey: otherAppsKey), policy.rawValue)
            XCTAssertEqual(ContinoidSettings().otherAppCallPolicy, policy, "read back on the next launch")
        }
        XCTAssertEqual(Set(MacOtherAppCallPolicy.allCases.map(\.rawValue)), ["ask", "call_now", "refuse"], "stored values are pinned")
    }

    @MainActor
    func testUnknownCallsFromOtherAppsValueReadsAsAsk() {
        for stored: Any in ["always", "", "CALL_NOW", 1, true] {
            UserDefaults.standard.set(stored, forKey: otherAppsKey)
            XCTAssertEqual(ContinoidSettings().otherAppCallPolicy, .ask, "\(stored)")
        }
    }

    func testLaunchAtLoginStateReadsServiceStatus() {
        XCTAssertEqual(LaunchAtLoginState(.enabled), .on)
        XCTAssertTrue(LaunchAtLoginState(.enabled).isRegistered)
        XCTAssertFalse(LaunchAtLoginState(.enabled).needsApproval)
        XCTAssertEqual(LaunchAtLoginState(.notRegistered), .off)
        XCTAssertFalse(LaunchAtLoginState(.notRegistered).isRegistered)
        XCTAssertEqual(LaunchAtLoginState(.requiresApproval), .requiresApproval)
        XCTAssertTrue(LaunchAtLoginState(.requiresApproval).isRegistered)
        XCTAssertTrue(LaunchAtLoginState(.requiresApproval).needsApproval)
        XCTAssertEqual(LaunchAtLoginState(.notFound), .unavailable)
        XCTAssertFalse(LaunchAtLoginState(.notFound).isRegistered)
    }

    @MainActor
    func testLaunchAtLoginApprovalKeepsTheSwitchOnAndClearsWhenEnabled() {
        let settings = ContinoidSettings()
        settings.refreshLoginItemStatus(.requiresApproval)
        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertTrue(settings.loginItemNeedsApproval)
        XCTAssertEqual(settings.loginItemMessage, ContinoidSettings.loginItemApprovalMessage)
        settings.refreshLoginItemStatus(.on)
        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertFalse(settings.loginItemNeedsApproval)
        XCTAssertNil(settings.loginItemMessage)
    }
}
