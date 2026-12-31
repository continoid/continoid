import Foundation

/// Continoid Protocol v1 decoding shared by the session and the tests: framing, nesting, replay and the
/// payload decoders that `protocol/test-vectors/protocol-v1.json` pins for both platforms. The rules
/// are in docs/protocol-contract.md.

/// The deepest JSON nesting a frame may have (the outer object counts as 1).
let maximumProtocolJSONDepth = 32

/// True when `data` is one strict RFC 8259 JSON object nested at most `maxDepth` deep. JSONSerialization
/// alone also takes a trailing comma, which Android's decoder rejects; both platforms check this first so
/// they accept exactly the same frames (Android: isStrictJsonObject in ProtocolDecoding.kt).
/// When `uniqueKeys` is true, duplicate keys at any depth are also rejected in the same single scan.
func isStrictJSONObject(_ data: Data, maxDepth: Int = maximumProtocolJSONDepth, uniqueKeys: Bool = false) -> Bool {
    var parser = StrictJSON(bytes: [UInt8](data), maxDepth: maxDepth, checkDuplicateKeys: uniqueKeys)
    return parser.objectDocument()
}

/// True when `data` (already verified as a strict JSON object) has no duplicate keys in any JSON object.
func hasNoDuplicateJSONKeys(_ data: Data) -> Bool {
    struct Frame {
        let keySetIndex: Int?
        var expectingKey: Bool
    }
    let bytes = [UInt8](data)
    var stack: [Frame] = []
    var keySets: [Set<String>] = []
    var index = 0
    while index < bytes.count {
        let byte = bytes[index]
        switch byte {
        case 0x22:
            let start = index
            var hasEscape = false
            index += 1
            while index < bytes.count {
                if bytes[index] == 0x5C {
                    hasEscape = true
                    index += 2
                    continue
                }
                if bytes[index] == 0x22 { break }
                index += 1
            }
            guard index < bytes.count else { return false }
            if let lastIndex = stack.indices.last,
               let keySetIndex = stack[lastIndex].keySetIndex,
               stack[lastIndex].expectingKey {
                let key: String?
                if !hasEscape {
                    key = String(bytes: bytes[(start + 1)..<index], encoding: .utf8)
                } else {
                    key = (try? JSONSerialization.jsonObject(with: Data(bytes[start...index]), options: .fragmentsAllowed)) as? String
                }
                guard let key, keySets[keySetIndex].insert(key).inserted else {
                    return false
                }
                stack[lastIndex].expectingKey = false
            }
        case 0x7B:
            stack.append(Frame(keySetIndex: keySets.count, expectingKey: true))
            keySets.append([])
        case 0x5B:
            stack.append(Frame(keySetIndex: nil, expectingKey: false))
        case 0x7D, 0x5D:
            guard let frame = stack.popLast(), (byte == 0x7D) == (frame.keySetIndex != nil) else { return false }
            if frame.keySetIndex != nil {
                keySets.removeLast()
            }
        case 0x2C:
            if let lastIndex = stack.indices.last, stack[lastIndex].keySetIndex != nil {
                stack[lastIndex].expectingKey = true
            }
        default:
            break
        }
        index += 1
    }
    return stack.isEmpty
}

/// Decodes a bounded strict JSON object without duplicate keys at any depth.
func decodeStrictProtocolJSONObject(_ data: Data, maxBytes: Int) -> [String: Any]? {
    guard data.count <= maxBytes,
          String(data: data, encoding: .utf8) != nil,
          isStrictJSONObject(data, uniqueKeys: true),
          let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        return nil
    }
    return object
}

func isCanonicalProtocolUUID(_ value: Any?) -> String? {
    guard let raw = value as? String,
          raw.count == 36,
          raw.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#,
                    options: .regularExpression) != nil else {
        return nil
    }
    return raw.lowercased()
}

func containsProtocolControlCharacters(_ text: String) -> Bool {
    text.unicodeScalars.contains { $0.properties.generalCategory == .control }
}

private struct StrictJSON {
    let bytes: [UInt8]
    let maxDepth: Int
    let checkDuplicateKeys: Bool
    var index = 0
    var depth = 0
    var lastStringHadEscape = false

    init(bytes: [UInt8], maxDepth: Int, checkDuplicateKeys: Bool = false) {
        self.bytes = bytes
        self.maxDepth = maxDepth
        self.checkDuplicateKeys = checkDuplicateKeys
    }

    mutating func objectDocument() -> Bool {
        skipSpace()
        guard peek == 0x7B, value() else { return false }
        skipSpace()
        return index == bytes.count
    }

    private var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

    private mutating func skipSpace() {
        while let byte = peek, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { index += 1 }
    }

    private mutating func value() -> Bool {
        skipSpace()
        switch peek {
        case 0x7B: return container(close: 0x7D, object: true)
        case 0x5B: return container(close: 0x5D, object: false)
        case 0x22: return string()
        case 0x74: return literal("true")
        case 0x66: return literal("false")
        case 0x6E: return literal("null")
        default: return number()
        }
    }

    private mutating func container(close: UInt8, object: Bool) -> Bool {
        depth += 1
        guard depth <= maxDepth else { return false }
        index += 1
        skipSpace()
        if peek == close {
            index += 1
            depth -= 1
            return true
        }
        var seen: Set<String>? = (object && checkDuplicateKeys) ? [] : nil
        while true {
            skipSpace()
            if object {
                let keyStart = index
                guard string() else { return false }
                if seen != nil {
                    guard let key = decodeKey(from: keyStart, to: index, hasEscape: lastStringHadEscape),
                          seen!.insert(key).inserted else { return false }
                }
                skipSpace()
                guard peek == 0x3A else { return false }
                index += 1
            }
            guard value() else { return false }
            skipSpace()
            switch peek {
            case 0x2C: index += 1
            case close:
                index += 1
                depth -= 1
                return true
            default: return false
            }
        }
    }

    private func decodeKey(from start: Int, to end: Int, hasEscape: Bool) -> String? {
        if !hasEscape {
            return String(bytes: bytes[(start + 1)..<(end - 1)], encoding: .utf8)
        }
        return (try? JSONSerialization.jsonObject(with: Data(bytes[start..<end]), options: .fragmentsAllowed)) as? String
    }

    private mutating func literal(_ word: String) -> Bool {
        let expected = Array(word.utf8)
        guard index + expected.count <= bytes.count, Array(bytes[index..<index + expected.count]) == expected else { return false }
        index += expected.count
        return true
    }

    private func isDigit(_ byte: UInt8?) -> Bool { byte.map { (0x30...0x39).contains($0) } ?? false }

    private mutating func number() -> Bool {
        let start = index
        if peek == 0x2D { index += 1 }
        if peek == 0x30 {
            index += 1
        } else if let byte = peek, (0x31...0x39).contains(byte) {
            while isDigit(peek) { index += 1 }
        } else {
            return false
        }
        if peek == 0x2E {
            index += 1
            guard isDigit(peek) else { return false }
            while isDigit(peek) { index += 1 }
        }
        if peek == 0x65 || peek == 0x45 {
            index += 1
            if peek == 0x2B || peek == 0x2D { index += 1 }
            guard isDigit(peek) else { return false }
            while isDigit(peek) { index += 1 }
        }
        return index > start
    }

    private mutating func string() -> Bool {
        guard peek == 0x22 else { return false }
        lastStringHadEscape = false
        index += 1
        while let byte = peek {
            index += 1
            switch byte {
            case 0x22: return true
            case 0x00..<0x20: return false
            case 0x5C:
                lastStringHadEscape = true
                switch peek {
                case 0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74: index += 1
                case 0x75:
                    guard let unit = hex() else { return false }
                    if (0xDC00...0xDFFF).contains(unit) { return false }
                    if (0xD800...0xDBFF).contains(unit) {
                        guard peek == 0x5C else { return false }
                        index += 1
                        guard let low = hex(), (0xDC00...0xDFFF).contains(low) else { return false }
                    }
                default: return false
                }
            default: break
            }
        }
        return false
    }

    /// After a backslash: `uXXXX`, returning the code unit.
    private mutating func hex() -> Int? {
        guard peek == 0x75, index + 5 <= bytes.count,
              let unit = Int(String(decoding: bytes[index + 1..<index + 5], as: UTF8.self), radix: 16),
              bytes[index + 1..<index + 5].allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x46).contains($0) || (0x61...0x66).contains($0) })
        else { return nil }
        index += 5
        return unit
    }
}

/// Decodes one frame (without its LF) into a message, or throws when the frame must close the session:
/// empty or over 65,536 bytes, nested deeper than 32, not a JSON object, `kind` missing or over 64 bytes,
/// `sessionId` missing, over 128 bytes or empty (except in `pairing.cancel`), or an envelope field of the
/// wrong type. Unknown fields are ignored; an empty optional string counts as absent.
func decodeProtocolMessage(_ data: Data) throws -> PairingMessage {
    guard !data.isEmpty, data.count <= maximumProtocolFrameBytes, isStrictJSONObject(data, uniqueKeys: true),
          let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        throw PairingError.invalidMessage
    }
    func string(_ key: String) throws -> String? {
        switch object[key] {
        case nil, is NSNull: return nil
        case let value as String: return value
        default: throw PairingError.invalidMessage
        }
    }
    func optional(_ key: String) throws -> String? { try string(key).flatMap { $0.isEmpty ? nil : $0 } }
    guard let kind = try string("kind"), !kind.isEmpty, kind.utf8.count <= 64,
          let sessionId = try string("sessionId"), sessionId.utf8.count <= 128,
          !sessionId.isEmpty || kind == "pairing.cancel" else {
        throw PairingError.invalidMessage
    }
    var sequence: Int64?
    switch object["sequence"] {
    case nil, is NSNull: sequence = nil
    case let value:
        guard let integer = jsonInteger(value) else { throw PairingError.invalidMessage }
        sequence = Int64(integer)
    }
    var protocolVersion: Int64?
    switch object["protocolVersion"] {
    case nil, is NSNull: protocolVersion = nil
    case let value:
        guard let integer = jsonInteger(value) else { throw PairingError.invalidMessage }
        protocolVersion = Int64(integer)
    }
    return PairingMessage(
        kind: kind,
        sessionId: sessionId,
        deviceId: try optional("deviceId"),
        deviceName: try optional("deviceName"),
        publicKey: try optional("publicKey"),
        identityKey: try optional("identityKey"),
        proof: try optional("proof"),
        signature: try optional("signature"),
        messageId: try optional("messageId"),
        nonce: try optional("nonce"),
        ciphertext: try optional("ciphertext"),
        transferId: try optional("transferId"),
        sequence: sequence,
        targetDeviceId: try optional("targetDeviceId"),
        commitment: try optional("commitment"),
        protocolVersion: protocolVersion,
        tag: try optional("tag"),
        reason: try boundedReason(optional("reason"))
    )
}

/// `reason` in pairing.cancel is at most 32 bytes; a longer one closes the session like any bad envelope field.
private func boundedReason(_ value: String?) throws -> String? {
    guard let value else { return nil }
    guard value.utf8.count <= 32 else { throw PairingError.invalidMessage }
    return value
}

/// One frame from the connection: a JSON message, or a binary frame (draft files_fast_draft1) with its kind and
/// body, still encrypted.
enum ProtocolFrame {
    case message(PairingMessage)
    case binary(kind: UInt8, body: Data)
}

/// Splits the byte stream of one connection into frames. A frame ends at LF; one CR before the LF is
/// dropped. A partial frame over the frame limit is an error, so memory stays bounded.
///
/// Once the session is authenticated, `binaryAllowed` also reads binary frames (FastTransfer.swift): a frame that
/// starts with the 0xB1 marker carries its kind and a 32-bit body length instead of ending at LF. Bodies over
/// `FastFrame.maximumBody` are an error. Without the flag the reader behaves exactly as before.
struct ProtocolFrameReader {
    private var storage = Data()
    /// Where the next frame starts in `storage`; consumed bytes are dropped when no complete frame is left.
    private var head = 0
    /// Bytes after `head` already searched for LF, so a long partial frame is not searched again on every read.
    private var searched = 0
    var binaryAllowed = false

    /// The bytes not yet returned as frames.
    var buffer: Data { storage.suffix(from: storage.startIndex + head) }

    mutating func append(_ data: Data) { storage.append(data) }

    /// The next complete JSON frame, or nil when no complete frame is buffered. Throws for a malformed frame.
    mutating func next() throws -> PairingMessage? {
        while let frame = try nextFrame() {
            if case let .message(message) = frame { return message }
        }
        return nil
    }

    /// The next complete frame of either form, or nil when none is buffered. Throws for a malformed frame (which is
    /// consumed first, as before).
    mutating func nextFrame() throws -> ProtocolFrame? {
        let available = storage.count - head
        guard available > 0 else {
            compact()
            return nil
        }
        let start = storage.startIndex + head
#if !CONTINOID_APP_STORE
        if binaryAllowed && storage[start] == FastFrame.marker {
            guard available >= FastFrame.headerBytes else {
                compact()
                return nil
            }
            let length = storage[(start + 2)..<(start + 6)].reduce(0) { $0 << 8 | Int($1) }
            guard length >= 1, length <= FastFrame.maximumBody else { throw PairingError.invalidMessage }
            guard available >= FastFrame.headerBytes + length else {
                compact()
                return nil
            }
            let kind = storage[start + 1]
            let body = storage.subdata(in: (start + FastFrame.headerBytes)..<(start + FastFrame.headerBytes + length))
            head += FastFrame.headerBytes + length
            searched = 0
            return .binary(kind: kind, body: body)
        }
#endif
        guard let newline = storage[(start + searched)...].firstIndex(of: 0x0A) else {
            searched = available
            guard !overLimit else { throw PairingError.invalidMessage }
            compact()
            return nil
        }
        var line = storage.subdata(in: start..<newline)
        head = newline - storage.startIndex + 1
        searched = 0
        if line.last == 0x0D { line.removeLast() }
        return .message(try decodeProtocolMessage(line))
    }

    private mutating func compact() {
        guard head > 0 else { return }
        storage.removeSubrange(storage.startIndex..<(storage.startIndex + head))
        head = 0
    }

    /// The buffered partial frame is already over the limit.
    /// One byte over is allowed only for the CR that may end the frame.
    var overLimit: Bool {
        let available = storage.count - head
        guard available > maximumProtocolFrameBytes else { return false }
        let start = storage.startIndex + head
#if !CONTINOID_APP_STORE
        if binaryAllowed && storage[start] == FastFrame.marker { return false }
#endif
        return storage[start...].firstIndex(of: 0x0A) == nil && available > maximumProtocolFrameBytes + (storage.last == 0x0D ? 1 : 0)
    }
}

/// The last `capacity` accepted message IDs of one session, oldest evicted first.
struct ReplayWindow {
    let capacity: Int
    private var ids = Set<String>()
    private var order: [String] = []
    private var head = 0

    init(capacity: Int = 256) { self.capacity = capacity }

    var count: Int { ids.count }

    /// False for an ID already in the window; otherwise remembers it.
    mutating func accept(_ id: String) -> Bool {
        guard ids.insert(id).inserted else { return false }
        order.append(id)
        if ids.count > capacity {
            ids.remove(order[head])
            head += 1
            // Compact now and then so the order list stays bounded too.
            if head >= capacity {
                order.removeFirst(head)
                head = 0
            }
        }
        return true
    }
}

#if !CONTINOID_APP_STORE
// MARK: Payloads

/// What a received features.update means for the session.
enum FeatureStateDecoding: Equatable {
    /// Close the session: not JSON, no `features` map, a missing original key or a non-boolean known key.
    case invalid
    /// A version this client does not know: keep the session and the previous state.
    case ignored
    /// The peer's feature map. `drafts` holds the boolean draft keys this client knows.
    case state(features: [ContinoidFeature: Bool], drafts: [String: Bool])
}

/// Draft feature keys this client reads from features.update.
/// Files 2.0 (BrowseMessages.swift): the Mac reads files_browse_draft1 (the phone serves browsing); it reads
/// folders_receive_draft1 too, so both platforms decode the golden vectors alike, though only phones act on it.
/// Update all (UpdateAllProtocol.swift) adds updates_draft1, then screen sharing screen_draft1, text messages sms_draft1
/// settings sync settings_sync_draft1, fast transfers files_fast_draft1 and files_resume_draft1, codes from email email_codes_draft1 and
/// the six agent device keys, then codes_detect_draft1 (last). Android has the same list in the same order.
let knownDraftFeatureKeys = ["device_presence_draft1", "share_receive_draft1", clipboardFilesFeatureKey, foldersFeatureKey, placesFeatureKey, smsCodesFeatureKey,
                             foldersReceiveFeatureKey, filesBrowseFeatureKey,
                             // Automation (v0.9). Connection health has no key (no wire change).
                             macActionsFeatureKey, linksOpenFeatureKey, focusSyncFeatureKey, cameraFeatureKey,
                             updatesFeatureKey,
                             // Screen sharing (v0.9), view only.
                             screenFeatureKey,
                             // Text messages (SmsProtocol.swift).
                             smsFeatureKey,
                             // Settings sync (v0.10, SettingsSync.swift).
                             settingsSyncFeatureKey,
                             // Connect anywhere (ConnectProtocol.swift).
                             connectFeatureKey,
                             // Fast transfers (FastTransfer.swift), then resuming files (FileResume.swift).
                             filesFastFeatureKey, FileResume.featureKey,
                             // Codes from email (CodeCards.swift, docs/codes-from-email.md).
                             emailCodesFeatureKey,
                             // Agent devices (AgentsMirror.swift, docs/protocol.md "Draft: agent devices"), last. Only
                             // agents_mirror_draft1 means something between a phone and this Mac.
                             agentFeatureKey, agentNotifyFeatureKey, agentAskFeatureKey, agentClipboardRequestFeatureKey,
                             agentCodesFeatureKey, agentsMirrorFeatureKey,
                             // Detect codes (docs/mesh-and-codes.md), after the agent keys.
                             codesDetectFeatureKey, callMediaFeatureKey, notificationRoutingFeatureKey,
                             // Calls window (DialerProtocol.swift), last.
                             dialerFeatureKey]

func decodeFeatureState(_ plaintext: Data) -> FeatureStateDecoding {
    guard isStrictJSONObject(plaintext),
          let object = (try? JSONSerialization.jsonObject(with: plaintext)) as? [String: Any],
          let values = object["features"] as? [String: Any] else { return .invalid }
    guard jsonInteger(object["version"]) == 1 else { return .ignored }
    var features: [ContinoidFeature: Bool] = [:]
    for feature in ContinoidFeature.allCases {
        // A draft key that is also a switch here (Mac actions) reads like every draft key: true only when
        // it is JSON true. Android keeps camera_draft1 as a switch too; both decode it alike.
        if knownDraftFeatureKeys.contains(feature.rawValue) {
            features[feature] = jsonBool(values[feature.rawValue]) == true
            continue
        }
        guard let value = values[feature.rawValue] else {
            if featureEnabledByLegacyPeer(feature) { return .invalid }
            features[feature] = false
            continue
        }
        guard let flag = jsonBool(value) else { return .invalid }
        features[feature] = flag
    }
    var drafts: [String: Bool] = [:]
    for key in knownDraftFeatureKeys { drafts[key] = jsonBool(values[key]) == true }
    return .state(features: features, drafts: drafts)
}

/// One boolean key of a features.update that is not in knownDraftFeatureKeys (handoff_takeover_draft1, which only
/// Macs send): true only when it is JSON true. Kept out of decodeFeatureState so the golden vectors stay as they are.
func decodeFeatureFlag(_ plaintext: Data, _ key: String) -> Bool {
    decodeOptionalFeatureFlag(plaintext, key) == true
}

/// Preserves an explicit false so the UI can tell a disabled feature from an unsupported one.
func decodeOptionalFeatureFlag(_ plaintext: Data, _ key: String) -> Bool? {
    guard let object = (try? JSONSerialization.jsonObject(with: plaintext)) as? [String: Any],
          let values = object["features"] as? [String: Any] else { return nil }
    return jsonBool(values[key])
}

/// A battery.update payload, or nil when malformed or out of range.
func decodeBatteryStatus(_ plaintext: Data) -> RemoteBatteryStatus? {
    guard isStrictJSONObject(plaintext),
          let object = (try? JSONSerialization.jsonObject(with: plaintext)) as? [String: Any],
          let level = jsonInteger(object["level"]), (0...100).contains(level),
          let charging = jsonBool(object["isCharging"]) else { return nil }
    // Edition fields are optional and read leniently: a malformed or unknown value is simply absent,
    // so a newer phone never closes a session with an older Mac.
    let network = (object["network"] as? String).flatMap { ["wifi", "cellular", "ethernet", "vpn", "other"].contains($0) ? $0 : nil }
    let generation = (object["networkGeneration"] as? String).flatMap { ["5g", "4g", "3g", "2g"].contains($0) ? $0 : nil }
    let bars = jsonInteger(object["signalBars"]).flatMap { (0...4).contains($0) ? $0 : nil }
    let dbm = jsonInteger(object["signalDbm"]).flatMap { (-140 ... -40).contains($0) ? $0 : nil }
    let plugged = jsonBool(object["plugged"])
    let source = (object["source"] as? String).flatMap { ["ac", "usb", "wireless", "dock"].contains($0) ? $0 : nil }
    let currentMa = jsonInteger(object["currentMa"]).flatMap { (-20_000...20_000).contains($0) ? $0 : nil }
    let voltageMv = jsonInteger(object["voltageMv"]).flatMap { (2_500...5_000).contains($0) ? $0 : nil }
    let powerMw = jsonInteger(object["powerMw"]).flatMap { (0...250_000).contains($0) ? $0 : nil }
    let chargerMw = jsonInteger(object["chargerMw"]).flatMap { (0...250_000).contains($0) ? $0 : nil }
    let tempDeciC = jsonInteger(object["tempDeciC"]).flatMap { (-200...1_000).contains($0) ? $0 : nil }
    let timeToFullMin = jsonInteger(object["timeToFullMin"]).flatMap { (0...2_880).contains($0) ? $0 : nil }
    let timeToEmptyMin = jsonInteger(object["timeToEmptyMin"]).flatMap { (0...10_080).contains($0) ? $0 : nil }
    return RemoteBatteryStatus(
        level: level,
        isCharging: charging,
        network: network,
        networkGeneration: generation,
        signalBars: bars,
        signalDbm: dbm,
        plugged: plugged,
        source: source,
        currentMa: currentMa,
        voltageMv: voltageMv,
        powerMw: powerMw,
        chargerMw: chargerMw,
        tempDeciC: tempDeciC,
        timeToFullMin: timeToFullMin,
        timeToEmptyMin: timeToEmptyMin
    )
}

/// A clipboard.rich payload, or nil when malformed, empty or over 32 KiB.
func decodeRichClipboard(_ plaintext: Data) -> RichClipboardContent? {
    guard isStrictJSONObject(plaintext),
          let object = (try? JSONSerialization.jsonObject(with: plaintext)) as? [String: Any],
          jsonInteger(object["version"]) == 1,
          let text = object["text"] as? String, let html = object["html"] as? String else { return nil }
    return RichClipboardContent(text: text, html: html)
}

/// A JSON boolean. Numbers (which bridge to NSNumber too) are not booleans.
func jsonBool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
    return number.boolValue
}

#endif
