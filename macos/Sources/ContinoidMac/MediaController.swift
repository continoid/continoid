import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct MediaSnapshot {
    var title = ""
    var artist = ""
    var playing = false
    var position = 0
    var duration = 0
    var volume = 0
    var detail = ""
    var artwork: String? = nil
    /// The commands the phone may send for this player (`controls` in `media.state`). Phones from before it
    /// enable every control for Music and Spotify only.
    var controls: [String] = []

    static let allControls = ["toggle", "pause", "next", "previous", "seek", "volume"]

    /// `player`: the name the phone shows (the app playing, in Automatic).
    func payload(player: String) -> [String: Any] {
        var value: [String: Any] = ["version": 1, "player": String(player.prefix(64)), "title": title, "artist": artist,
         "playing": playing, "position": position, "duration": duration, "volume": volume, "detail": detail,
         "controls": controls]
        if let artwork { value["artwork"] = artwork }
        return value
    }

    /// A Now Playing item as the phone's state: no player volume through Now Playing, so no volume control.
    static func nowPlaying(_ item: NowPlayingItem, artwork: String?) -> MediaSnapshot {
        MediaSnapshot(title: item.title, artist: item.artist, playing: item.playing, position: item.position,
                      duration: item.duration, volume: 0, detail: "", artwork: artwork,
                      controls: ["toggle", "pause", "next", "previous"] + (item.duration > 0 ? ["seek"] : []))
    }
}

func mediaCommand(_ action: String, value: String) -> String? {
    switch action {
    case "toggle": return "playpause"
    case "pause": return "pause"
    case "next": return "next track"
    case "previous": return "previous track"
    case "seek":
        guard let seconds = Int(value), (0...604800).contains(seconds) else { return nil }
        return "set player position to \(seconds)"
    case "volume":
        guard let volume = Int(value), (0...100).contains(volume) else { return nil }
        return "set sound volume to \(volume)"
    default: return nil
    }
}

// Only fixed scripts and validated integer operands reach osascript. No remote source code.
// `javaScript`: a JavaScript for Automation script (Now Playing), else AppleScript.
private func runMediaScript(_ source: String, limit: Int = 8192, javaScript: Bool = false) -> String? {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = (javaScript ? ["-l", "JavaScript"] : []) + ["-e", source]
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    let stateLock = NSLock()
    var exited = false
    let deadline = DispatchWorkItem {
        stateLock.withLock {
            guard !exited, process.isRunning else { return }
            process.terminate()
        }
    }
    do { try process.run() } catch { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: deadline)
    var data = Data()
    while let chunk = try? pipe.fileHandleForReading.read(upToCount: 8192), !chunk.isEmpty {
        guard data.count + chunk.count <= limit else {
            try? pipe.fileHandleForReading.close()
            stateLock.withLock { if !exited, process.isRunning { process.terminate() } }
            process.waitUntilExit()
            stateLock.withLock { exited = true }
            deadline.cancel()
            return nil
        }
        data.append(chunk)
    }
    process.waitUntilExit()
    stateLock.withLock { exited = true }
    deadline.cancel()
    guard process.terminationStatus == 0 else { return nil }
    return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
}

// osascript prints raw Apple-event data as «data TYPE<hex>». Never read player files directly.
func mediaArtworkData(_ descriptor: String) -> Data? {
    guard descriptor.utf8.count <= 2_100_000, descriptor.hasPrefix("«data "), descriptor.hasSuffix("»") else { return nil }
    let hex = descriptor.dropFirst(10).dropLast()
    guard !hex.isEmpty, hex.count.isMultiple(of: 2) else { return nil }
    var bytes = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let end = hex.index(index, offsetBy: 2)
        guard let byte = UInt8(hex[index..<end], radix: 16) else { return nil }
        bytes.append(byte); index = end
    }
    return bytes
}

private func smallMediaArtwork(_ descriptor: String) -> String? {
    mediaArtworkData(descriptor).flatMap(smallMediaArtwork(data:))
}

/// At most 128x128 pixels and 16 KiB of JPEG, as `media.state` allows.
func smallMediaArtwork(data: Data) -> String? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
            kCGImageSourceCreateThumbnailWithTransform: true,
          ] as CFDictionary) else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
    guard CGImageDestinationFinalize(destination), output.length <= 16384 else { return nil }
    return (output as Data).base64EncodedString()
}


/// What a Now Playing read means for the chosen player (pure, for tests).
enum MediaResolution: Equatable {
    /// Show this Now Playing item under `name`.
    case show(name: String, item: NowPlayingItem)
    /// Read this AppleScript player instead (Automatic, when Now Playing has nothing or is unavailable).
    case scripted(MediaPlayer)
    /// Nothing to control: `detail` says why.
    case message(name: String, detail: String)

    static let unavailableDetail = "Continoid can't see what's playing on this Mac. Choose Music or Spotify in Continoid Settings, Media."

    /// `running`: whether an AppleScript player (Music, Spotify) is open.
    static func resolve(_ player: MediaPlayer, read: NowPlayingRead, running: (MediaPlayer) -> Bool) -> MediaResolution {
        switch player {
        case .automatic:
            if case .item(let item) = read { return .show(name: item.name, item: item) }
            if running(.spotify) { return .scripted(.spotify) }
            if running(.music) { return .scripted(.music) }
            return .message(name: player.title, detail: read == .unavailable ? unavailableDetail : "Nothing is playing on your Mac")
        case .app(let id):
            let name = player.title
            switch read {
            // Now Playing names the app as the system shows it, which beats a guess from the bundle ID.
            case .item(let item) where item.bundleID == id: return .show(name: item.name.isEmpty ? name : item.name, item: item)
            case .unavailable: return .message(name: name, detail: unavailableDetail)
            default: return .message(name: name, detail: "Play something in \(name) on your Mac")
            }
        case .off, .music, .spotify:
            return .scripted(player)
        }
    }
}

typealias MediaOperationResult = (state: (snapshot: MediaSnapshot, commandOK: Bool, readOK: Bool),
                                 name: String, shown: String?, fallback: MediaPlayer?)
/// The default runner uses a serial queue. Tests can finish operations explicitly without
/// sending Apple events or media commands to an app running on the test machine.
typealias MediaOperationRunner = @MainActor (
    _ player: MediaPlayer, _ command: (action: String, value: String)?, _ previous: MediaSnapshot,
    _ work: @escaping @Sendable (MediaSnapshot) -> MediaOperationResult,
    _ completion: @escaping @MainActor (MediaOperationResult) -> Void
) -> Void

@MainActor
final class MediaController: NSObject, ObservableObject {
    @Published var player: MediaPlayer {
        didSet {
            defaults.set(player.rawValue, forKey: "media.player")
            reset()
            pendingPause = callActive && pauseForCalls && player != .off
            updateChoices()
            if busy { pendingRefresh = true } else { refresh() }
        }
    }
    @Published var pauseForCalls: Bool {
        didSet {
            defaults.set(pauseForCalls, forKey: "media.pauseForCalls")
            if pauseForCalls != oldValue { requestCallPause() }
        }
    }
    @Published private(set) var snapshot = MediaSnapshot()
    /// The player menu: Off, Automatic, Music, Spotify, then other apps on this Mac or seen in Now Playing.
    @Published private(set) var choices: [MediaPlayer] = MediaPlayer.fixed
    /// In Automatic, the app the phone sees now (empty while nothing plays).
    @Published private(set) var playingName = ""
    var onState: ([String: Any]) -> Void = { _ in }
    var allowed: () -> Bool = { false }
    private var operationGeneration: Int?
    private var busy: Bool { operationGeneration != nil }
    private var generation = 0
    private let clock: ReconnectClock
    private var followUp: ScheduledTask?
    private var playbackHint = false
    private var retryIndex = 0
    private var artworkTask: DispatchWorkItem?
    private let artworkQueue: DispatchQueue?
    private var callActive = false
    private var pendingPause = false
    private var pendingRefresh = false
    /// The Now Playing app last shown, so a command only reaches the app the phone was showing.
    private var shown: String?
    /// Automatic fell back to this AppleScript player on the last read.
    private var scriptedFallback: MediaPlayer?
    private var choicesUpdated = Date.distantPast
    private let defaults: UserDefaults
    private let isRunning: @Sendable (MediaPlayer) -> Bool
    private let runOperation: MediaOperationRunner
    private static let seenKey = "media.seenPlayers"

    init(defaults: UserDefaults = .standard,
         isRunning: (@Sendable (MediaPlayer) -> Bool)? = nil,
         clock: ReconnectClock = MainQueueClock(),
         runOperation: MediaOperationRunner? = nil) {
        self.defaults = defaults
        self.clock = clock
        artworkQueue = runOperation == nil ? DispatchQueue(label: "\(Edition.identifier).media.artwork", qos: .utility) : nil
        self.isRunning = isRunning ?? { Self.running($0) }
        let queue = DispatchQueue(label: "\(Edition.identifier).media")
        self.runOperation = runOperation ?? { _, _, previous, work, completion in
            queue.async {
                let result = work(previous)
                DispatchQueue.main.async { completion(result) }
            }
        }
        // Saved choices from before the picker (`off`, `music`, `spotify`) read the same; anything unreadable is Off.
        player = MediaPlayer(rawValue: defaults.string(forKey: "media.player") ?? "") ?? .off
        pauseForCalls = defaults.bool(forKey: "media.pauseForCalls")
        super.init()
        updateChoices()
        if runOperation == nil {
            for name in MediaPlayer.fixed.compactMap(\.playbackNotification) {
                DistributedNotificationCenter.default().addObserver(self, selector: #selector(playbackChanged), name: name, object: nil)
            }
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationChanged), name: name, object: nil)
            }
        }
    }

    private func observesPlayback(of source: MediaPlayer) -> Bool {
        guard source.scripted, allowed() else { return false }
        if player == .automatic { return shown == nil || shown == source.bundleID }
        return player == source
    }

    @objc private func applicationChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier, let source = MediaPlayer(bundleID: id), observesPlayback(of: source) else { return }
        if note.name == NSWorkspace.didTerminateApplicationNotification {
            if player == .automatic && scriptedFallback != source && shown != id { return }
            reset()
            refresh()
        } else {
            requestPlaybackRead()
        }
    }

    @objc func playbackChanged(_ note: Notification) {
        guard let source = MediaPlayer.fixed.first(where: { $0.playbackNotification == note.name }),
              observesPlayback(of: source) else { return }
        requestPlaybackRead()
    }

    private func requestPlaybackRead() {
        guard followUp == nil else { return }
        if busy { playbackHint = true }
        else { scheduleRead(after: 0.25) }
    }

    private func scheduleRead(after delay: TimeInterval) {
        followUp?.cancel()
        let epoch = generation
        followUp = clock.schedule(after: delay) { [weak self] in
            guard let self, self.generation == epoch else { return }
            self.followUp = nil
            guard self.allowed() else { return }
            self.refresh()
        }
    }

    func refresh() {
        if Date().timeIntervalSince(choicesUpdated) > 60 { updateChoices() }
        perform(nil, completion: { _ in })
    }
    func command(action: String, value: String, completion: @escaping (Bool) -> Void) {
        guard mediaCommand(action, value: value) != nil else { completion(false); return }
        perform((action, value), completion: completion)
    }
    func callChanged(active: Bool) {
        let started = active && !callActive
        callActive = active
        if !active { pendingPause = false }
        if started { requestCallPause() }
    }
    func reset() {
        generation += 1
        followUp?.cancel()
        followUp = nil
        artworkTask?.cancel()
        artworkTask = nil
        playbackHint = false
        retryIndex = 0
        pendingPause = false
        pendingRefresh = false
        shown = nil
        scriptedFallback = nil
        snapshot = MediaSnapshot()
        playingName = ""
    }

    private func requestCallPause() {
        guard callActive, pauseForCalls, player != .off else { pendingPause = false; return }
        pendingPause = true
        // Automatic needs to know its target first. Resolve it once, then use the same
        // expected-app check as an ordinary media command; never send a blind Play/Pause key.
        if !busy, player == .automatic, shown == nil, scriptedFallback == nil { refresh() }
        else { finishPendingWork() }
    }

    private func finishPendingWork() {
        guard !busy else { return }
        // A player change during an old read invalidates that result. Read the new player
        // before pausing, especially Automatic whose target is supplied by the read.
        if pendingRefresh { pendingRefresh = false; refresh(); return }
        if pendingPause {
            pendingPause = false
            if callActive && pauseForCalls { command(action: "pause", value: "", completion: { _ in }) }
        } else if playbackHint {
            playbackHint = false
            if followUp == nil && allowed() { scheduleRead(after: 0.25) }
        }
    }

    func updateChoices() {
        choicesUpdated = Date()
        let seen = defaults.stringArray(forKey: Self.seenKey) ?? []
        let updated = MediaApps.choices(current: player, seen: seen, onMac: MediaApps.onMac)
        if updated != choices { choices = updated }
    }

    private func remember(_ bundleID: String) {
        let seen = defaults.stringArray(forKey: Self.seenKey) ?? []
        let updated = MediaApps.remember(bundleID, in: seen)
        guard updated != seen else { return }
        defaults.set(updated, forKey: Self.seenKey)
        updateChoices()
    }

    nonisolated private static func running(_ player: MediaPlayer) -> Bool {
        guard let id = player.bundleID else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    private func perform(_ command: (action: String, value: String)?, completion: @escaping (Bool) -> Void) {
        guard allowed() else { snapshot = MediaSnapshot(); completion(false); return }
        guard player != .off else {
            snapshot = MediaSnapshot(detail: "Choose a player in Continoid Settings on your Mac, under Media")
            onState(snapshot.payload(player: MediaPlayer.off.title)); completion(false); return
        }
        guard !busy else {
            if command == nil && operationGeneration != generation { pendingRefresh = true }
            completion(false)
            return
        }
        followUp?.cancel()
        followUp = nil
        playbackHint = false
        let selected = player
        if selected.scripted || (selected == .automatic && scriptedFallback != nil && command != nil) {
            let target = selected.scripted ? selected : scriptedFallback ?? selected
            guard isRunning(target) else {
                retryIndex = 0
                snapshot = MediaSnapshot(detail: "Open \(target.title) on your Mac")
                onState(snapshot.payload(player: target.title)); completion(false); return
            }
            run(selected, command: command, completion: completion) { _ in
                (Self.scriptedState(target, command: command), target.title, nil, target)
            }
            return
        }
        if case .app = selected, !isRunning(selected) {
            snapshot = MediaSnapshot(detail: "Open \(selected.title) on your Mac")
            onState(snapshot.payload(player: selected.title)); completion(false); return
        }
        // Now Playing: Automatic sends to the app the phone was showing; a chosen app only to itself.
        let expected = selected.bundleID ?? shown
        if command != nil, expected == nil { completion(false); return }
        run(selected, command: command, completion: completion) { previous in
            Self.nowPlayingState(selected, command: command, expected: expected, previous: previous)
        }
    }

    /// One read (and command) on the media queue. `work` returns the state, the name the phone shows,
    /// the Now Playing app shown and the AppleScript player Automatic fell back to.
    private func run(_ selected: MediaPlayer, command: (action: String, value: String)?, completion: @escaping (Bool) -> Void,
                     work: @escaping @Sendable (MediaSnapshot) -> MediaOperationResult) {
        operationGeneration = generation
        let epoch = generation
        let previous = snapshot
        runOperation(selected, command, previous, work) { result in
            self.operationGeneration = nil
            defer { self.finishPendingWork() }
            guard epoch == self.generation, self.allowed(), self.player == selected else {
                completion(false)
                return
            }
            defer { completion(command == nil ? result.state.readOK : result.state.commandOK) }
            let track = result.state.snapshot
            let sameSource = self.scriptedFallback == result.fallback && self.shown == result.shown
            // Retry reads only. A successful command must never be repeated on a missing sample.
            if result.fallback != nil, ScriptedPlayback.retries.indices.contains(self.retryIndex),
               !result.state.readOK || (sameSource && ScriptedPlayback.lostMetadata(track, previous: previous)) {
                self.scheduleRead(after: ScriptedPlayback.retries[self.retryIndex])
                self.retryIndex += 1
                return
            }
            // The player can launch before its first track is ready. Publish usable buttons
            // immediately, then check for metadata without polling an idle player indefinitely.
            let starting = !sameSource || !previous.detail.isEmpty || self.retryIndex > 0
            if result.fallback != nil, starting, track.detail.isEmpty, track.title.isEmpty, track.duration == 0,
               ScriptedPlayback.retries.indices.contains(self.retryIndex) {
                self.scheduleRead(after: ScriptedPlayback.retries[self.retryIndex])
                self.retryIndex += 1
            } else {
                self.retryIndex = 0
            }
            self.shown = result.shown
            self.scriptedFallback = result.fallback
            if selected == .automatic {
                self.playingName = result.state.snapshot.detail.isEmpty ? result.name : ""
            }
            if let shown = result.shown { self.remember(shown) }
            let sameTrack = sameSource && track.sameTrack(as: self.snapshot)
            var updated = track
            if !sameTrack {
                self.artworkTask?.cancel()
                self.artworkTask = nil
            } else if result.fallback == .music {
                updated.artwork = self.snapshot.artwork
            }
            self.snapshot = updated
            self.onState(updated.payload(player: result.name))
            if result.fallback == .music, !sameTrack, !updated.title.isEmpty {
                self.loadMusicArtwork(for: updated)
            }
            if command != nil && result.state.commandOK && updated.detail.isEmpty && self.followUp == nil {
                self.scheduleRead(after: 0.65)
            }
        }
    }

    /// A separate Apple event for cover art must not block the first controls or the next command.
    private func loadMusicArtwork(for track: MediaSnapshot) {
        guard let artworkQueue, let app = NSRunningApplication.runningApplications(withBundleIdentifier: MediaPlayer.musicBundleID).first else { return }
        let epoch = generation
        let task = DispatchWorkItem { [weak self] in
            let source = """
                with timeout of 3 seconds
                    tell application id "com.apple.Music"
                        return raw data of artwork 1 of current track
                    end tell
                end timeout
                """
            guard !app.isTerminated, let raw = runMediaScript(source, limit: 2_100_000), let art = smallMediaArtwork(raw) else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == epoch, self.allowed(), !app.isTerminated,
                      self.scriptedFallback == .music, self.snapshot.sameTrack(as: track) else { return }
                self.snapshot.artwork = art
                self.onState(self.snapshot.payload(player: MediaPlayer.music.title))
            }
        }
        artworkTask = task
        artworkQueue.async(execute: task)
    }

    /// Now Playing read, after the command if any; Automatic may fall back to an AppleScript player.
    nonisolated private static func nowPlayingState(_ selected: MediaPlayer, command: (action: String, value: String)?,
                                                    expected: String?, previous: MediaSnapshot)
        -> (state: (snapshot: MediaSnapshot, commandOK: Bool, readOK: Bool), name: String, shown: String?, fallback: MediaPlayer?) {
        var commandOK = false
        if let command {
            if let mapped = NowPlaying.command(command.action, value: command.value),
               let script = NowPlaying.commandScript(command: mapped.command, position: mapped.position, expected: expected) {
                commandOK = runMediaScript(script, javaScript: true) == "ok"
            }
        }
        var read = NowPlaying.parse(runMediaScript(NowPlaying.readScript(artwork: false), javaScript: true))
        // Artwork only when the track changed: it is the slow, large part.
        if case .item(var item) = read, !item.title.isEmpty,
           item.bundleID != expected || item.title != previous.title || item.artist != previous.artist || item.duration != previous.duration {
            if case .item(let full) = NowPlaying.parse(runMediaScript(NowPlaying.readScript(artwork: true), limit: 2_100_000, javaScript: true)),
               full.bundleID == item.bundleID, full.title == item.title, full.artist == item.artist, full.duration == item.duration {
                item.artwork = full.artwork
                read = .item(item)
            }
        }
        switch MediaResolution.resolve(selected, read: read, running: running) {
        case .show(let name, let item):
            let sameTrack = expected == item.bundleID && previous.title == item.title && previous.artist == item.artist && previous.duration == item.duration
            let artwork = item.artwork.flatMap(smallMediaArtwork(data:)) ?? (sameTrack ? previous.artwork : nil)
            return ((MediaSnapshot.nowPlaying(item, artwork: artwork), commandOK, true), name, item.bundleID, nil)
        case .scripted(let player):
            let state = scriptedState(player, command: nil)
            return ((state.snapshot, commandOK, state.readOK), player.title, nil, player)
        case .message(let name, let detail):
            return ((MediaSnapshot(detail: detail), commandOK, read != .unavailable), name, nil, nil)
        }
    }

    /// Music or Spotify through fixed AppleScript, as before the picker.
    nonisolated private static func scriptedState(_ selected: MediaPlayer, command: (action: String, value: String)?)
        -> (snapshot: MediaSnapshot, commandOK: Bool, readOK: Bool) {
        guard let bundleID = selected.bundleID, let script = selected.playbackScript else { return (MediaSnapshot(), false, false) }
        let prefix = "with timeout of 3 seconds\n tell application id \"\(bundleID)\"\n"
        let suffix = "\n end tell\nend timeout"
        let commandOK = command.flatMap { mediaCommand($0.action, value: $0.value) }.map { runMediaScript(prefix + $0 + suffix) != nil } ?? false
        guard let result = ScriptedPlayback.parse(runMediaScript(script)) else {
            let detail = L10n.text("media.refreshFailed", fallback: "Couldn’t read playback. Refresh the player in Continoid Settings on your Mac.")
            return (MediaSnapshot(detail: detail), commandOK, false)
        }
        return (result, commandOK, true)
    }
}
