import CryptoKit
import Foundation

/// Where pairing sessions meet the saved keys: taking `pairing.confirm`, saving the device, and forgetting it.
/// Kept separate from `PairingCoordinator` so tests run it directly against real sessions and a pairing store.
struct SessionTrust {
    let devices: MacTrustRegistry
    let sessions: SessionRegistry<Session>

    /// Checks `pairing.confirm`'s identity key against the saved one, then verifies its proof and signature over `transcript`.
    /// Throws when the session must close, recording the failure/drop reason on `current`.
    func takeConfirm(_ message: PairingMessage, in current: Session, transcript: Data) throws {
        guard !devices.resetStarted, message.sessionId == current.id,
              let pairingKey = current.pairingKey,
              let remoteID = message.deviceId,
              remoteID == current.remoteWireID,
              let identityKey = message.identityKey,
              let proof = message.proof,
              let signature = message.signature else { throw PairingError.invalidMessage }
        let saved = devices.identityKey(for: current.remoteDeviceID)
        guard SessionSecurity.identityAllowed(saved: saved, received: identityKey, showedCode: current.showedCode) else {
            current.failure = saved == nil ? .invalid : .identityChanged
            if !current.showedCode { current.dropReason = "not_trusted" }
            throw PairingError.invalidMessage
        }
        current.failure = .codeRejected
        guard verifyConfirmationProof(
                proof,
                key: pairingKey,
                sessionID: current.id,
                deviceID: remoteID,
                identityKey: identityKey
              ),
              Self.verifySignature(signature, identityKey: identityKey, data: transcript)
        else { throw PairingError.invalidMessage }
        current.failure = nil
        current.remoteIdentityKey = identityKey
        current.remoteConfirmed = true
    }

    /// Re-checks the saved key right before authentication finishes and trust is written: the record may have been
    /// forgotten or replaced after `pairing.confirm` arrived.
    func mayFinish(_ current: Session) -> Bool {
        guard !devices.resetStarted, let identityKey = current.remoteIdentityKey else { return false }
        return SessionSecurity.identityAllowed(
            saved: devices.identityKey(for: current.remoteDeviceID),
            received: identityKey,
            showedCode: current.showedCode
        )
    }

    /// Saves the device for a session both ends confirmed. A session without a code never creates a new record.
    func save(_ current: Session) -> Bool {
        guard let identityKey = current.remoteIdentityKey else { return false }
        return devices.rememberIf(deviceID: current.remoteDeviceID, name: current.peerName, identityKey: identityKey) { saved in
            SessionSecurity.identityAllowed(saved: saved, received: identityKey, showedCode: current.showedCode)
        }
    }

    /// Removes the device's saved record and returns all pending sessions that name it (by offer/answer, local dial,
    /// or tunnel peer) so the caller can close them.
    func forget(_ deviceID: String) -> [Session] {
        devices.remove(deviceID: deviceID)
        let id = deviceID.lowercased()
        return sessions.pendingSessions.filter { $0.namesDevice(id) }
    }

    private static func verifySignature(_ value: String, identityKey: String, data: Data) -> Bool {
        guard let publicData = Data(base64Encoded: identityKey),
              let signatureData = Data(base64Encoded: value),
              let publicKey = try? P256.Signing.PublicKey(x963Representation: publicData),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: signatureData) else { return false }
        return publicKey.isValidSignature(signature, for: data)
    }
}
