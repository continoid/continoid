import XCTest
@testable import ContinoidMac

final class TetherEnhancementsTests: XCTestCase {
    func testDecodeBatteryStatusDetailsLeniently() {
        let valid = """
        {"level":64,"isCharging":true,"plugged":true,"source":"ac","currentMa":2800,"voltageMv":4100,"powerMw":11480,"chargerMw":30000,"tempDeciC":320,"timeToFullMin":48}
        """.data(using: .utf8)!
        let decoded = decodeBatteryStatus(valid)
        XCTAssertEqual(decoded?.level, 64)
        XCTAssertEqual(decoded?.plugged, true)
        XCTAssertEqual(decoded?.source, "ac")
        XCTAssertEqual(decoded?.powerMw, 11_480)
        XCTAssertEqual(decoded?.tempDeciC, 320)
        XCTAssertEqual(decoded?.timeToFullMin, 48)

        let badOptional = """
        {"level":40,"isCharging":false,"source":"solar","powerMw":-5,"voltageMv":9000,"timeToEmptyMin":99999}
        """.data(using: .utf8)!
        let lenient = decodeBatteryStatus(badOptional)
        XCTAssertEqual(lenient?.level, 40)
        XCTAssertNil(lenient?.source)
        XCTAssertNil(lenient?.powerMw)
        XCTAssertNil(lenient?.voltageMv)
        XCTAssertNil(lenient?.timeToEmptyMin)
    }

    func testBatteryAlertTrackerPlugAndSlowCharger() {
        var tracker = BatteryAlertTracker()
        let thresholds = BatteryAlertThresholds(low: 20, full: 100, plugAlerts: true, slowChargerWatts: 10)

        // First reading establishes baseline without noisy plug alert.
        XCTAssertNil(tracker.update(
            status: RemoteBatteryStatus(level: 50, isCharging: false, plugged: false),
            thresholds: thresholds,
            now: 10
        ))
        // Plugging in fires .plugged.
        XCTAssertEqual(tracker.update(
            status: RemoteBatteryStatus(level: 50, isCharging: true, plugged: true, powerMw: 4_500),
            thresholds: thresholds,
            now: 20
        ), .plugged)
        // First slow reading starts timer.
        XCTAssertNil(tracker.update(
            status: RemoteBatteryStatus(level: 50, isCharging: true, plugged: true, powerMw: 4_500),
            thresholds: thresholds,
            now: 25
        ))
        // Too early (< 180 s).
        XCTAssertNil(tracker.update(
            status: RemoteBatteryStatus(level: 51, isCharging: true, plugged: true, powerMw: 4_500),
            thresholds: thresholds,
            now: 199
        ))
        // Sustained 180 s below 10 W triggers .slow once.
        XCTAssertEqual(tracker.update(
            status: RemoteBatteryStatus(level: 52, isCharging: true, plugged: true, powerMw: 4_500),
            thresholds: thresholds,
            now: 206
        ), .slow)
        XCTAssertNil(tracker.update(
            status: RemoteBatteryStatus(level: 53, isCharging: true, plugged: true, powerMw: 4_500),
            thresholds: thresholds,
            now: 400
        ))
        // Unplugging fires .unplugged and resets slow memory.
        XCTAssertEqual(tracker.update(
            status: RemoteBatteryStatus(level: 53, isCharging: false, plugged: false),
            thresholds: thresholds,
            now: 410
        ), .unplugged)
        XCTAssertFalse(tracker.slowShown)

        XCTAssertEqual(formatBatteryDuration(minutes: 42), "42m")
        XCTAssertEqual(formatBatteryDuration(minutes: 120), "2h")
        XCTAssertEqual(formatBatteryDuration(minutes: 95), "1h 35m")
    }

    func testCallDeclineSmsProtocol() {
        let reqID = "550e8400-e29b-41d4-a716-446655440000"
        let request = CallDeclineSmsRequest(requestId: reqID, notificationId: "call-1", message: "  Call you back  ")
        XCTAssertNotNil(request.encoded())
        XCTAssertNil(CallDeclineSmsRequest(requestId: reqID, notificationId: "call-1", message: "   ").encoded())
        XCTAssertNil(CallDeclineSmsRequest(requestId: reqID, notificationId: "call-1", message: String(repeating: "a", count: 321)).encoded())

        let resultData = """
        {"version":1,"requestId":"\(reqID)","notificationId":"call-1","declined":true,"smsSent":false,"reason":"mystery"}
        """.data(using: .utf8)!
        let decoded = CallDeclineSmsResult.decode(resultData)
        XCTAssertEqual(decoded?.declined, true)
        XCTAssertEqual(decoded?.smsSent, false)
        XCTAssertEqual(decoded?.reason, .failed)
    }
}
