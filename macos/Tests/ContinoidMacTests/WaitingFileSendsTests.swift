import Foundation
import XCTest
@testable import ContinoidMac

final class WaitingFileSendsTests: XCTestCase {
    @MainActor
    func testQueueKeepsItsTargetAndDispatchStateAcrossReloads() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("test.txt")
        try Data("queued file".utf8).write(to: file)
        let journal = directory.appendingPathComponent("waiting.json")
        let store = WaitingFileSends(fileURL: journal)
        var item = try await WaitingFileSend.capture(urls: [file], deviceID: "phone-a", name: "test.txt", optimization: nil)
        XCTAssertTrue(store.replace([item]))
        let loaded = try XCTUnwrap(WaitingFileSends(fileURL: journal).entries.first)
        XCTAssertEqual(loaded.deviceID, "phone-a")
        XCTAssertFalse(loaded.dispatchAttempted)
        let resolved = try await loaded.resolve()
        XCTAssertEqual(resolved.urls.first?.lastPathComponent, file.lastPathComponent)
        XCTAssertTrue(resolved.isCurrent)
        item.dispatchAttempted = true
        XCTAssertTrue(store.replace([item]))
        XCTAssertEqual(WaitingFileSends(fileURL: journal).entries.first?.dispatchAttempted, true)
        XCTAssertTrue(store.replace([]))
        XCTAssertTrue(WaitingFileSends(fileURL: journal).entries.isEmpty)
    }

    @MainActor
    func testFullQueueWithLargeBookmarksSurvivesReload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = root.appendingPathComponent("waiting.json")
        let store = WaitingFileSends(fileURL: journal)
        let bookmarks = Array(repeating: Data(repeating: 0, count: 1_600), count: 100)
        let created = Date()
        let entries = (0..<50).map { index in
            WaitingFileSend(id: String(index), deviceID: "phone-a", name: "100 files", bookmarks: bookmarks,
                            optimization: nil, created: created)
        }

        XCTAssertTrue(store.replace(entries))
        let persisted = try Data(contentsOf: journal)
        XCTAssertGreaterThan(persisted.count, 4 * 1024 * 1024)
        let reopened = WaitingFileSends(fileURL: journal)
        XCTAssertEqual(reopened.entries.map(\.id), entries.map(\.id))
        XCTAssertEqual(reopened.entries.last?.bookmarks, bookmarks)
    }

    func testPeerTurningOffFilesCannotCancelOtherPhonesOrWaitingRows() {
        var live = FileTransferRow(id: "active", name: "file", status: "Sending", active: true,
                                   startedAt: Date(), deviceID: "phone-a")
        XCTAssertTrue(live.shouldCancelWhenFilesDisabled(on: "phone-a"))
        XCTAssertFalse(live.shouldCancelWhenFilesDisabled(on: "phone-b"))
        live.waitingForPeer = true
        XCTAssertFalse(live.shouldCancelWhenFilesDisabled(on: "phone-a"))
    }

    func testReplacementAfterDispatchBeforeOfferIsRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("old".utf8).write(to: url)
        let identity = try SendFileIdentity(url)
        try Data("new".utf8).write(to: url, options: .atomic)
        XCTAssertThrowsError(try OutgoingFileTransfer(url: url, transferID: "file", cancellation: FileCancellationToken(),
                                                       identity: identity)) {
            XCTAssertEqual($0 as? FileSendError, .changed)
        }
    }

    func testReplacementEditsSymlinksAndFolderChangesRequireReselection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("folder/subfolder")
        let file = folder.appendingPathComponent("test.txt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func capture(_ source: URL) async throws -> WaitingFileSend {
            try await WaitingFileSend.capture(urls: [source], deviceID: "phone", name: "test", optimization: nil)
        }
        func rejected(_ entry: WaitingFileSend) async {
            do { _ = try await entry.resolve(); XCTFail("Must not send changed content") } catch {}
        }
        try Data("original".utf8).write(to: file)
        let queued = try await capture(file)
        let batch = try await capture(root.appendingPathComponent("folder"))
        let verified = try await queued.resolve()
        XCTAssertTrue(verified.isCurrent)
        let other = root.appendingPathComponent("other.txt")
        try FileManager.default.moveItem(at: file, to: other)
        try Data("different".utf8).write(to: file)
        XCTAssertFalse(verified.isCurrent)
        await rejected(queued)
        await rejected(batch)
        let sameInode = try await capture(file)
        try Data("same size".utf8).write(to: file)
        await rejected(sameInode)
        let directorySwap = try await capture(file)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        await rejected(directorySwap)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        await rejected(directorySwap)
        var legacy = try await capture(other)
        legacy.fingerprints = nil
        await rejected(legacy)
    }

    @MainActor
    func testUnavailableSourceAcrossRestartCannotResolveAndCancellationFailureIsReported() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("original")
        let journal = root.appendingPathComponent("queue")
        try Data("content".utf8).write(to: file)
        let item = try await WaitingFileSend.capture(urls: [file], deviceID: "a", name: "original", optimization: nil)
        XCTAssertTrue(WaitingFileSends(fileURL: journal).replace([item]))
        try FileManager.default.removeItem(at: file)
        let reopened = WaitingFileSends(fileURL: journal)
        let loaded = try XCTUnwrap(reopened.entries.first)
        do {
            _ = try await loaded.resolve()
            XCTFail("An unavailable source must never be dispatched")
        } catch {}
        // Make an atomic journal write impossible, even under a privileged test runner.
        try FileManager.default.removeItem(at: journal)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        XCTAssertFalse(reopened.remove([item.id]) { _ in XCTFail("Cannot report a durable cancellation") })
        XCTAssertEqual(reopened.entries.map(\.id), [item.id])
    }

    @MainActor
    func testTrustReadFailureKeepsQueueAndExplicitCancellationSurvivesRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = root.appendingPathComponent("waiting.json")
        let store = WaitingFileSends(fileURL: journal)
        let now = Date()
        func entry(_ id: String, age: TimeInterval = 0) -> WaitingFileSend {
            WaitingFileSend(id: id, deviceID: id, name: id, bookmarks: [], optimization: nil, created: now.addingTimeInterval(-age))
        }
        let entries = [entry("a"), entry("b"), entry("forgotten"), entry("expired", age: WaitingFileSend.lifetime)]
        XCTAssertTrue(store.replace(entries))
        var cancelled = Set<String>()
        func cancel(_ ids: Set<String>) {
            XCTAssertTrue(store.remove(ids) { id in
                XCTAssertFalse(WaitingFileSends(fileURL: journal).entries.contains { $0.id == id })
                cancelled.insert(id)
            })
        }
        cancel(store.discardedIDs(at: now, trusted: nil))
        XCTAssertEqual(cancelled, ["expired"])
        cancel(store.discardedIDs(at: now, trusted: ["a", "b"]))
        XCTAssertEqual(cancelled, ["expired", "forgotten"])
        XCTAssertEqual(WaitingFileSends(fileURL: journal).entries.map(\.id), ["a", "b"])
        cancel(Set(store.entries.map(\.id)))
        XCTAssertEqual(cancelled, ["a", "b", "expired", "forgotten"])
        XCTAssertTrue(WaitingFileSends(fileURL: journal).entries.isEmpty)
    }
}
