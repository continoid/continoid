import Foundation
import XCTest
@testable import ContinoidMac

@MainActor
final class MacAuditFixTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testMetadataPreparationFailureDoesNotReturnSourcePhoto() async throws {
        let directory = try temporaryFolder()
        let file = directory.appendingPathComponent("corrupt.jpg")
        try Data("unreadable photo".utf8).write(to: file)
        let options = SendOptimization.default
        XCTAssertTrue(options.stripLocation)
        XCTAssertTrue(SendOptimizer.mightChange(file, with: options))
        do {
            _ = try await SendOptimizer.outputForSending(file, with: options, cache: directory)
            XCTFail("A failed privacy transform must not return the original file")
        } catch {
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "unreadable photo")
        }
    }

    func testTrayRemovesAcceptedItemsAndKeepsMissingPaths() throws {
        let directory = try temporaryFolder()
        let file = directory.appendingPathComponent("notes.txt")
        try Data("notes".utf8).write(to: file)
        let store = TrayStore(directory: directory.appendingPathComponent("tray"))
        let items = store.add([.files([file]), .text("ready")])
        XCTAssertEqual(items.count, 2)
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(store.sendable(items[0], forSending: true))
        XCTAssertNotNil(store.sendable(items[1], forSending: true))
        XCTAssertEqual(store.take([items[1].id]).map(\.id), [items[1].id])
        XCTAssertEqual(store.items.map(\.id), [items[0].id])
        XCTAssertEqual(TrayStore(directory: directory.appendingPathComponent("tray")).items.map(\.id), [items[0].id])
    }

    func testCancelOnlyStopsActiveFilesAndWaitersGetTheCancellation() {
        let handle = SendHandle(deviceID: "phone", payloads: [])
        handle.started(["active", "completed"])
        var preparationStopped = false
        handle.cancelPreparation = { preparationStopped = true }
        var result: Bool?
        handle.whenQueued { result = $0 }
        var stopped: [String] = []
        XCTAssertTrue(handle.cancel(isActive: { $0 == "active" }, stop: { stopped.append($0) }))
        XCTAssertEqual(stopped, ["active"])
        XCTAssertTrue(preparationStopped)
        XCTAssertEqual(result, false)
        handle.finishedQueuing(true)
        XCTAssertEqual(result, false)
    }

    func testQuickSetupReflectsPairingAndPermissionsIndependently() {
        var model = SettingsModel()
        model.notificationsAuthorized = false
        XCTAssertTrue(QuickSetupReadiness(model).needsPairing)
        XCTAssertFalse(QuickSetupReadiness(model).ready)
        XCTAssertFalse(QuickSetupReadiness(model).notificationsAllowed)
        model.trustedDevices = [TrustedDeviceInfo(id: "test", name: "Pixel")]
        model.setup.permissions = [PermissionStatus(permission: .localNetwork, system: .allowed, needed: true)]
        XCTAssertFalse(QuickSetupReadiness(model).needsPairing)
        XCTAssertFalse(QuickSetupReadiness(model).ready)
        model.notificationsAuthorized = true
        XCTAssertTrue(QuickSetupReadiness(model).ready)
    }

    func testFinishingSetupOpensTheMenuBarOrTheRequestedSettings() {
        XCTAssertEqual(SetupFinishDestination.resolve(requestedSettings: false, menuBarIconHidden: false), .menuBarPanel)
        XCTAssertEqual(SetupFinishDestination.resolve(requestedSettings: true, menuBarIconHidden: false), .settings)
        XCTAssertEqual(SetupFinishDestination.resolve(requestedSettings: false, menuBarIconHidden: true), .settings)
    }

    func testAwayStatusExplainsUnavailableAndUnconfiguredService() {
        XCTAssertTrue(connectStatusText(ConnectDisplay(), enabled: true).contains("Not available"))
        var display = ConnectDisplay(available: true)
        XCTAssertTrue(connectStatusText(display, enabled: true).contains("no Continoid service"))
        XCTAssertEqual(connectStatusText(display, enabled: false), "Off. Tailscale still works.")
        display.controlConfigured = true
        display.running = true
        display.presence = "online"
        XCTAssertTrue(connectStatusText(display, enabled: true).contains("other networks"))
    }

    func testInstallerRangesResumeAndRejectInvalidRequests() {
        XCTAssertEqual(LocalPairingPage.installerRange("bytes=10-", size: 30), 10..<30)
        XCTAssertEqual(LocalPairingPage.installerRange("bytes=5-14", size: 30), 5..<15)
        XCTAssertEqual(LocalPairingPage.installerRange("bytes=-5", size: 30), 25..<30)
        XCTAssertEqual(LocalPairingPage.installerRange("bytes=5-999", size: 30), 5..<30)
        for invalid in ["bytes=30-40", "bytes=5-4", "bytes=0-0,3-4", "bytes=-0", "parts=0-30"] {
            XCTAssertNil(LocalPairingPage.installerRange(invalid, size: 30), invalid)
        }
    }

    func testPairingPageUsesThePhoneLanguageAndPreservesTheActions() {
        XCTAssertEqual(LocalPairingPage.language("en-US;q=0.4, ru-RU;q=0.9", fallback: "en"), "ru")
        XCTAssertEqual(LocalPairingPage.language("ru;q=0, en", fallback: "ru"), "en")
        XCTAssertEqual(LocalPairingPage.language("de-AT", fallback: "ru"), "ru")
        let html = LocalPairingPage.pairingHTML(language: "ru", host: "192.168.1.3", port: 42458,
                                                deviceID: "device", installerPath: "/token/android.apk")
        XCTAssertTrue(html.contains(#"lang="ru""#))
        XCTAssertTrue(html.contains("Сопряжение"))
        XCTAssertTrue(html.contains(#"href="/token/android.apk""#))
        XCTAssertTrue(html.contains("continoid://lan-pair?host=192.168.1.3&amp;port=42458&amp;device=device"))
    }

    func testCopyingFilesDoesNotImplyClipboardSharing() {
        XCTAssertEqual(SetupTyped.match("I only want to copy files from my phone").map(\.id), ["files"])
        XCTAssertEqual(Set(SetupTyped.match("copy my files and share the clipboard").map(\.id)), ["files", "clipboard"])
        XCTAssertEqual(SetupTyped.match("скопировать фото с телефона").map(\.id), ["files"])
    }

    func testMetadataAndPhotoSizeHaveIndependentSendLabels() {
        var options = SendOptimization.default
        XCTAssertEqual(options.imageMode, .original)
        XCTAssertTrue(OptimizationLabel.chip(options, saving: nil).contains("photo location"))
        options.stripLocation = false
        XCTAssertEqual(options.imageMode, .original)
        XCTAssertEqual(OptimizationLabel.chip(options, saving: nil), "Original")
        options.imageMode = .optimize
        XCTAssertFalse(options.stripLocation)
    }

    func testPermissionInventoryIncludesScreenRecordingAndContacts() {
        var needs = PermissionNeeds()
        XCTAssertFalse(needs.needed(.screenRecording))
        XCTAssertFalse(needs.needed(.contacts))
        needs.shareMacScreen = true
        needs.macContacts = true
        XCTAssertTrue(needs.needed(.screenRecording))
        XCTAssertTrue(needs.needed(.contacts))
        let entries = SettingsSearchRegistry.entries(SettingsModel())
        XCTAssertTrue(entries.contains { $0.card == .permissions && $0.title == SetupPermission.screenRecording.name })
        XCTAssertTrue(entries.contains { $0.card == .permissions && $0.title == SetupPermission.contacts.name })
    }

    func testCodeModelExplainsVersionAndBuildSeparately() {
        var display = CodeModelDisplay(available: false)
        display.unavailableReason = .diagnose(supported: false)
        XCTAssertTrue(CodeModelText.detail(display).contains("macOS 13.3"))
        display.unavailableReason = .diagnose(supported: true)
        XCTAssertTrue(CodeModelText.detail(display).contains("This build"))
        XCTAssertTrue(CodeModelText.detail(display).contains("device"))
    }

    func testSyncChooserGroupsEveryAvailableSettingExactlyOnce() {
        let visible = SyncChoicesView.groups.flatMap(\.1).filter { SyncKey.listedOnMac.contains($0) }
        XCTAssertEqual(Set(visible), Set(SyncKey.listedOnMac))
        XCTAssertEqual(visible.count, Set(visible).count)
    }

    func testUpdatesOverviewRequiresASuccessfulCheck() {
        func entry(_ state: PeerUpdateState, date: Date?) -> UpdatePlanEntry {
            UpdatePlanEntry(id: "mac", name: "This Mac", isLocal: true, app: nil, build: nil, channel: .stable,
                            kind: .upToDate, lastCheckedAt: date, reportedState: state)
        }
        XCTAssertEqual(UpdateOverviewText.current(entry(.current, date: nil)), "Not checked yet")
        XCTAssertTrue(UpdateOverviewText.current(entry(.current, date: Date())).contains("Up to date"))
        XCTAssertTrue(UpdateOverviewText.current(entry(.checking, date: nil)).contains("Checking"))
        XCTAssertFalse(UpdateOverviewText.current(entry(.failed, date: Date())).contains("Up to date"))
    }

    func testBrowserStatusDistinguishesTheConnectorFromTheExtension() {
        var display = BrowserSupportDisplay()
        display.enabled = true
        display.browsers = ["Firefox"]
        let text = BrowserSupportText.subtitle(display)
        XCTAssertTrue(text.contains("Mac connector ready for Firefox"))
        XCTAssertTrue(text.contains("extension separately"))
    }

    func testDiagnosticsSaveReportsAnErrorAndRetriesAtTheChosenDestination() throws {
        let folder = try temporaryFolder()
        let destination = folder.appendingPathComponent("report.json")
        let report = Data("{}".utf8)
        var choices = [folder, destination]
        var errors: [Error] = []
        DiagnosticsFileExport.save(report, chooseLocation: { choices.isEmpty ? nil : choices.removeFirst() },
                                   showError: { errors.append($0) })
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(try Data(contentsOf: destination), report)
        XCTAssertTrue(choices.isEmpty)
    }
}
