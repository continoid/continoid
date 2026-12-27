import Darwin
import Foundation
import XCTest
@testable import ContinoidMac

final class FeaturesReviewFixesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("continoid-features-fixes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    // MARK: - FolderScanner & FolderSendSession FIFO safety

    func testFolderHasherAndSenderRejectFIFOWithoutBlocking() throws {
        let fifo = root.appendingPathComponent("pipe")
        XCTAssertEqual(Darwin.mkfifo(fifo.path, 0o600), 0)
        let regular = root.appendingPathComponent("ok.txt")
        try Data("hello".utf8).write(to: regular)

        let scan = FolderScan(
            root: root,
            displayName: "root",
            rootName: "root",
            options: FolderScanOptions(),
            entries: [
                ManifestEntry(type: .file, path: "pipe", size: 0, sha256: nil, modified: nil),
                ManifestEntry(type: .file, path: "ok.txt", size: 5, sha256: nil, modified: nil),
            ],
            sources: [fifo, regular]
        )

        let hashDone = expectation(description: "hash returns without blocking on FIFO")
        var hashed: FolderScan?
        DispatchQueue.global().async {
            hashed = FolderHasher.hash(scan)
            hashDone.fulfill()
        }
        wait(for: [hashDone], timeout: 2.0)

        let result = try XCTUnwrap(hashed)
        XCTAssertEqual(result.skipped.unreadable, 1)
        XCTAssertEqual(result.entries.map(\.path), ["ok.txt"])
        XCTAssertEqual(result.fileCount, 1)
        XCTAssertEqual(result.totalSize, 5)

        let openDone = expectation(description: "sender open rejects FIFO without blocking")
        var rejectedAsInvalid = false
        var readRegular: Data?
        DispatchQueue.global().async {
            let source = DiskFolderFileSource(sources: [fifo, regular])
            do {
                _ = try source.open(entry: 0)
            } catch PairingError.invalidMessage {
                rejectedAsInvalid = true
            } catch {
                rejectedAsInvalid = false
            }
            if let reader = try? source.open(entry: 1) {
                readRegular = try? reader.read(upTo: 64)
                reader.close()
            }
            openDone.fulfill()
        }
        wait(for: [openDone], timeout: 2.0)

        XCTAssertTrue(rejectedAsInvalid)
        XCTAssertEqual(readRegular, Data("hello".utf8))
    }

    // MARK: - PhoneScreen pendingReveals hygiene

    @MainActor
    func testPhoneScreenCapsPendingRevealsAndIgnoresStaleApproval() throws {
        var now = Date(timeIntervalSince1970: 1_000_000)
        var sent: [(device: String, kind: String, payload: [String: Any])] = []
        var completions: [(String, (Bool) -> Void)] = []
        let presenter = FakeScreenPresenter()
        let screen = PhoneScreen(defaults: nil, clock: { now })
        screen.send = { device, kind, payload in
            sent.append((device, kind, payload))
            return true
        }
        screen.presenter = presenter
        screen.requireReveal = { deviceID, _, _, completion in
            completions.append((deviceID, completion))
        }

        let key = Data(repeating: 9, count: 32)
        let firstID = "11111111-1111-4111-8111-111111111111"
        let secondID = "22222222-2222-4222-8222-222222222222"
        let requestedID = "33333333-3333-4333-8333-333333333333"

        func startPayload(streamID: String, requestID: String? = nil) -> Data {
            var payload: [String: Any] = [
                "version": 1, "streamId": streamID, "sequence": 1,
                "codec": "h264", "width": 720, "height": 1600, "fps": 30, "bitrate": 4_000_000,
            ]
            if let requestID { payload["requestId"] = requestID }
            return try! JSONSerialization.data(withJSONObject: payload)
        }

        // First unrequested start waits for Touch ID; second from same device is refused without re-prompting.
        screen.receiveStart(startPayload(streamID: firstID), from: "a", phoneName: "Pixel", key: key, sessionID: "s1")
        screen.receiveStart(startPayload(streamID: secondID), from: "a", phoneName: "Pixel", key: key, sessionID: "s1")
        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(sent.last?.kind, "screen.stop")
        XCTAssertEqual(sent.last?.payload["streamId"] as? String, secondID)
        XCTAssertEqual(sent.last?.payload["reason"] as? String, "closed")

        // A requested stream opens while the older unrequested reveal is still pending.
        let reqID = try XCTUnwrap(screen.request(from: "a", phoneName: "Pixel"))
        screen.receiveStart(startPayload(streamID: requestedID, requestID: reqID), from: "a", phoneName: "Pixel", key: key, sessionID: "s1")
        XCTAssertEqual(screen.streams["a"]?.streamID, requestedID)
        XCTAssertTrue(sent.contains { $0.kind == "screen.stop" && ($0.payload["streamId"] as? String) == firstID })

        // Approving the stale reveal must not replace or kill the newer active stream.
        now = now.addingTimeInterval(1)
        completions[0].1(true)
        XCTAssertEqual(screen.streams["a"]?.streamID, requestedID)
        XCTAssertEqual(presenter.opened.count, 1)
    }

    @MainActor
    func testPhoneScreenPendingRevealStopRequiresMatchingKey() throws {
        var revealCompletion: ((Bool) -> Void)?
        var sent: [(device: String, kind: String, payload: [String: Any])] = []
        let screen = PhoneScreen(defaults: nil)
        screen.send = { device, kind, payload in
            sent.append((device, kind, payload))
            return true
        }
        let presenter = FakeScreenPresenter()
        screen.presenter = presenter
        screen.requireReveal = { _, _, _, completion in revealCompletion = completion }

        let keyA = Data(repeating: 1, count: 32)
        let keyB = Data(repeating: 2, count: 32)
        let streamID = "44444444-4444-4444-8444-444444444444"
        let start = try JSONSerialization.data(withJSONObject: [
            "version": 1, "streamId": streamID, "sequence": 1,
            "codec": "h264", "width": 720, "height": 1600, "fps": 30, "bitrate": 4_000_000,
        ])
        screen.receiveStart(start, from: "a", phoneName: "Pixel", key: keyA, sessionID: "s1")

        let stop = try JSONSerialization.data(withJSONObject: screenStopPayload(streamID: streamID, sequence: 2, reason: .user))
        let wrongKey = try ContinoidMac.encrypt(stop, key: keyB)
        screen.receiveStream(kind: "screen.stop", nonce: wrongKey.nonce, ciphertext: wrongKey.ciphertext, from: "a")

        // Wrong-key stop must not drop the pending reveal; matching-key stop must.
        let rightKey = try ContinoidMac.encrypt(stop, key: keyA)
        screen.receiveStream(kind: "screen.stop", nonce: rightKey.nonce, ciphertext: rightKey.ciphertext, from: "a")
        revealCompletion?(true)
        XCTAssertNil(screen.streams["a"])
        XCTAssertTrue(sent.isEmpty)
    }

    // MARK: - BrowserTab bounded stdout overflow

    func testRunBoundedScriptReturnsNilOnOverflowEvenWithZeroExit() {
        let overflow = runBoundedScript(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%09000d", "0"],
            limit: 8192,
            timeout: 5
        )
        XCTAssertNil(overflow)

        let ok = runBoundedScript(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["https://example.com\n"],
            limit: 8192,
            timeout: 5
        )
        XCTAssertEqual(ok, "https://example.com")
    }

    // MARK: - SmsStore safeName & legacy cleanup

    func testSmsStoreHashesNonUUIDsAndCleansUpLegacyFilesOnDelete() throws {
        let dir = root.appendingPathComponent("Messages", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = SmsStore(directory: dir)

        let uuid = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        XCTAssertEqual(store.fileURL(uuid).lastPathComponent, "\(uuid.lowercased()).json")

        let urlA = store.fileURL("a_b")
        let urlB = store.fileURL("ab")
        XCTAssertTrue(urlA.lastPathComponent.hasPrefix("p-"))
        XCTAssertTrue(urlB.lastPathComponent.hasPrefix("p-"))
        XCTAssertNotEqual(urlA, urlB)

        // New writes go to the hashed URL; delete removes both new and legacy non-UUID filenames.
        XCTAssertTrue(store.save(SmsCache(), for: "a_b"))
        let legacyCache = dir.appendingPathComponent("ab.json")
        let legacyManage = dir.appendingPathComponent("ab.manage.json")
        try Data("{}".utf8).write(to: legacyCache)
        try Data("{}".utf8).write(to: legacyManage)

        store.delete("a_b")
        XCTAssertFalse(FileManager.default.fileExists(atPath: urlA.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyCache.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyManage.path))

        // Punctuation-only IDs mapped to "phone" in legacy releases.
        let legacyFallback = dir.appendingPathComponent("phone.json")
        let legacyFallbackManage = dir.appendingPathComponent("phone.manage.json")
        try Data("{}".utf8).write(to: legacyFallback)
        try Data("{}".utf8).write(to: legacyFallbackManage)
        store.delete("!!!")
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyFallback.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyFallbackManage.path))
    }

    // MARK: - PhoneCamera status reflects actual clipboard write

    @MainActor
    func testPhoneCameraStatusIsSavedWhenCopyIsSkipped() throws {
        let camera = PhoneCamera(defaults: nil)
        camera.send = { _, _ in true }
        camera.setCopyToClipboard(true)
        var pasteboardCallbacks = 0
        camera.onPasteboardWritten = { _ in pasteboardCallbacks += 1 }
        camera.copyImage = { _ in /* Simulate skipped oversized image without writing pasteboard. */ }

        let requestID = try XCTUnwrap(camera.request(from: "a", phoneName: "Pixel"))
        camera.photoArrived(root.appendingPathComponent("huge.jpg"), requestID: requestID, from: "a", phoneName: "Pixel")

        XCTAssertEqual(pasteboardCallbacks, 0)
        XCTAssertEqual(camera.status, "Photo from Pixel saved")
    }

    // MARK: - ShareAndServices bounded alert buttons

    @MainActor
    func testChooseNumberAlertUsesPopUpWhenMoreThanFourNumbers() {
        let fourNumbers = (1...4).map { MacContactNumber(address: "+1555000000\($0)", label: "Line \($0)") }
        let fourAlert = ContinoidAppDelegate.makeNumberChoiceAlert(
            for: MacContact(id: "c1", name: "Alex", numbers: fourNumbers)
        )
        XCTAssertNil(fourAlert.popup)
        XCTAssertEqual(fourAlert.alert.buttons.count, 5)

        let fiveNumbers = (1...4).map { MacContactNumber(address: "+1555000000\($0)", label: "Mobile") } + [
            MacContactNumber(address: "+15550000001", label: "Mobile"),
        ]
        let fiveAlert = ContinoidAppDelegate.makeNumberChoiceAlert(
            for: MacContact(id: "c2", name: "Alex", numbers: fiveNumbers)
        )
        XCTAssertEqual(fiveAlert.alert.buttons.count, 2)
        XCTAssertNotNil(fiveAlert.popup)
        XCTAssertTrue(fiveAlert.alert.accessoryView === fiveAlert.popup)
        XCTAssertEqual(fiveAlert.popup?.numberOfItems, 5, "duplicate labels must keep distinct menu items")
    }
}

@MainActor
private final class FakeScreenPresenter: PhoneScreenPresenter {
    var opened: [String] = []
    func open(deviceID: String, phoneName: String, width: Int, height: Int, controllable: Bool, stillFrames: Bool,
              onClose: @escaping () -> Void) -> ScreenDisplaySink? {
        opened.append(deviceID)
        return nil
    }
    func update(deviceID: String, stats: ScreenStats) {}
    func resize(deviceID: String, width: Int, height: Int) {}
    func bringToFront(deviceID: String) {}
    func close(deviceID: String, message: String?) {}
    func updateControl(deviceID: String, control: PhoneControlView) {}
}
