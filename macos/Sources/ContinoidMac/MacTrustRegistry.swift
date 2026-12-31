import Foundation
import os

struct MacTrustedDevice: Codable, Equatable {
    let id: String
    let name: String
    let identityKey: String
}

/// The phones this Mac trusts, kept in the private pairing file (`MacPairingStore`).
final class MacTrustRegistry {
    private let store: MacPairingStore
    /// Phones forgotten in this run. They stay untrusted even if the pairing file could not be written.
    private var revoked = Set<String>()
    private(set) var resetStarted = false
    static let defaultsMigratedKey = "trust.defaultsMigrated"

    init(store: MacPairingStore = .shared, migrating defaultsStores: [UserDefaults] = [.standard]) {
        self.store = store
        defaultsStores.forEach(migrateDefaults)
    }

    var deviceIDs: Set<String> {
        guard !resetStarted else { return [] }
        return Set(store.contents.map { $0.devices.keys.map { $0.lowercased() } } ?? []).subtracting(revoked)
    }

    private static func preferredOrder(
        _ lhs: (key: String, value: MacTrustedDevice),
        _ rhs: (key: String, value: MacTrustedDevice)
    ) -> Bool {
        let lhsExact = lhs.key == lhs.key.lowercased()
        let rhsExact = rhs.key == rhs.key.lowercased()
        if lhsExact != rhsExact { return lhsExact }
        let lhsIDExact = lhs.value.id == lhs.value.id.lowercased()
        let rhsIDExact = rhs.value.id == rhs.value.id.lowercased()
        if lhsIDExact != rhsIDExact { return lhsIDExact }
        return lhs.key < rhs.key
    }

    var devices: [MacTrustedDevice] {
        guard !resetStarted else { return [] }
        let entries = store.contents?.devices ?? [:]
        let sorted = entries.sorted(by: Self.preferredOrder)
        var seen = Set<String>()
        var result: [MacTrustedDevice] = []
        for (_, device) in sorted {
            let normalized = device.id.lowercased()
            guard !revoked.contains(normalized), seen.insert(normalized).inserted else { continue }
            result.append(device)
        }
        return result.sorted {
            let lhsID = $0.id.lowercased()
            let rhsID = $1.id.lowercased()
            return lhsID == rhsID ? $0.id < $1.id : lhsID < rhsID
        }
    }

    private static func lookupIdentityKey(in entries: [String: MacTrustedDevice], id: String) -> String? {
        if let exact = entries[id]?.identityKey { return exact }
        return entries
            .filter { $0.key.lowercased() == id }
            .min(by: Self.preferredOrder)?
            .value.identityKey
    }

    func identityKey(for deviceID: String) -> String? {
        let id = deviceID.lowercased()
        guard !resetStarted, !revoked.contains(id), let entries = store.contents?.devices else { return nil }
        return Self.lookupIdentityKey(in: entries, id: id)
    }

    @discardableResult
    func remember(deviceID: String, name: String, identityKey: String) -> Bool {
        rememberIf(deviceID: deviceID, name: name, identityKey: identityKey) { _ in true }
    }

    /// Saves the device only when `allowed` approves the currently saved key (`nil` if none or revoked).
    /// Check and mutation happen together inside `store.updateDevices` so a forgotten device cannot be recreated.
    @discardableResult
    func rememberIf(deviceID: String, name: String, identityKey: String, allowed: (String?) -> Bool) -> Bool {
        let id = deviceID.lowercased()
        guard !resetStarted, UUID(uuidString: id) != nil,
              !name.isEmpty,
              Data(base64Encoded: identityKey) != nil else { return false }
        let device = MacTrustedDevice(id: id, name: name, identityKey: identityKey)
        var permitted = false
        let updated = store.updateDevices({ devices in
            let existing = revoked.contains(id) ? nil : Self.lookupIdentityKey(in: devices, id: id)
            guard allowed(existing) else { return }
            permitted = true
            for key in Array(devices.keys) where key.lowercased() == id && key != id {
                devices.removeValue(forKey: key)
            }
            devices[id] = device
        })
        guard updated && permitted else { return false }
        revoked.remove(id)
        return true
    }

    func remove(deviceID: String) {
        guard !resetStarted else { return }
        let id = deviceID.lowercased()
        revoked.insert(id)
        if !store.updateDevices({ devices in
            for key in Array(devices.keys) where key.lowercased() == id {
                devices.removeValue(forKey: key)
            }
        }) {
            Logger(subsystem: ContinoidLog.subsystem, category: "pairing").error("forgetting a phone could not be saved; it stays untrusted until Continoid quits")
        }
    }

    /// The reset owns the disk files. Discard their in-memory trust for the rest of this process.
    func beginReset() { resetStarted = true }

    /// Pre-Keychain versions kept trust in UserDefaults. Read once; a key already pinned in the
    /// pairing file is never replaced from there.
    private func migrateDefaults(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: Self.defaultsMigratedKey) else { return }
        let ids = defaults.stringArray(forKey: "trustedDeviceIDs") ?? []
        var imported: [String: MacTrustedDevice] = [:]
        var importedKeys: [String] = []
        for id in ids where UUID(uuidString: id) != nil {
            let normalized = id.lowercased()
            let identityKeyName = "trusted.\(id).identityKey"
            let nameKey = "trusted.\(id).name"
            guard let identityKey = defaults.string(forKey: identityKeyName),
                  Data(base64Encoded: identityKey) != nil else { continue }
            let name = defaults.string(forKey: nameKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            imported[normalized] = MacTrustedDevice(
                id: normalized,
                name: name?.isEmpty == false ? name! : "Unknown device",
                identityKey: identityKey
            )
            importedKeys.append(contentsOf: [identityKeyName, nameKey])
        }
        guard imported.isEmpty || store.updateDevices({ devices in
            let existingLower = Set(devices.keys.map { $0.lowercased() })
            for (id, device) in imported where !existingLower.contains(id) {
                devices[id] = device
            }
        }) else { return }
        importedKeys.forEach(defaults.removeObject(forKey:))
        defaults.removeObject(forKey: "trustedDeviceIDs")
        defaults.set(true, forKey: Self.defaultsMigratedKey)
    }
}
