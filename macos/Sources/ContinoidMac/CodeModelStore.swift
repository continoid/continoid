import CryptoKit
import Darwin
import Foundation
import Network
import os

/*
 * Download, check and keep the on-device code model. One file, about 253 MB, from the manifest's
 * URL on Continoid's fork. The download resumes with an HTTP Range request after a pause, a lost
 * network or an app restart; the SHA-256 is checked at the end, and a damaged file is fetched once
 * more before Continoid says so. The folder is in the edition's Application Support and is excluded
 * from backups.
 */

enum CodeModelDownloadError: Equatable {
    case noSpace(needed: Int64, available: Int64)
    case offline
    case checksum
    case server(Int)
    case disk
}

struct CodeModelDownload: Equatable {
    enum State: Equatable {
        case running
        case paused
        case verifying
        case failed(CodeModelDownloadError)
    }

    var manifest: CodeModelManifest
    var received: Int64
    var state: State
    var bytesPerSecond: Double?
    var secondsLeft: Double?

    var fraction: Double { manifest.size > 0 ? min(1, max(0, Double(received) / Double(manifest.size))) : 0 }
}

struct CodeModelTestResult: Equatable {
    /// The code the guard accepted, or nil.
    let code: String?
    let seconds: TimeInterval
    /// The model had to load first, so the time includes loading.
    let loaded: Bool
    let failed: Bool
    var timedOut = false
}

/// Where the model lives: `~/Library/Application Support/com.continoid.app/Models/`.
struct CodeModelFiles: Sendable {
    let directory: URL

    static func standard() -> CodeModelFiles {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return CodeModelFiles(directory: base.appendingPathComponent("\(Edition.supportFolderName)/Models", isDirectory: true))
    }

    var installedRecord: URL { directory.appendingPathComponent("installed.json") }
    var downloadRecord: URL { directory.appendingPathComponent("download.json") }
    func model(_ fileName: String) -> URL { directory.appendingPathComponent(fileName) }
    func partial(_ manifest: CodeModelManifest) -> URL { directory.appendingPathComponent(manifest.fileName + ".part") }

    /// Creates the folder (owner only) and keeps it out of Time Machine and other backups.
    func prepare() throws {
        try PairingFile.prepareDirectory(directory)
        try Self.excludeFromBackup(directory)
    }

    /// Only unlink the leaf, relative to our open directory. A replacement folder
    /// (either Models itself or a directory at a partial's name) is never traversed.
    func openDirectory() -> Int32? {
        let fd = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), (info.st_mode & 0o1000) == 0 else {
            Darwin.close(fd)
            return nil
        }
        if (info.st_mode & 0o077) != 0, fchmod(fd, 0o700) != 0 {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    func remove(_ url: URL) {
        guard let fd = openDirectory() else { return }
        defer { Darwin.close(fd) }
        unlinkat(fd, url.lastPathComponent, 0)
    }

    static func excludeFromBackup(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try target.setResourceValues(values)
    }

    func size(of url: URL) -> Int64? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_uid == geteuid() else { return nil }
        return info.st_size
    }
}

/// The download in progress, so it can resume after the app restarts.
struct CodeModelDownloadRecord: Codable, Equatable {
    let manifest: CodeModelManifest
    let userPaused: Bool
}

enum CodeModelTransportEvent: Sendable {
    case response(status: Int, contentRange: String?)
    case data(Data)
}

/// The network, behind a protocol so tests serve bytes from memory.
protocol CodeModelTransport: Sendable {
    /// A GET that streams the body. Cancelling the consuming task cancels the request.
    func get(_ url: URL, range: String?) -> AsyncThrowingStream<CodeModelTransportEvent, Error>
    /// A small GET (the manifest).
    func fetch(_ url: URL) async throws -> (Int, Data)
}

/// URLSession, no cache and no cookies; a 30 second stall counts as a lost connection.
struct URLSessionCodeModelTransport: CodeModelTransport {
    private static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 6 * 60 * 60
        configuration.waitsForConnectivity = false
        return configuration
    }

    func get(_ url: URL, range: String?) -> AsyncThrowingStream<CodeModelTransportEvent, Error> {
        AsyncThrowingStream { continuation in
            let relay = StreamRelay(continuation: continuation)
            let session = URLSession(configuration: Self.configuration(), delegate: relay, delegateQueue: nil)
            var request = URLRequest(url: url)
            request.setValue("Continoid/1 (macOS)", forHTTPHeaderField: "User-Agent")
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            let task = session.dataTask(with: request)
            continuation.onTermination = { _ in
                task.cancel()
                session.invalidateAndCancel()
            }
            task.resume()
        }
    }

    func fetch(_ url: URL) async throws -> (Int, Data) {
        let session = URLSession(configuration: Self.configuration())
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("Continoid/1 (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private final class StreamRelay: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let continuation: AsyncThrowingStream<CodeModelTransportEvent, Error>.Continuation

        init(continuation: AsyncThrowingStream<CodeModelTransportEvent, Error>.Continuation) {
            self.continuation = continuation
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let http = response as? HTTPURLResponse
            continuation.yield(.response(status: http?.statusCode ?? 0, contentRange: http?.value(forHTTPHeaderField: "Content-Range")))
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            continuation.yield(.data(data))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { continuation.finish(throwing: error) } else { continuation.finish() }
            session.finishTasksAndInvalidate()
        }
    }
}

/// How a download attempt ended, short of success.
enum CodeModelTransferFailure: Error, Equatable {
    case restart
    case server(Int)
    case disk
    case offline
    case tooLarge
}

/// One HTTP attempt: asks for the bytes after `offset`, writes them to the partial file and returns
/// the partial file's size when the body ends. `progress` gets the running total.
func transferCodeModel(manifest: CodeModelManifest, offset: Int64, partial: URL, transport: CodeModelTransport, lock: NSLock,
                       progress: @Sendable (Int64) -> Void) async throws -> Int64 {
    guard let url = URL(string: manifest.url) else { throw CodeModelTransferFailure.server(0) }
    var handle: FileHandle?
    defer { try? handle?.close() }
    var written: Int64 = offset
    var lastReport: UInt64 = 0
    func report() {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now - lastReport >= 100_000_000 || written == manifest.size else { return }
        lastReport = now
        progress(written)
    }
    do {
        for try await event in transport.get(url, range: RangeResume.header(offset: offset)) {
            try Task.checkCancellation()
            switch event {
            case let .response(status, contentRange):
                switch RangeResume.decide(status: status, contentRange: contentRange, offset: offset, expectedSize: manifest.size) {
                case let .write(from):
                    try lock.withLock {
                        try Task.checkCancellation()
                        handle = try openPartial(partial, keeping: from)
                    }
                    written = from
                    progress(written)
                case .complete:
                    return offset
                case .restart:
                    throw CodeModelTransferFailure.restart
                case let .fail(status):
                    throw CodeModelTransferFailure.server(status)
                }
            case let .data(data):
                guard let handle else { throw CodeModelTransferFailure.server(0) }
                written += Int64(data.count)
                guard written <= manifest.size else { throw CodeModelTransferFailure.tooLarge }
                try lock.withLock {
                    try Task.checkCancellation()
                    do { try handle.write(contentsOf: data) } catch { throw CodeModelTransferFailure.disk }
                }
                report()
            }
        }
    } catch let failure as CodeModelTransferFailure {
        throw failure
    } catch is CancellationError {
        throw CancellationError()
    } catch let error as URLError {
        if Task.isCancelled { throw CancellationError() }
        throw isConnectionLoss(error) ? CodeModelTransferFailure.offline : CodeModelTransferFailure.server(0)
    } catch {
        if Task.isCancelled { throw CancellationError() }
        throw CodeModelTransferFailure.disk
    }
    if Task.isCancelled { throw CancellationError() }
    return written
}

/// Errors that mean "no network right now", as opposed to a server or TLS problem.
func isConnectionLoss(_ error: URLError) -> Bool {
    switch error.code {
    case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
         .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
        true
    default:
        false
    }
}

/// Opens the partial file for writing after its first `keeping` bytes (0 starts it again).
private func openPartial(_ url: URL, keeping: Int64) throws -> FileHandle {
    do {
        // Use the same no-follow, single-link checks as incoming files, before truncating.
        if keeping == 0 {
            let dirFD = Darwin.open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard dirFD >= 0 else { throw CodeModelTransferFailure.disk }
            defer { Darwin.close(dirFD) }
            var info = stat()
            guard fstat(dirFD, &info) == 0, info.st_uid == geteuid(), (info.st_mode & 0o1000) == 0 else {
                throw CodeModelTransferFailure.disk
            }
            if (info.st_mode & 0o077) != 0, fchmod(dirFD, 0o700) != 0 {
                throw CodeModelTransferFailure.disk
            }
            if unlinkat(dirFD, url.lastPathComponent, 0) != 0 && errno != ENOENT {
                throw CodeModelTransferFailure.disk
            }
        }
        let handle = try ReceivedPartial.open(url, create: keeping == 0)
        guard try handle.seekToEnd() >= UInt64(keeping) else { throw CodeModelTransferFailure.disk }
        try handle.truncate(atOffset: UInt64(keeping))
        try handle.seek(toOffset: UInt64(keeping))
        return handle
    } catch {
        throw CodeModelTransferFailure.disk
    }
}

/// SHA-256 of a file, read in 1 MB pieces.
func sha256Hex(of url: URL) throws -> String {
    let handle = try OwnedFile.open(url, limit: CodeModelManifest.maximumBytes)
    defer { try? handle.close() }
    return try sha256Hex(of: handle)
}

private func sha256Hex(of handle: FileHandle) throws -> String {
    var hasher = SHA256()
    var bytes: Int64 = 0
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
        bytes += Int64(chunk.count)
        guard bytes <= CodeModelManifest.maximumBytes else { throw LocalModelError.loadFailed }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// A record already matched to a build pin. Hash off the main thread at each cold load,
/// including restores and reloads after idle. The native reader gets this same open file.
private final class CodeModelFile: Sendable {
    let url: URL
    let record: InstalledCodeModel

    init(url: URL, record: InstalledCodeModel) {
        self.url = url
        self.record = record
    }

    func verified() throws -> FileHandle {
        let handle = try OwnedFile.open(url, limit: record.size)
        guard try handle.seekToEnd() == UInt64(record.size) else { throw LocalModelError.loadFailed }
        try handle.seek(toOffset: 0)
        guard try sha256Hex(of: handle) == record.sha256 else { throw LocalModelError.loadFailed }
        try handle.seek(toOffset: 0)
        return handle
    }
}

/// Lets the network monitor reach the store without keeping it alive.
private final class WeakCodeModelStore: @unchecked Sendable {
    weak var store: CodeModelStore?
    init(_ store: CodeModelStore? = nil) { self.store = store }
}

@MainActor
final class CodeModelStore: ObservableObject {
    /// Space kept free on top of the model, so the download never fills the disk.
    static let spaceMargin: Int64 = 100_000_000
    /// How often the manifest is fetched for updates, at most.
    static let manifestInterval: TimeInterval = 6 * 60 * 60
    /// Background safety check between immediate refreshes at normal entry points.
    nonisolated static let defaultAvailabilityWatchInterval: UInt64 = 300_000_000_000

    /// The newest manifest known (bundled or fetched); nil when this build has none.
    @Published private(set) var manifest: CodeModelManifest?
    @Published private(set) var installed: InstalledCodeModel?
    @Published private(set) var download: CodeModelDownload?
    @Published private(set) var availableSpace: Int64?
    @Published private(set) var testResult: CodeModelTestResult?
    @Published private(set) var testing = false
    @Published private(set) var systemAvailability: AppleIntelligenceAvailability = .unavailable
    var appleIntelligenceAvailable: Bool { systemAvailability == .available }
    /// The panel's "ready" card after a download, until dismissed.
    @Published private(set) var justFinished = false

    let engine: LocalCodeEngine
    private let files: CodeModelFiles
    private let useAppleIntelligence: Bool
    private let appleAvailability: () -> AppleIntelligenceAvailability
    private let transport: CodeModelTransport
    private let manifestURL: URL?
    private let assetURLPrefix: String
    private let spaceQuery: @Sendable (URL) -> Int64?
    private let modelFile = OSAllocatedUnfairLock<CodeModelFile?>(initialState: nil)
    private var task: Task<Void, Never>?
    private var attempt = UUID()
    private let transferLock = NSLock()
    private let checksum: @Sendable (URL) async -> String?
    private var checksumFailures = 0
    private var restarts = 0
    private var rate = TransferRate()
    private var lastPublish: TimeInterval = 0
    private var lastManifestFetch: Date?
    private let watchNetwork: Bool
    private var monitor: NWPathMonitor?
    private var availabilityWatcher: Task<Void, Never>?
    private var readingEnabled = false
    private let availabilityWatchInterval: UInt64
    private let clock: () -> TimeInterval
    /// Manifests this store may use besides the bundled one (CodeModelManifest.pinned in the app).
    private let pinned: [CodeModelManifest]
    private let bundled: CodeModelManifest?

    init(files: CodeModelFiles = .standard(),
         transport: CodeModelTransport = URLSessionCodeModelTransport(),
         bundledManifest: CodeModelManifest?,
         manifestURL: URL?,
         assetURLPrefix: String,
         spaceQuery: @escaping @Sendable (URL) -> Int64? = { CodeModelStore.volumeSpace($0) },
         idleTimeout: TimeInterval = LocalCodeEngine.defaultIdleTimeout,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         makeRunner: @escaping () -> LocalModelRunner = { LlamaRunner() },
         pinned: [CodeModelManifest] = CodeModelManifest.pinned,
         supportsLocalModel: Bool = localCodeModelSupported(),
         useAppleIntelligence: Bool = false,
         appleAvailability: @escaping () -> AppleIntelligenceAvailability = { AppleCodeSource.availability },
         availabilityWatchInterval: UInt64 = CodeModelStore.defaultAvailabilityWatchInterval,
         watchNetwork: Bool = true,
         checksum: @escaping @Sendable (URL) async -> String? = { url in
             await Task.detached(priority: .utility) { try? sha256Hex(of: url) }.value
         }) {
        self.files = files
        self.useAppleIntelligence = useAppleIntelligence
        self.appleAvailability = appleAvailability
        self.availabilityWatchInterval = availabilityWatchInterval
        self.watchNetwork = watchNetwork
        self.checksum = checksum
        self.pinned = pinned
        self.transport = transport
        self.manifestURL = supportsLocalModel ? manifestURL : nil
        self.assetURLPrefix = assetURLPrefix
        self.spaceQuery = spaceQuery
        self.clock = clock
        let box = modelFile
        let owner = WeakCodeModelStore()
        engine = LocalCodeEngine(idleTimeout: idleTimeout, modelPath: { box.withLock { $0?.url.path } }, openModel: { path in
            guard let file = box.withLock({ $0 }), file.url.path == path else { throw LocalModelError.loadFailed }
            do {
                let handle = try file.verified()
                guard box.withLock({ $0 === file }) else { throw LocalModelError.loadFailed }
                return handle
            } catch {
                Task { @MainActor in owner.store?.rejectModel(file) }
                throw error
            }
        }, makeRunner: makeRunner)
        let initial = supportsLocalModel && bundledManifest?.isValid(assetURLPrefix: assetURLPrefix) == true ? bundledManifest : nil
        bundled = initial
        manifest = initial
        owner.store = self
        refreshSystemAvailability()
        // An older system must not resume a download or mark a restored model as runnable.
        // Leave the files intact for a future system upgrade.
        if supportsLocalModel { restore() }
        if useAppleIntelligence { startAvailabilityWatch() }
    }

    /// The app's settings: the manifest shipped in the bundle and the edition's URLs from Info.plist.
    static func live() -> CodeModelStore {
        let bundle = Bundle.main
        let manifestURL = (bundle.object(forInfoDictionaryKey: "ContinoidCodeModelManifestURL") as? String)
            .flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        // No download configuration also means an old download journal cannot restart a network request.
        let prefix = manifestURL.flatMap { _ in bundle.object(forInfoDictionaryKey: "ContinoidAssetURLPrefix") as? String } ?? ""
        let bundled = bundle.url(forResource: "otp-model", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            .flatMap { CodeModelManifest.parse($0, assetURLPrefix: prefix) }
            .flatMap { CodeModelManifest.pinned.contains($0) ? $0 : nil }
        return CodeModelStore(files: .standard(), bundledManifest: bundled, manifestURL: manifestURL, assetURLPrefix: prefix,
                              useAppleIntelligence: true)
    }

    nonisolated static func volumeSpace(_ url: URL) -> Int64? {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 { probe.deleteLastPathComponent() }
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    var isAvailable: Bool { isReady || manifest != nil }
    var isReady: Bool { appleIntelligenceAvailable || installed != nil }
    var localSource: LocalCodeSource {
        LocalCodeSource(engine: engine, preferred: useAppleIntelligence ? AppleCodeSource() : nil)
    }

    /// Keep the actual readiness current. Gemma remains installed and usable if the system model stops responding.
    func refreshSystemAvailability() {
        let availability = useAppleIntelligence ? appleAvailability() : .unavailable
        guard availability != systemAvailability else { return }
        systemAvailability = availability
        testResult = nil
        if availability == .available, readingEnabled { AppleCodeSource.prewarm() }
        if availability != .available { AppleCodeSource.discardPrewarm() }
    }

    /// Warm the system model only for Macs where the user has enabled code reading.
    func setReadingEnabled(_ enabled: Bool) {
        guard readingEnabled != enabled else { return }
        readingEnabled = enabled
        if enabled {
            refreshSystemAvailability()
            if appleIntelligenceAvailable { AppleCodeSource.prewarm() }
        } else if useAppleIntelligence {
            AppleCodeSource.discardPrewarm()
        }
    }

    /// Watches even when the menu bar and Settings are closed.
    private func startAvailabilityWatch() {
        let interval = availabilityWatchInterval
        availabilityWatcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled, let self else { return }
                self.refreshSystemAvailability()
            }
        }
    }

    deinit {
        availabilityWatcher?.cancel()
        task?.cancel()
        monitor?.cancel()
    }

    var modelPath: String? { modelFile.withLock { $0?.url.path } }

    /// Offer a fresh download on failure. A late result cannot invalidate a replacement.
    private func rejectModel(_ file: CodeModelFile) {
        guard modelFile.withLock({ $0 === file }) else { return }
        modelFile.withLock { $0 = nil }
        installed = nil
        justFinished = false
        files.remove(files.installedRecord)
    }

    /// A newer model than the one on this Mac.
    var update: CodeModelManifest? {
        guard let installed, let manifest, manifest.version > installed.version else { return nil }
        return manifest
    }

    // MARK: Restore

    private func restore() {
        var info = stat()
        guard lstat(files.directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid() else { return }
        if let data = OwnedFile.read(files.installedRecord, limit: 16_384),
           let record = try? Self.decoder.decode(InstalledCodeModel.self, from: data),
           record.fileName == CodeModelManifest.fileName(for: record.version),
           files.size(of: files.model(record.fileName)) == record.size {
            if allowsInstalled(record) {
                installed = record
                modelFile.withLock { $0 = CodeModelFile(url: files.model(record.fileName), record: record) }
            } else {
                // A model this build does not pin (another version, hash or file): never loaded. It is removed, and the
                // pinned model is offered for download as on a first run.
                files.remove(files.model(record.fileName))
                files.remove(files.installedRecord)
            }
        }
        if let data = OwnedFile.read(files.downloadRecord, limit: 32_768),
           let record = try? Self.decoder.decode(CodeModelDownloadRecord.self, from: data),
           record.manifest.isValid(assetURLPrefix: assetURLPrefix), allows(record.manifest) {
            manifest = CodeModelManifest.newest(manifest, record.manifest)
            let received = files.size(of: files.partial(record.manifest)) ?? 0
            download = CodeModelDownload(manifest: record.manifest, received: min(received, record.manifest.size), state: .paused)
            // A user-approved download is kept even when Apple Intelligence becomes available.
            if !record.userPaused { resume() }
        }
    }

    // MARK: Download

    /// Starts the download of the newest model (or resumes one already on disk).
    func start() {
        guard let manifest else { return }
        if let download, download.manifest == manifest {
            if download.state != .running && download.state != .verifying { resume() }
            return
        }
        cancelTask()
        // Only discard partials belonging to a known model.
        for model in pinned + [manifest] { files.remove(files.partial(model)) }
        checksumFailures = 0
        restarts = 0
        download = CodeModelDownload(manifest: manifest, received: 0, state: .paused)
        resume()
    }

    func pause() {
        guard var current = download, current.state == .running else { return }
        cancelTask()
        current.state = .paused
        current.bytesPerSecond = nil
        current.secondsLeft = nil
        download = current
        writeRecord(current.manifest, userPaused: true)
    }

    func resume() {
        guard var current = download else { return }
        if case .verifying = current.state { return }
        if case .running = current.state, task != nil { return }
        do { try files.prepare() } catch {
            current.state = .failed(.disk)
            download = current
            return
        }
        let partial = files.partial(current.manifest)
        let onDisk = files.size(of: partial)
        let plan = RangeResume.plan(partialSize: onDisk, expectedSize: current.manifest.size, sameFile: true)
        let offset: Int64 = switch plan {
        case .fresh: 0
        case let .resume(from): from
        case .verify: current.manifest.size
        }
        refreshSpace()
        let needed = current.manifest.size - offset
        if needed > 0, let free = availableSpace, free < needed + Self.spaceMargin {
            current.state = .failed(.noSpace(needed: needed, available: free))
            download = current
            return
        }
        current.received = offset
        current.state = .running
        current.bytesPerSecond = nil
        current.secondsLeft = nil
        download = current
        writeRecord(current.manifest, userPaused: false)
        rate.reset()
        rate.add(time: clock(), bytes: offset)
        if plan == .verify {
            verify(current.manifest)
            return
        }
        let manifest = current.manifest
        let transport = transport
        let transferLock = transferLock
        let attempt = UUID()
        self.attempt = attempt
        let owner = WeakCodeModelStore(self)
        // Inherits the main actor; the transfer itself runs off it.
        task = Task {
            do {
                let size = try await transferCodeModel(manifest: manifest, offset: offset, partial: partial, transport: transport, lock: transferLock) { received in
                    Task { @MainActor in owner.store?.progressed(received, manifest: manifest, attempt: attempt) }
                }
                owner.store?.transferEnded(manifest: manifest, size: size, attempt: attempt)
            } catch is CancellationError {
                return
            } catch let failure as CodeModelTransferFailure {
                owner.store?.transferFailed(failure, manifest: manifest, attempt: attempt)
            } catch {
                owner.store?.transferFailed(.disk, manifest: manifest, attempt: attempt)
            }
        }
        startMonitor()
    }

    /// Stops and deletes what was downloaded so far.
    func cancel() {
        cancelTask()
        if let manifest = download?.manifest { files.remove(files.partial(manifest)) }
        files.remove(files.downloadRecord)
        download = nil
        stopMonitor()
    }

    /// Try again after an error (the partial file is kept unless it was damaged).
    func retry() {
        guard let current = download, case .failed = current.state else { return }
        if current.state == .failed(.checksum) { checksumFailures = 0 }
        restarts = 0
        resume()
    }

    private func progressed(_ received: Int64, manifest: CodeModelManifest, attempt: UUID) {
        guard self.attempt == attempt, var current = download, current.manifest == manifest, current.state == .running else { return }
        let now = clock()
        rate.add(time: now, bytes: received)
        // At most five updates a second: enough for a smooth bar, cheap for SwiftUI.
        guard now - lastPublish >= 0.2 || received >= manifest.size else { return }
        lastPublish = now
        current.received = received
        current.bytesPerSecond = rate.bytesPerSecond
        current.secondsLeft = rate.secondsLeft(remaining: manifest.size - received)
        download = current
    }

    private func transferEnded(manifest: CodeModelManifest, size: Int64, attempt: UUID) {
        guard self.attempt == attempt, var current = download, current.manifest == manifest, current.state == .running else { return }
        task = nil
        guard size == manifest.size else {
            // The body ended early (the connection closed): keep what arrived, as for a lost network.
            current.received = size
            current.state = .failed(.offline)
            download = current
            return
        }
        current.received = size
        download = current
        verify(manifest)
    }

    private func transferFailed(_ failure: CodeModelTransferFailure, manifest: CodeModelManifest, attempt: UUID) {
        guard self.attempt == attempt, var current = download, current.manifest == manifest, current.state == .running else { return }
        task = nil
        switch failure {
        case .restart, .tooLarge:
            files.remove(files.partial(manifest))
            current.received = 0
            restarts += 1
            guard restarts <= 2 else {
                current.state = .failed(.server(0))
                download = current
                return
            }
            download = current
            resume()
            return
        case .offline:
            current.state = .failed(.offline)
        case let .server(status):
            current.state = .failed(.server(status))
        case .disk:
            refreshSpace()
            if let free = availableSpace, free < manifest.size - current.received + Self.spaceMargin {
                current.state = .failed(.noSpace(needed: manifest.size - current.received, available: free))
            } else {
                current.state = .failed(.disk)
            }
        }
        current.received = files.size(of: files.partial(manifest)) ?? current.received
        current.bytesPerSecond = nil
        current.secondsLeft = nil
        download = current
    }

    private func verify(_ manifest: CodeModelManifest) {
        guard var current = download else { return }
        current.state = .verifying
        current.received = manifest.size
        current.bytesPerSecond = nil
        current.secondsLeft = nil
        download = current
        let partial = files.partial(manifest)
        let owner = WeakCodeModelStore(self)
        let checksum = checksum
        let attempt = UUID()
        self.attempt = attempt
        task = Task {
            let digest = await checksum(partial)
            guard !Task.isCancelled else { return }
            owner.store?.verified(manifest, digest: digest, attempt: attempt)
        }
    }

    private func verified(_ manifest: CodeModelManifest, digest: String?, attempt: UUID) {
        guard self.attempt == attempt, var current = download, current.manifest == manifest, current.state == .verifying else { return }
        task = nil
        let partial = files.partial(manifest)
        guard digest == manifest.sha256, files.size(of: partial) == manifest.size else {
            files.remove(partial)
            checksumFailures += 1
            current.received = 0
            if checksumFailures < 2 {
                // Damaged once: fetch it again before saying anything.
                current.state = .paused
                download = current
                resume()
            } else {
                current.state = .failed(.checksum)
                download = current
                files.remove(files.downloadRecord)
            }
            return
        }
        do {
            try installVerifiedModel(manifest, from: partial)
            files.remove(files.downloadRecord)
            download = nil
            checksumFailures = 0
            testResult = nil
            justFinished = true
            stopMonitor()
            warmUp()
        } catch {
            current.state = .failed(.disk)
            download = current
        }
    }

    // MARK: Model on disk

    private func installVerifiedModel(_ manifest: CodeModelManifest, from source: URL) throws {
        let target = files.model(manifest.fileName)
        guard let dirFD = files.openDirectory() else { throw CodeModelTransferFailure.disk }
        defer { Darwin.close(dirFD) }
        guard renameat(dirFD, source.lastPathComponent, dirFD, target.lastPathComponent) == 0 else {
            throw CodeModelTransferFailure.disk
        }
        try? CodeModelFiles.excludeFromBackup(target)
        let record = InstalledCodeModel(version: manifest.version, name: manifest.name, size: manifest.size, sha256: manifest.sha256,
                                        fileName: manifest.fileName, installedAt: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        try Self.encoder.encode(record).write(to: files.installedRecord, options: .atomic)
        let previous = installed
        installed = record
        modelFile.withLock { $0 = CodeModelFile(url: target, record: record) }
        engine.unload()
        if let previous, previous.fileName != record.fileName {
            files.remove(files.model(previous.fileName))
        }
    }

    /// Deletes the model and frees its space. Codes from messages then falls back to the plain notification.
    func remove() {
        cancel()
        engine.unload()
        if let installed { files.remove(files.model(installed.fileName)) }
        files.remove(files.installedRecord)
        installed = nil
        modelFile.withLock { $0 = nil }
        testResult = nil
        justFinished = false
    }

    /// Reads a few synthetic messages once after a download, then the model unloads when idle as usual.
    private func warmUp() {
        let engine = engine
        Task.detached(priority: .utility) {
            for sample in CodeModelSample.warmUp { _ = await engine.answer(text: sample.text, sender: sample.sender) }
        }
    }

    /// Reads the sample message with the real model and times it.
    func runTest() {
        refreshSystemAvailability()
        guard isReady, !testing else { return }
        testing = true
        testResult = nil
        let loaded = OSAllocatedUnfairLock(initialState: false)
        var source = localSource
        if useAppleIntelligence { source.preferred = AppleCodeSource(modelOnly: true) }
        source.onLocalAnswer = { timed in loaded.withLock { $0 = timed.loaded } }
        let reader = CodeReader(source: source)
        let availability = systemAvailability
        let model = installed
        let owner = WeakCodeModelStore(self)
        Task {
            let started = ProcessInfo.processInfo.systemUptime
            let outcome = await reader.read(text: CodeModelSample.text, sender: CodeModelSample.sender)
            let code: String?
            let failed: Bool
            switch outcome {
            case let .code(value):
                code = value == CodeModelSample.expectedCode ? value : nil
                failed = code == nil
            case .noCode:
                code = nil
                failed = false
            case .fallback:
                code = nil
                failed = true
            }
            guard let store = owner.store else { return }
            store.testing = false
            // Availability or the installed model may have changed while the sample was being read.
            guard store.systemAvailability == availability, store.installed == model else { return }
            store.testResult = CodeModelTestResult(code: code, seconds: ProcessInfo.processInfo.systemUptime - started,
                                                   loaded: loaded.withLock { $0 }, failed: failed, timedOut: outcome == .fallback(.timeout))
        }
    }

    func dismissFinished() { justFinished = false }

    func refreshSpace() {
        availableSpace = spaceQuery(files.directory)
    }

    /// Fetches the manifest for updates, at most every six hours unless `force`.
    func refreshManifest(force: Bool = false) async {
        guard let manifestURL else { return }
        if !force, let lastManifestFetch, Date().timeIntervalSince(lastManifestFetch) < Self.manifestInterval { return }
        guard let result = try? await transport.fetch(manifestURL), result.0 == 200,
              let fetched = CodeModelManifest.parse(result.1, assetURLPrefix: assetURLPrefix), allows(fetched) else { return }
        lastManifestFetch = Date()
        manifest = CodeModelManifest.newest(manifest, fetched)
    }

    /// An installed model is used only if it is the file of a pinned or the bundled manifest (version, hash, size, name).
    private func allowsInstalled(_ record: InstalledCodeModel) -> Bool {
        (pinned + [bundled].compactMap { $0 }).contains {
            $0.version == record.version && $0.sha256 == record.sha256 && $0.size == record.size && $0.fileName == record.fileName
        }
    }

    /// Only a pinned manifest, or the bundled one, is ever downloaded.
    private func allows(_ manifest: CodeModelManifest) -> Bool {
        manifest == bundled || pinned.contains(manifest)
    }

    // MARK: Helpers

    private func cancelTask() {
        attempt = UUID()
        task?.cancel()
        // Wait only for an in-progress file write, so the cancelled attempt cannot recreate or alter a partial.
        transferLock.withLock {}
        task = nil
    }

    private func writeRecord(_ manifest: CodeModelManifest, userPaused: Bool) {
        guard let data = try? Self.encoder.encode(CodeModelDownloadRecord(manifest: manifest, userPaused: userPaused)) else { return }
        try? data.write(to: files.downloadRecord, options: .atomic)
    }

    /// Back online after a lost connection: the download carries on by itself.
    private func startMonitor() {
        guard watchNetwork, monitor == nil else { return }
        let created = NWPathMonitor()
        let owner = WeakCodeModelStore(self)
        created.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in owner.store?.networkReturned() }
        }
        created.start(queue: DispatchQueue(label: "com.continoid.app.code-model.network"))
        monitor = created
    }

    private func networkReturned() {
        guard let current = download, current.state == .failed(.offline) else { return }
        resume()
    }

    private func stopMonitor() {
        monitor?.cancel()
        monitor = nil
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
