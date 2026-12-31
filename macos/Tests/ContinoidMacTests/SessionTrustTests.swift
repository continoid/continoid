import CryptoKit
import Foundation
import Network
import XCTest
@testable import ContinoidMac

/// Reconnects, pairings, and Forget against the saved keys (`SessionTrust.swift`), using real sessions,
/// real handshake crypto, and a pairing file in a temporary directory. Nothing opens a real connection.
final class SessionTrustTests: XCTestCase {
    private let macID = "11111111-0000-4000-8000-000000000001"
    private let phoneID = "a1b2c3d4-0000-4000-8000-000000000002"
    private let otherID = "a1b2c3d4-0000-4000-8000-000000000003"
    private var directory: URL!
    private var trust: SessionTrust!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("continoid-session-trust-\(UUID().uuidString)", isDirectory: true)
        trust = SessionTrust(devices: savedDevices(), sessions: SessionRegistry<Session>(localDeviceID: macID))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Reads the pairing file the way a fresh launch would.
    private func savedDevices() -> MacTrustRegistry {
        MacTrustRegistry(store: MacPairingStore(directory: directory, keychain: FakeKeychain()), migrating: [])
    }

    private func publicKey(_ key: P256.Signing.PrivateKey) -> String { key.publicKey.x963Representation.base64EncodedString() }

    private func remember(_ key: P256.Signing.PrivateKey, as id: String? = nil) {
        XCTAssertTrue(trust.devices.remember(deviceID: id ?? phoneID, name: "Phone", identityKey: publicKey(key)))
    }

    private func newSession() -> Session {
        Session(connection: NWConnection(host: "127.0.0.1", port: 9, using: .tcp), peerName: "Phone")
    }

    /// An inbound session after offer/answer (and reveal if `code`), with this Mac already locally confirmed.
    private func offered(code: Bool, protocolVersion: Int64 = 2) throws -> Session {
        let trusted = trust.devices.identityKey(for: phoneID) != nil
        XCTAssertEqual(PairingRules.inboundOffer(trusted: trusted, committed: code, remoteProtocol: protocolVersion, armed: code),
                       .answer(chargesLimiter: code))
        let phone = P256.KeyAgreement.PrivateKey()
        let mac = P256.KeyAgreement.PrivateKey()
        let current = newSession()
        current.id = UUID().uuidString.lowercased()
        current.remoteDeviceID = phoneID
        current.remoteProtocol = protocolVersion
        current.privateKey = mac
        current.localEphemeralKey = mac.publicKey.x963Representation.base64EncodedString()
        current.remoteEphemeralKey = phone.publicKey.x963Representation.base64EncodedString()
        if code {
            current.remoteCommitment = SessionSecurity.commitment(sessionID: current.id, publicKey: current.remoteEphemeralKey)
        }
        let material = try pairingMaterial(
            privateKey: mac,
            remoteKey: current.remoteEphemeralKey,
            sessionID: current.id,
            sasKeys: code ? (current.remoteEphemeralKey, current.localEphemeralKey) : nil
        )
        current.code = material.code
        current.pairingKey = material.key
        if protocolVersion >= 2 { current.envelopeKey = SessionSecurity.envelopeKey(sessionKey: material.key) }
        XCTAssertEqual(PairingRules.autoConfirms(trusted: trusted, current.position), !code)
        if code { current.token = UUID().uuidString.lowercased() }
        current.localConfirmed = true
        trust.sessions.addPending(current, initiatedLocally: false)
        return current
    }

    private func transcript(_ current: Session) -> Data {
        Data(["continoid-auth-v1", current.id, current.remoteWireID, macID, current.remoteEphemeralKey, current.localEphemeralKey]
            .joined(separator: "\0").utf8)
    }

    private func confirm(_ current: Session, with key: P256.Signing.PrivateKey, deviceID: String? = nil) throws -> PairingMessage {
        let sender = deviceID ?? current.remoteWireID
        let identityKey = publicKey(key)
        return PairingMessage(
            kind: "pairing.confirm",
            sessionId: current.id,
            deviceId: sender,
            identityKey: identityKey,
            proof: confirmationProof(key: try XCTUnwrap(current.pairingKey), sessionID: current.id, deviceID: sender, identityKey: identityKey),
            signature: try key.signature(for: transcript(current)).derRepresentation.base64EncodedString()
        )
    }

    private func deliver(_ message: PairingMessage, to current: Session) -> Bool {
        do { try trust.takeConfirm(message, in: current, transcript: transcript(current)) } catch { return false }
        guard trust.mayFinish(current) else { return false }
        return trust.save(current)
    }

    private func assertNothingSaved(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(trust.devices.identityKey(for: phoneID), "a record was saved", file: file, line: line)
        XCTAssertTrue(savedDevices().devices.isEmpty, "the pairing file has a record", file: file, line: line)
    }

    func testIdentityAllowedRules() {
        XCTAssertTrue(SessionSecurity.identityAllowed(saved: "key", received: "key", showedCode: false))
        XCTAssertFalse(SessionSecurity.identityAllowed(saved: "key", received: "other", showedCode: false))
        XCTAssertFalse(SessionSecurity.identityAllowed(saved: nil, received: "key", showedCode: false))
        XCTAssertTrue(SessionSecurity.identityAllowed(saved: nil, received: "key", showedCode: true))
        XCTAssertFalse(SessionSecurity.identityAllowed(saved: "key", received: "other", showedCode: true))
    }

    func testAReconnectWithTheSavedKeyConnects() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        for version in [Int64(1), 2] {
            let current = try offered(code: false, protocolVersion: version)
            XCTAssertTrue(deliver(try confirm(current, with: key), to: current), "protocol \(version)")
            XCTAssertEqual(savedDevices().identityKey(for: phoneID), publicKey(key))
        }
    }

    func testAReconnectWithAnotherKeyCloses() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        let current = try offered(code: false)
        XCTAssertFalse(deliver(try confirm(current, with: P256.Signing.PrivateKey()), to: current))
        XCTAssertEqual(current.failure, .identityChanged)
        XCTAssertEqual(savedDevices().identityKey(for: phoneID), publicKey(key))
    }

    func testAReconnectNeedsTheSavedKeyAfterForget() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        let current = try offered(code: false)
        _ = trust.forget(phoneID)
        XCTAssertFalse(deliver(try confirm(current, with: key), to: current), "the session stayed open")
        XCTAssertEqual(current.dropReason, "not_trusted")
        XCTAssertEqual(current.failure, .invalid)
        assertNothingSaved()
    }

    func testAReconnectWithAnotherKeyAfterForgetCloses() throws {
        remember(P256.Signing.PrivateKey())
        let current = try offered(code: false)
        _ = trust.forget(phoneID)
        XCTAssertFalse(deliver(try confirm(current, with: P256.Signing.PrivateKey()), to: current), "the session stayed open")
        XCTAssertEqual(current.dropReason, "not_trusted")
        assertNothingSaved()
    }

    func testTheSavedKeyIsCheckedAgainBeforeSaving() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        let forgotten = try offered(code: false)
        try trust.takeConfirm(try confirm(forgotten, with: key), in: forgotten, transcript: transcript(forgotten))
        _ = trust.forget(phoneID)
        XCTAssertFalse(trust.mayFinish(forgotten))
        XCTAssertFalse(trust.save(forgotten))
        assertNothingSaved()

        remember(key)
        let replaced = try offered(code: false)
        try trust.takeConfirm(try confirm(replaced, with: key), in: replaced, transcript: transcript(replaced))
        let newKey = P256.Signing.PrivateKey()
        remember(newKey)
        XCTAssertFalse(trust.mayFinish(replaced))
        XCTAssertFalse(trust.save(replaced))
        XCTAssertEqual(savedDevices().identityKey(for: phoneID), publicKey(newKey))
    }

    func testAPairingWithACodeSavesANewDeviceAndAllowsRePairingAfterForget() throws {
        let key = P256.Signing.PrivateKey()
        let first = try offered(code: true)
        XCTAssertTrue(deliver(try confirm(first, with: key), to: first))
        XCTAssertEqual(savedDevices().identityKey(for: phoneID), publicKey(key))

        _ = trust.forget(phoneID)
        let newKey = P256.Signing.PrivateKey()
        let again = try offered(code: true)
        XCTAssertTrue(deliver(try confirm(again, with: newKey), to: again))
        XCTAssertEqual(savedDevices().identityKey(for: phoneID), publicKey(newKey))
    }

    func testAPairingWithACodeKeepsTheSavedKey() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        let same = try offered(code: true)
        XCTAssertTrue(deliver(try confirm(same, with: key), to: same))
        let other = try offered(code: true)
        XCTAssertFalse(deliver(try confirm(other, with: P256.Signing.PrivateKey()), to: other))
        XCTAssertEqual(other.failure, .identityChanged)
        XCTAssertEqual(savedDevices().identityKey(for: phoneID), publicKey(key))
    }

    func testUppercaseWireIDIsVerifiedAgainstLowercaseSavedRecord() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        let current = try offered(code: false)
        current.wireRemoteDeviceID = phoneID.uppercased()
        XCTAssertTrue(deliver(try confirm(current, with: key), to: current))
        XCTAssertEqual(savedDevices().identityKey(for: phoneID), publicKey(key))
    }

    func testRememberIfDoesNotRecreateForgottenDeviceOrOverwriteChangedKey() {
        let key = P256.Signing.PrivateKey()
        let identity = publicKey(key)
        remember(key)
        XCTAssertTrue(trust.devices.rememberIf(deviceID: phoneID, name: "Renamed", identityKey: identity) { $0 == identity })
        XCTAssertEqual(savedDevices().devices.first?.name, "Renamed")

        let other = publicKey(P256.Signing.PrivateKey())
        XCTAssertFalse(trust.devices.rememberIf(deviceID: phoneID, name: "Other", identityKey: other) { $0 == other })
        XCTAssertEqual(savedDevices().identityKey(for: phoneID), identity)

        _ = trust.forget(phoneID)
        XCTAssertFalse(trust.devices.rememberIf(deviceID: phoneID, name: "Ghost", identityKey: identity) { $0 == identity })
        assertNothingSaved()
    }

    func testForgetClosesEveryWaitingSessionThatNamesTheDevice() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        remember(P256.Signing.PrivateKey(), as: otherID)
        let waiting = try offered(code: false)
        let prompted = try offered(code: true)
        let dialled = newSession()
        dialled.dialDeviceID = phoneID.uppercased()
        trust.sessions.addPending(dialled, initiatedLocally: true)
        let selectedBeforeAnswer = newSession()
        selectedBeforeAnswer.pairingTargetDeviceID = phoneID.uppercased()
        trust.sessions.addPending(selectedBeforeAnswer, initiatedLocally: true)
        let tunnelled = newSession()
        tunnelled.tunnel = ConnectTunnel(id: "t", port: 9, token: "", exporter: "", route: "direct", relay: nil, quicClient: true, peer: phoneID)
        trust.sessions.addPending(tunnelled, initiatedLocally: true)
        let other = newSession()
        other.dialDeviceID = otherID
        trust.sessions.addPending(other, initiatedLocally: true)
        let unnamed = newSession()
        trust.sessions.addPending(unnamed, initiatedLocally: false)

        let closed = trust.forget(phoneID)
        XCTAssertEqual(closed.map(ObjectIdentifier.init), [waiting, prompted, dialled, selectedBeforeAnswer, tunnelled].map(ObjectIdentifier.init))
        XCTAssertNotNil(trust.devices.identityKey(for: otherID))
    }

    func testResetBlocksReconnectsAndNewPairingsBeforeRelaunch() throws {
        let key = P256.Signing.PrivateKey()
        remember(key)
        let reconnect = try offered(code: false)
        let pairing = try offered(code: true)
        try trust.takeConfirm(try confirm(reconnect, with: key), in: reconnect, transcript: transcript(reconnect))
        try trust.takeConfirm(try confirm(pairing, with: key), in: pairing, transcript: transcript(pairing))

        trust.devices.beginReset()

        XCTAssertNil(trust.devices.identityKey(for: phoneID))
        XCTAssertTrue(trust.devices.devices.isEmpty)
        XCTAssertFalse(trust.mayFinish(reconnect))
        XCTAssertFalse(trust.mayFinish(pairing))
        XCTAssertFalse(trust.save(pairing))
        XCTAssertThrowsError(try trust.takeConfirm(try confirm(reconnect, with: key), in: reconnect, transcript: transcript(reconnect)))
    }
}
