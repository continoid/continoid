import AppKit
import Foundation
import MediaPlayer

/*
 * The Mac's side of phone media (`phone_media_draft1`): the panel card, and the Mac's own media
 * keys while the phone is playing.
 *
 * Media keys are the Mac's unless the person turns "Control Android playback with Mac media keys" on. When it
 * is on and the selected phone has a playable session, Continoid handles media keys until the
 * session goes away or the person selects another device. This Mac only,
 * never synced.
 */

@MainActor
final class PhoneMediaRemote: ObservableObject {
    @Published private(set) var state: PhoneNowPlaying?
    @Published private(set) var deviceName: String?

    /// The person turned "Control Android playback with Mac media keys" on.
    @Published private(set) var mediaKeysEnabled: Bool
    var sendSeek: (Int) -> Void = { _ in }
    var sendCommand: (PhoneMediaCommand) -> Void = { _ in }

    private var states: [String: PhoneNowPlaying] = [:]
    private var names: [String: String] = [:]
    private(set) var selectedDeviceID: String?
    private var commandsRegistered = false
    private var priorSeekEnabled: Bool?
    private var targets: [(MPRemoteCommand, Any)] = []

    static let defaultsKey = "settings.phoneMedia.mediaKeys"

    init(defaults: UserDefaults = .standard) {
        mediaKeysEnabled = defaults.object(forKey: Self.defaultsKey) as? Bool ?? false
    }

    func start() {
        // Nothing to observe locally: the phone pushes its state.
    }

    func setMediaKeysEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard mediaKeysEnabled != enabled else { return }
        mediaKeysEnabled = enabled
        defaults.set(enabled, forKey: Self.defaultsKey)
        syncRemoteCommands()
    }

    func select(deviceID: String?, name: String?) {
        selectedDeviceID = deviceID
        if let deviceID {
            state = states[deviceID]
            deviceName = names[deviceID] ?? name
        } else {
            state = nil
            deviceName = nil
        }
        syncRemoteCommands()
    }

    func receive(_ update: PhoneNowPlaying, deviceID: String, deviceName: String) {
        names[deviceID] = deviceName
        if update.active {
            states[deviceID] = update
        } else {
            states.removeValue(forKey: deviceID)
        }
        guard deviceID == selectedDeviceID else { return }
        state = update.active ? update : nil
        self.deviceName = deviceName
        syncRemoteCommands()
    }

    func forget(deviceID: String) {
        states.removeValue(forKey: deviceID)
        names.removeValue(forKey: deviceID)
        if selectedDeviceID == deviceID {
            state = nil
            deviceName = nil
            syncRemoteCommands()
        }
    }

    func updateDeviceName(_ deviceName: String, for deviceID: String) {
        if names[deviceID] != nil { names[deviceID] = deviceName }
        if selectedDeviceID == deviceID { self.deviceName = deviceName }
    }

    func send(_ command: PhoneMediaCommand) {
        sendCommand(command)
    }

    /// The panel's buttons exist only when the phone's session can take the action.
    func canSend(_ command: PhoneMediaCommand) -> Bool {
        guard let state else { return false }
        switch command {
        case .play: return state.canPlay && !state.playing
        case .pause: return state.canPause && state.playing
        case .toggle: return state.playing ? state.canPause : state.canPlay
        case .next: return state.canNext
        case .previous: return state.canPrevious
        }
    }

    private func syncRemoteCommands() {
        let wanted = mediaKeysEnabled && (state?.playing == true || state?.canPlay == true)
        guard wanted != commandsRegistered else {
            if wanted { updateNowPlayingInfo() }
            return
        }
        if wanted {
            register()
            updateNowPlayingInfo()
        } else {
            unregister()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    private func register() {
        let center = MPRemoteCommandCenter.shared()
        add(.play, to: center.playCommand) { [weak self] in
            guard let self, self.canSend(.play) else { return .commandFailed }
            self.send(.play)
            return .success
        }
        add(.pause, to: center.pauseCommand) { [weak self] in
            guard let self, self.canSend(.pause) else { return .commandFailed }
            self.send(.pause)
            return .success
        }
        add(.toggle, to: center.togglePlayPauseCommand) { [weak self] in
            guard let self, self.canSend(.toggle) else { return .commandFailed }
            self.send(.toggle)
            return .success
        }
        add(.next, to: center.nextTrackCommand) { [weak self] in
            guard let self, self.state?.canNext == true else { return .commandFailed }
            self.send(.next)
            return .success
        }
        add(.previous, to: center.previousTrackCommand) { [weak self] in
            guard let self, self.state?.canPrevious == true else { return .commandFailed }
            self.send(.previous)
            return .success
        }
        let seek = center.changePlaybackPositionCommand
        priorSeekEnabled = seek.isEnabled
        seek.isEnabled = state?.canSeek == true
        let token = seek.addTarget { [weak self] event in
            guard let self, let event = event as? MPChangePlaybackPositionCommandEvent,
                  let state = self.state, state.canSeek, event.positionTime.isFinite,
                  (0...Double(state.durationMs) / 1000).contains(event.positionTime) else { return .commandFailed }
            self.sendSeek(Int(event.positionTime * 1000))
            return .success
        }
        targets.append((seek, token))
        commandsRegistered = true
    }

    private func add(_ command: PhoneMediaCommand, to remote: MPRemoteCommand,
                     handler: @escaping () -> MPRemoteCommandHandlerStatus) {
        let token = remote.addTarget { _ in handler() }
        targets.append((remote, token))
    }

    private func unregister() {
        for (command, token) in targets { command.removeTarget(token) }
        targets = []
        if let priorSeekEnabled {
            MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled = priorSeekEnabled
            self.priorSeekEnabled = nil
        }
        commandsRegistered = false
    }

    private func updateNowPlayingInfo() {
        guard let state else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled = state.canSeek && state.durationMs > 0
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: state.title,
            MPNowPlayingInfoPropertyPlaybackRate: state.playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(state.positionMs) / 1000,
        ]
        if !state.artist.isEmpty { info[MPMediaItemPropertyArtist] = state.artist }
        if !state.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = state.album }
        if state.durationMs > 0 { info[MPMediaItemPropertyPlaybackDuration] = Double(state.durationMs) / 1000 }
        if let artwork = state.artwork, let image = NSImage(data: artwork) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
