import CryptoKit
import Foundation

/// Record layer over both existing wire encodings. Distinct keys keep the two
/// directions independent, including while confirming the peer identity.
struct PrivateFrames {
    static let version: Int64 = 3
    static let marker: UInt8 = 0xC3
    static let overhead = 12 + 16
    private let outbound: SymmetricKey
    private let inbound: SymmetricKey

    init(key: Data, initiator: Bool) {
        func derive(_ sender: Bool) -> SymmetricKey {
            let label = "continoid-frame-v3/" + (sender ? "initiator" : "responder")
            let tag = HMAC<SHA256>.authenticationCode(for: Data(label.utf8), using: SymmetricKey(data: key))
            return SymmetricKey(data: Data(tag))
        }
        outbound = derive(initiator)
        inbound = derive(!initiator)
    }

    func seal(_ data: Data) throws -> Data {
        guard let body = try AES.GCM.seal(data, using: outbound).combined else { throw PairingError.invalidMessage }
        var result = Data([Self.marker, 0])
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { result.append(contentsOf: $0) }
        result.append(body)
        return result
    }

    func open(_ body: Data, binaryAllowed: Bool) throws -> ProtocolFrame {
        let data = try AES.GCM.open(AES.GCM.SealedBox(combined: body), using: inbound)
        if data.first == FastFrame.marker {
            guard binaryAllowed, data.count > FastFrame.headerBytes, data.count <= FastFrame.headerBytes + FastFrame.maximumBody,
                  data[2..<6].reduce(0, { $0 << 8 | Int($1) }) == data.count - FastFrame.headerBytes else {
                throw PairingError.invalidMessage
            }
            return .binary(kind: data[1], body: Data(data.dropFirst(FastFrame.headerBytes)))
        }
        guard !data.contains(0x0A) else { throw PairingError.invalidMessage }
        return .message(try decodeProtocolMessage(data))
    }
}
