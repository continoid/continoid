import Foundation
import Network
import XCTest
@testable import ContinoidMac

final class ReliabilityTests: XCTestCase {
    func testPanelProbeDoesNotExtendTheDeadlineOnRepeatedOpens() {
        let clock = ManualClock()
        let probe = LANResponseProbe()
        var pings = 0, timeouts = 0
        func open() {
            probe.start(clock: clock, stillSilent: { true }, ping: { pings += 1 }, timeout: { timeouts += 1 })
        }
        open()
        clock.advance(by: 1)
        open()
        XCTAssertEqual(pings, 1)
        clock.advance(by: 1)
        XCTAssertEqual(pings, 2)
        open()
        clock.advance(by: 6)
        XCTAssertEqual(pings, 2)
        XCTAssertEqual(timeouts, 1)
    }

    func testPanelProbeStopsWhenBusyReplacedOrResponsiveDuringEitherWait() {
        for time in [0.0, 1, 4] {
            let clock = ManualClock()
            let probe = LANResponseProbe()
            var eligible = time > 0
            var pings = 0
            probe.start(clock: clock, stillSilent: { eligible }, ping: { pings += 1 }, timeout: { XCTFail("Unexpected close") })
            clock.advance(by: time)
            eligible = false
            clock.advance(by: 10)
            XCTAssertEqual(pings, time == 0 ? 0 : time < 2 ? 1 : 2)
        }
    }

    func testMalformedAndOversizedFramesAreRejected() throws {
        XCTAssertThrowsError(try decodeProtocolMessage(Data("{}".utf8)))
        XCTAssertThrowsError(try decodeProtocolMessage(Data(repeating: 0x78, count: maximumProtocolFrameBytes + 1)))
        let longSession = Data((#"{"kind":"features.update","sessionId":""# + String(repeating: "x", count: 129) + #""}"#).utf8)
        XCTAssertThrowsError(try decodeProtocolMessage(longSession))
        let valid = Data(#"{"kind":"features.update","sessionId":"session"}"#.utf8)
        XCTAssertEqual(try decodeProtocolMessage(valid).kind, "features.update")
    }

    func testReconnectBackoffFollowsThePolicy() {
        // 2 s, 5 s, 15 s, 30 s, then every 60 s during the first hour; every 10 minutes after.
        XCTAssertEqual((0...6).map { ReconnectPolicy.delay(afterAttempts: $0, elapsed: 0) }, [2, 5, 15, 30, 60, 60, 60])
        XCTAssertEqual(ReconnectPolicy.delay(afterAttempts: 40, elapsed: 3_599), 60)
        XCTAssertEqual(ReconnectPolicy.delay(afterAttempts: 40, elapsed: 3_600), 600)
        XCTAssertEqual(ReconnectPolicy.delay(afterAttempts: -1, elapsed: 0), 2)
    }

    func testDropReasonsAreShortTokens() {
        XCTAssertEqual(connectionDropReason(.posix(.ECONNRESET)), "reset_by_peer")
        XCTAssertEqual(connectionDropReason(.posix(.ETIMEDOUT)), "timed_out")
        XCTAssertEqual(connectionDropReason(.posix(.EHOSTUNREACH)), "host_unreachable")
        XCTAssertEqual(connectionDropReason(.posix(.EPERM)), "posix_1")
    }

    func testHeartbeatTimeoutRequiresNegotiatedSupport() {
        let now = Date(timeIntervalSince1970: 100)
        XCTAssertFalse(heartbeatExpired(supported: false, lastReceivedAt: .distantPast, now: now))
        XCTAssertFalse(heartbeatExpired(supported: true, lastReceivedAt: Date(timeIntervalSince1970: 80), now: now))
        XCTAssertTrue(heartbeatExpired(supported: true, lastReceivedAt: Date(timeIntervalSince1970: 70), now: now))
    }

    func testLocalNetworkPermissionErrorsAreRecognized() {
        XCTAssertTrue(localNetworkPermissionDenied(.posix(.EACCES)))
        XCTAssertTrue(localNetworkPermissionDenied(.dns(-65570)))
        XCTAssertFalse(localNetworkPermissionDenied(.posix(.ECONNREFUSED)))
    }

    func testInterruptedTransferBecomesHistoryEntry() {
        let transfer = FileTransferRow(
            id: "transfer",
            name: "file",
            status: "Receiving",
            active: true,
            startedAt: Date(timeIntervalSince1970: 1),
            retryable: false
        )

        let recovered = recoverInterruptedTransfers([transfer.id: transfer])

        XCTAssertFalse(recovered[transfer.id]!.active)
        XCTAssertEqual(recovered[transfer.id]!.status, "Transfer interrupted; reconnect to retry")
    }
}
