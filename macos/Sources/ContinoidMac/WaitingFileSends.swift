import CryptoKit
import Darwin
import Foundation

/// A bookmark may resolve to another object at the old path. Bind a send to the selected
/// object and revision. lstat also distinguishes a substituted symlink from its target.
struct SendFileIdentity: Codable, Equatable {
    private let device: Int32
    private let inode: UInt64
    private let mode: UInt16
    private let size: Int64
    private let modified: Int
    private let modifiedNanos: Int
    private let changed: Int
    private let changedNanos: Int

    init(_ url: URL) throws {
        var info = stat()
        guard url.isFileURL, lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
        self.init(info)
    }

    private init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        mode = info.st_mode
        size = info.st_size
        modified = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
    }

    func matches(_ file: FileHandle) -> Bool {
        var info = stat()
        return fstat(file.fileDescriptor, &info) == 0 && SendFileIdentity(info) == self
    }

    /// Include descendants so replacing a file inside a nested folder also requires a new choice.
    /// Read metadata only. A partial or inaccessible enumeration is never accepted.
    static func fingerprint(_ url: URL) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var hash = SHA256()
        func visit(_ entry: URL, root: Bool) throws {
            try Task.checkCancellation()
            let identity = try SendFileIdentity(entry)
            let type = identity.mode & S_IFMT
            guard !root || type == S_IFREG || type == S_IFDIR else { throw CocoaError(.fileReadUnsupportedScheme) }
            hash.update(data: Data(entry.lastPathComponent.utf8))
            hash.update(data: Data([0]))
            hash.update(data: try encoder.encode(identity))
            if type == S_IFDIR {
                for name in try FileManager.default.contentsOfDirectory(atPath: entry.path).sorted() {
                    try visit(entry.appendingPathComponent(name), root: false)
                }
                guard try SendFileIdentity(entry) == identity else { throw FileSendError.changed }
                hash.update(data: Data([0]))
            }
        }
        try visit(url, root: true)
        return Data(hash.finalize())
    }
}

/// Locally queued requests. Once dispatch is attempted, a restart requires a manual retry to avoid a duplicate.
struct WaitingFileSend: Codable, Identifiable {
    static let changedStatus = "The selection changed while waiting. Choose the files again."
    static let lifetime: TimeInterval = 24 * 60 * 60

    let id: String
    let deviceID: String
    let name: String
    let bookmarks: [Data]
    let optimization: SendOptimization?
    let created: Date
    var dispatchAttempted = false
    // Optional for decoding earlier queues. An unverified legacy entry must never auto-send.
    var fingerprints: [Data]?

    var expires: Date { created.addingTimeInterval(Self.lifetime) }

    // Nonisolated async functions keep filesystem traversal off the UI actor.
    static func capture(urls: [URL], deviceID: String, name: String, optimization: SendOptimization?) async throws -> Self {
        guard !urls.isEmpty, urls.count <= 100 else { throw CocoaError(.fileReadUnknown) }
        var bookmarks: [Data] = []
        var fingerprints: [Data] = []
        for url in urls {
            guard FileManager.default.isReadableFile(atPath: url.path) else { throw CocoaError(.fileReadNoPermission) }
            let before = try SendFileIdentity(url)
            bookmarks.append(try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil))
            fingerprints.append(try SendFileIdentity.fingerprint(url))
            guard try SendFileIdentity(url) == before else { throw FileSendError.changed }
        }
        return Self(id: UUID().uuidString.lowercased(), deviceID: deviceID, name: name,
                    bookmarks: bookmarks, optimization: optimization, created: Date(), fingerprints: fingerprints)
    }

    struct Selection {
        let urls: [URL]
        let identities: [SendFileIdentity]

        // Earlier files of a batch could change while a later folder is being scanned.
        var isCurrent: Bool {
            zip(urls, identities).allSatisfy { url, identity in (try? SendFileIdentity(url)) == identity }
        }
    }

    func resolve() async throws -> Selection {
        guard let fingerprints, !bookmarks.isEmpty, fingerprints.count == bookmarks.count else { throw FileSendError.changed }
        var identities: [SendFileIdentity] = []
        let urls = try zip(bookmarks, fingerprints).map { bookmark, fingerprint in
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            guard !stale else { throw FileSendError.changed }
            guard FileManager.default.isReadableFile(atPath: url.path) else { throw CocoaError(.fileReadNoSuchFile) }
            identities.append(try SendFileIdentity(url))
            guard try SendFileIdentity.fingerprint(url) == fingerprint else { throw FileSendError.changed }
            return url
        }
        return Selection(urls: urls, identities: identities)
    }
}

@MainActor
final class WaitingFileSends {
    private let url: URL?
    private(set) var entries: [WaitingFileSend]

    convenience init() {
        self.init(fileURL: TestInstance.enabled ? nil : TransferHistoryStore.defaultFileURL()
            .deletingLastPathComponent().appendingPathComponent("waiting-file-sends.json"))
    }

    init(fileURL: URL?) {
        url = fileURL
        entries = fileURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([WaitingFileSend].self, from: $0) } ?? []
    }

    /// A failed trust-store read is different from a successful read with no paired devices.
    func discardedIDs(at now: Date, trusted: Set<String>?) -> Set<String> {
        Set(entries.filter { item in
            item.expires <= now || trusted?.contains(item.deviceID) == false
        }.map(\.id))
    }

    /// Persist one transaction before notifying observers. A cancel callback can re-enter the queue.
    @discardableResult
    func remove(_ ids: Set<String>, cancelled: (String) -> Void) -> Bool {
        let removed = entries.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return true }
        guard replace(entries.filter { !ids.contains($0.id) }) else { return false }
        for item in removed { cancelled(item.id) }
        return true
    }

    @discardableResult
    func replace(_ entries: [WaitingFileSend]) -> Bool {
        do {
            if let url {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(entries).write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                var privateURL = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? privateURL.setResourceValues(values)
            }
            self.entries = entries
            return true
        } catch {
            return false
        }
    }
}
