import Darwin
import Foundation

/// Mac-only preferences. Deliberately absent from SyncKey and the phone/agent wire protocol.
struct LocalAgentCodeOptions: Equatable {
    var enabled = false
    static let lifetime: TimeInterval = 10 * 60
    static let prefix = "settings.localAgentCodes."
    // The old opt-in excluded some senders. Require a new choice before sharing all codes.
    static let enabledKey = prefix + "allSendersEnabled"

    init() {}
    init(defaults: UserDefaults) {
        enabled = defaults.bool(forKey: Self.enabledKey)
        for key in ["enabled", "minutes", "blockedSenders"] where defaults.object(forKey: Self.prefix + key) != nil {
            defaults.removeObject(forKey: Self.prefix + key)
        }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(enabled, forKey: Self.enabledKey)
    }
}

/// A locked allocation keeps retained code bytes out of swap. Fail closed if mlock fails.
/// Swift strings are made only for the immediate socket response; nothing here serializes to disk.
private final class LocalCodeBytes {
    let pointer: UnsafeMutableRawPointer
    let count: Int
    private let allocationSize: Int
    init?(_ code: String) {
        let size = Int(getpagesize())
        allocationSize = size
        count = code.utf8.count
        guard (1...32).contains(count) else { return nil }
        guard let allocation = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
              allocation != MAP_FAILED else { return nil }
        guard mlock(allocation, size) == 0 else { munmap(allocation, size); return nil }
        pointer = allocation
        for (index, byte) in code.utf8.enumerated() { pointer.storeBytes(of: byte, toByteOffset: index, as: UInt8.self) }
    }
    func matches(_ code: String) -> Bool {
        code.utf8.elementsEqual(UnsafeRawBufferPointer(start: pointer, count: count))
    }
    var string: String { String(decoding: UnsafeRawBufferPointer(start: pointer, count: count), as: UTF8.self) }
    deinit {
        memset_s(pointer, allocationSize, 0, allocationSize)
        munlock(pointer, allocationSize)
        munmap(pointer, allocationSize)
    }
}

struct LocalAgentCode: Codable, Equatable {
    let sender: String
    let code: String
    let expiresInSeconds: Int
}

/// The socket and notification pipeline share this store. Expiry runs even without reads.
/// The continuous clock advances during sleep and cannot be extended by changing the wall clock.
final class LocalAgentCodeStore: @unchecked Sendable {
    private struct Entry {
        let sender: String
        let bytes: LocalCodeBytes
        let received: TimeInterval
        let posted: Date
        let deadline: TimeInterval
    }
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var options = LocalAgentCodeOptions()
    private let now: () -> TimeInterval
    private let queue = DispatchQueue(label: "com.continoid.app.local-codes.expiry")
    private var expiry: DispatchWorkItem?

    init(now: @escaping () -> TimeInterval = LocalAgentCodeStore.continuousSeconds) { self.now = now }

    static func continuousSeconds() -> TimeInterval {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(mach_continuous_time()) * Double(scale.numer) / Double(scale.denom) / 1_000_000_000
    }

    func configure(_ options: LocalAgentCodeOptions) {
        lock.lock(); defer { lock.unlock() }
        guard options != self.options else { return }
        self.options = options
        entries.removeAll()
        scheduleLocked()
    }

    func retain(code: String, sender: String, posted: Date, age: TimeInterval = 0) {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        guard options.enabled, sender.utf8.count <= 512 else { return }
        let key = sender.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        let lifetime = LocalAgentCodeOptions.lifetime
        guard !key.isEmpty, age.isFinite, age >= 0, age < lifetime else { return }
        if let old = entries[key] {
            // A replay or duplicate never extends retention or replaces a newer phone message.
            guard posted >= old.posted, !old.bytes.matches(code) else { return }
        }
        guard let bytes = LocalCodeBytes(code) else { return }
        if entries.count >= 128, entries[key] == nil,
           let oldest = entries.min(by: { $0.value.received < $1.value.received })?.key { entries.removeValue(forKey: oldest) }
        let time = now()
        entries[key] = Entry(sender: sender, bytes: bytes, received: time, posted: posted, deadline: time + lifetime - age)
        scheduleLocked()
    }

    func expire() {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        scheduleLocked()
    }

    func read() -> [LocalAgentCode] {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        guard options.enabled else { return [] }
        let time = now()
        return entries.values.sorted { $0.received > $1.received }.map {
            LocalAgentCode(sender: $0.sender, code: $0.bytes.string, expiresInSeconds: max(0, Int(($0.deadline - time).rounded(.up))))
        }
    }

    // Metadata only, useful for tests of the idle expiry without materializing a code.
    var retainedCount: Int { lock.lock(); defer { lock.unlock() }; return entries.count }

    private func pruneLocked() {
        let time = now()
        entries = entries.filter { $0.value.deadline > time }
    }

    private func scheduleLocked() {
        expiry?.cancel()
        expiry = nil
        guard let deadline = entries.values.map(\.deadline).min() else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            self.pruneLocked()
            self.scheduleLocked()
        }
        expiry = work
        // Monotonic while awake: wall-clock changes cannot postpone erasure. The owner's
        // wake observer calls expire() against continuous time before rescheduling after sleep.
        queue.asyncAfter(deadline: .now() + max(0.001, deadline - now()), execute: work)
    }
    deinit { expiry?.cancel() }
}
