import Foundation
import XCTest
@testable import ContinoidMac

final class CoreReviewFixesTests: XCTestCase {
    @MainActor
    func testSettingPerDeviceFeatureOrAutoClipboardClearsLegacyMixedCaseKeys() throws {
        let suiteName = "dev.continoid.tests.core-fixes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let upperID = "7E57D00D-0000-4000-8000-00000000ABCD"
        let lowerID = upperID.lowercased()
        let legacyFeatureKey = "settings.device.\(upperID).\(ContinoidFeature.clipboard.rawValue)"
        let canonicalFeatureKey = "settings.device.\(lowerID).\(ContinoidFeature.clipboard.rawValue)"
        let legacyAutoKey = "settings.autoClipboard.device.\(upperID)"
        let canonicalAutoKey = "settings.autoClipboard.device.\(lowerID)"

        defaults.set(false, forKey: legacyFeatureKey)
        defaults.set(false, forKey: legacyAutoKey)

        let settings = ContinoidSettings(defaults: defaults)
        XCTAssertEqual(settings.deviceFeatures[lowerID]?[.clipboard], false)
        XCTAssertEqual(settings.autoClipboardDevices[lowerID], false)

        settings.setForDevice(lowerID, feature: .clipboard, enabled: true)
        settings.setAutoClipboard(true, for: lowerID)

        XCTAssertNil(defaults.object(forKey: legacyFeatureKey))
        XCTAssertEqual(defaults.object(forKey: canonicalFeatureKey) as? Bool, true)
        XCTAssertNil(defaults.object(forKey: legacyAutoKey))
        XCTAssertEqual(defaults.object(forKey: canonicalAutoKey) as? Bool, true)

        let reloaded = ContinoidSettings(defaults: defaults)
        XCTAssertEqual(reloaded.deviceFeatures[lowerID]?[.clipboard], true)
        XCTAssertEqual(reloaded.autoClipboardDevices[lowerID], true)
    }

    func testMacTrustRegistryIdentityKeyAndDevicesAreDeterministic() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("continoid-trust-det-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MacPairingStore(directory: directory, keychain: FakeKeychain())

        let idLower = "aaaaaaaa-0000-4000-8000-000000000001"
        let idUpper = "bbbbbbbb-0000-4000-8000-000000000002"
        let idMixed = "cccccccc-0000-4000-8000-000000000003"
        let keyLower = Data("key-lower".utf8).base64EncodedString()
        let keyUpper = Data("key-upper".utf8).base64EncodedString()
        let key1 = Data("key-one".utf8).base64EncodedString()
        let key2 = Data("key-two".utf8).base64EncodedString()
        let mixed1 = "Cccccccc-0000-4000-8000-000000000003"
        let mixed2 = "CCcccccc-0000-4000-8000-000000000003"

        XCTAssertTrue(store.updateDevices { devices in
            devices[idLower] = MacTrustedDevice(id: idLower, name: "Phone A", identityKey: keyLower)
            devices[idUpper.uppercased()] = MacTrustedDevice(id: idUpper.uppercased(), name: "Phone B", identityKey: keyUpper)
            devices[mixed1] = MacTrustedDevice(id: mixed1, name: "Phone C1", identityKey: key1)
            devices[mixed2] = MacTrustedDevice(id: mixed2, name: "Phone C2", identityKey: key2)
        })

        let registry = MacTrustRegistry(store: store, migrating: [])
        // ASCII sort places "CC..." before "Cc...", so key2 must always win deterministically.
        for _ in 0..<20 {
            XCTAssertEqual(registry.identityKey(for: idMixed), key2)
            XCTAssertEqual(registry.identityKey(for: idMixed.uppercased()), key2)
        }
        // Lowercased sorting places a < b < c (whereas raw ASCII would sort B < C < a).
        XCTAssertEqual(registry.devices.map { $0.id.lowercased() }, [idLower, idUpper, idMixed])
    }

    func testSessionRegistryReplacementResetsAllFeatureDerivedCapabilitiesAndPreservesUIState() {
        final class FakeSession {}
        let registry = SessionRegistry<FakeSession>(localDeviceID: "mac")
        let first = FakeSession()
        registry.addPending(first, initiatedLocally: false)
        XCTAssertEqual(registry.authenticate(first, deviceID: "phone", peerName: "Pixel"), .accepted(replaced: nil))

        let expectedUpdateStatus = PeerUpdateStatus(
            platform: .android,
            edition: "continoid",
            app: "1.0",
            build: 1,
            channel: .stable,
            state: .current,
            remoteStart: false,
            checkedAt: 10
        )
        let expectedBattery = RemoteBatteryStatus(level: 80, isCharging: true)
        let quietStatus = PhoneQuietStatusPacket(
            dndAccess: true,
            dndActive: true,
            dndOwned: true,
            dndRemainingMs: 60_000,
            ringerMode: .silent,
            silenceOwned: true,
            silenceRemainingMs: 60_000
        )

        registry.update("phone") { link in
            link.remoteFeatures = Dictionary(uniqueKeysWithValues: ContinoidFeature.allCases.map { ($0, true) })
            link.featureStateReceived = true
            link.remoteClipboardFiles = true
            link.remoteFolders = true
            link.remotePlaces = true
            link.remoteBrowse = true
            link.remoteSmsCodes = true
            link.remoteEmailCodes = true
            link.remoteFocusSync = true
            link.sharedDndActive = true
            link.remoteDevicePresence = true
            link.remoteNotificationRouting = true
            link.remoteCamera = true
            link.remoteLinksOpen = true
            link.remoteUpdates = true
            link.updateStatus = expectedUpdateStatus
            link.remoteScreen = true
            link.remoteScreenControl = true
            link.remotePhoneControl = true
            link.remoteSms = true
            link.smsProviderConfirmed = true
            link.smsFeaturesReceived = true
            link.smsPlatform = .android
            link.remoteFastTransfers = true
            link.remoteSettingsSync = true
            link.remoteConnect = true
            link.remoteHandoffTakeover = true
            link.remoteLanFirst = true
            link.remoteAgentsMirror = true
            link.agentsStateReceived = true
            link.codeAccess = .allowed
            link.battery = expectedBattery
            link.ringing = true
            link.remoteCallControls = true
            link.remotePhoneQuiet = .ready
            link.remotePhoneMedia = true
            link.remoteNotificationsSnapshot = true
            link.remoteDiagnostics = true
            link.remoteDeviceName = true
            link.quietState = PhoneQuietState(status: quietStatus, receivedAt: Date())
        }

        let replacement = FakeSession()
        registry.addPending(replacement, initiatedLocally: false)
        XCTAssertEqual(
            registry.authenticate(replacement, deviceID: "phone", peerName: "Pixel", isStale: { _ in true }),
            .accepted(replaced: first)
        )

        var expected = PhoneLinkState()
        expected.updateStatus = expectedUpdateStatus
        expected.codeAccess = .allowed
        expected.battery = expectedBattery
        expected.ringing = true
        XCTAssertEqual(registry.state(for: "phone"), expected)
    }

    @MainActor
    func testInAppUpdateDriverSkipClearsAutoInstallUntil() {
        let driver = InAppUpdateDriver()
        driver.autoInstallUntil = Date().addingTimeInterval(600)
        driver.skip()
        XCTAssertNil(driver.autoInstallUntil)
    }

    func testShortcutsCLIRunProcessTimeoutAndCaptureLimitHandling() {
        let timedOut = ShortcutsCLI.runProcess(
            executablePath: "/bin/sh",
            arguments: ["-c", "sleep 5"],
            timeout: 0.2,
            captureLimit: 1024
        )
        XCTAssertEqual(timedOut?.timedOut, true)

        // Capture-limit overflow starts termination before the deadline; deadline must not mark timedOut = true.
        let overflow = ShortcutsCLI.runProcess(
            executablePath: "/bin/sh",
            arguments: ["-c", "trap '' TERM; yes x | head -c 4096; sleep 0.7"],
            timeout: 0.3,
            captureLimit: 64
        )
        XCTAssertNotNil(overflow)
        XCTAssertEqual(overflow?.timedOut, false)

        let uncaptured = ShortcutsCLI.runProcess(
            executablePath: "/bin/sh",
            arguments: ["-c", "printf hello"],
            timeout: 2,
            captureLimit: 0
        )
        XCTAssertEqual(uncaptured?.status, 0)
        XCTAssertEqual(uncaptured?.text, "")
        XCTAssertEqual(uncaptured?.timedOut, false)
    }

    func testLocalDataResetRemovesClipboardHistoryAndAgentDevicesKey() throws {
        let namespace = UUID().uuidString
        let suiteName = "dev.continoid.tests.reset.\(namespace)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("continoid-reset-\(namespace)", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let caches = root.appendingPathComponent("caches", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)

        let clipboardHistory = support.appendingPathComponent(ClipboardHistory.fileName)
        try Data("[]".utf8).write(to: clipboardHistory)
        defaults.set(["peer-1"], forKey: ContinoidSettings.agentDevicesKey)

        let reset = LocalDataReset(locations: LocalDataLocations(support: support, caches: caches), defaults: defaults)
        XCTAssertFalse(reset.keys(.settings).contains(ContinoidSettings.agentDevicesKey))

        reset.perform(.activity)
        XCTAssertFalse(FileManager.default.fileExists(atPath: clipboardHistory.path))
        XCTAssertNotNil(defaults.object(forKey: ContinoidSettings.agentDevicesKey))

        reset.perform(.everything)
        XCTAssertNil(defaults.object(forKey: ContinoidSettings.agentDevicesKey))
    }
}
