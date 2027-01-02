import Foundation
import Network
import XCTest
@testable import ContinoidMac

final class PrivateFramesTests: XCTestCase {
    private func fixture() throws -> [String: String] {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../protocol/test-vectors/private-v3.json")
        return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: path))
    }

    func testDiscoveryRotatesWithoutLosingTrustedName() throws {
        let v = try fixture()
        let alias = v["alias"]!
        let me = DiscoveryContact(id: v["device"]!, name: "Private laptop", key: v["publicKey"]!)
        XCTAssertEqual(me.fingerprint(alias), v["fingerprint"])
        let attrs = DiscoveryTXTRecord.attributes(for: me, alias: alias)
        XCTAssertNil(attrs["id"])
        XCTAssertEqual(attrs["name"], Data("Mac · 6a7b".utf8))
        XCTAssertNotEqual(attrs["pairfp"], DiscoveryTXTRecord.attributes(for: me, alias: UUID().uuidString)["pairfp"])
        let raw = DiscoveryTXTRecord.parse(serviceName: "Continoid", attributes: attrs)
        XCTAssertNil(raw.deviceIDHint)
        let matched = raw.resolved(using: [me])
        XCTAssertEqual(matched.deviceIDHint, me.id)
        XCTAssertEqual(matched.deviceNameHint, me.name)
        XCTAssertEqual(matched.resolved(using: []), raw)
        XCTAssertNil(raw.resolved(using: [DiscoveryContact(id: me.id, name: me.name, key: "wrong")]).deviceIDHint)
    }

    func testSharedRecordsAndHandshakeBoundary() throws {
        let v = try fixture()
        let key = Data(base64Encoded: v["key"]!)!
        let confirm = Data(base64Encoded: v["confirm"]!)!
        let fast = Data(base64Encoded: v["binary"]!)!
        var reader = ProtocolFrameReader()
        reader.append(Data("{\"kind\":\"pairing.answer\",\"sessionId\":\"vector\",\"protocolVersion\":3}\n".utf8) + confirm.prefix(5))
        XCTAssertEqual(try reader.next()?.protocolVersion, 3)
        reader.channel = PrivateFrames(key: key, initiator: false)
        XCTAssertNil(try reader.nextFrame())
        reader.append(confirm.dropFirst(5))
        XCTAssertEqual(try reader.next()?.kind, "pairing.confirm")
        reader.channel = PrivateFrames(key: key, initiator: true)
        reader.append(fast)
        XCTAssertThrowsError(try reader.nextFrame())
        reader.binaryAllowed = true
        reader.append(fast)
        guard case let .binary(kind, body) = try reader.nextFrame() else { return XCTFail() }
        XCTAssertEqual(kind, 1)
        XCTAssertEqual(body, Data("abc".utf8))
    }

    func testNoPlaintextFallbackReflectionOrTampering() throws {
        let key = Data(repeating: 4, count: 32)
        let sender = PrivateFrames(key: key, initiator: true)
        let receiver = PrivateFrames(key: key, initiator: false)
        let data = Data("{\"kind\":\"clipboard.update\",\"sessionId\":\"123\"}".utf8)
        let record = try sender.seal(data)
        XCTAssertNil(record.range(of: Data("clipboard.update".utf8)))
        XCTAssertNotEqual(try sender.seal(data), record)
        var reader = ProtocolFrameReader()
        reader.channel = receiver
        for byte in record.dropLast() {
            reader.append(Data([byte]))
            XCTAssertNil(try reader.nextFrame())
        }
        reader.append(record.suffix(1))
        XCTAssertEqual(try reader.next()?.kind, "clipboard.update")
        var flipped = record
        flipped[flipped.count - 1] ^= 1
        for invalid in [data + Data([10]), flipped, Data([0xc3, 0, 255, 255, 255, 255]), try receiver.seal(data),
                        try sender.seal(data + Data([10]) + data)] {
            var bad = ProtocolFrameReader()
            bad.channel = receiver
            bad.append(invalid)
            XCTAssertThrowsError(try bad.nextFrame())
        }
    }

    func testLegacyWireAndMonotonicPin() throws {
        let s = Session(connection: NWConnection(host: "127.0.0.1", port: 9999, using: .tcp), peerName: "peer")
        s.envelopeKey = Data(repeating: 1, count: 32)
        XCTAssertEqual(s.negotiatedVersion, 2)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let pins = ProtocolPins(defaults: defaults)
        s.channel = PrivateFrames(key: s.envelopeKey!, initiator: true)
        pins.pin("peer", version: s.negotiatedVersion)
        s.channel = nil
        pins.pin("peer", version: s.negotiatedVersion)
        XCTAssertEqual(pins.pinned("peer"), 3)
        XCTAssertLessThan(s.negotiatedVersion, pins.pinned("peer"))
        pins.remove("peer")
        XCTAssertEqual(pins.pinned("peer"), 1)
        XCTAssertLessThan(SessionTier.socket, .bluetooth)
        XCTAssertLessThan(SessionTier.bluetooth, .lan)
    }
}
