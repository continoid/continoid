import Foundation

extension MediaPlayer {
    // A distributed event only suggests a refresh. Ignore its sender and metadata.
    var playbackNotification: Notification.Name? {
        switch self {
        case .music: Notification.Name("com.apple.Music.playerInfo")
        case .spotify: Notification.Name("com.spotify.client.PlaybackStateChanged")
        default: nil
        }
    }

    var playbackScript: String? {
        guard scripted, let bundleID else { return nil }
        let duration = self == .spotify ? "(duration of current track) / 1000" : "duration of current track"
        return """
            try
                with timeout of 3 seconds
                    tell application id "\(bundleID)"
                        set sep to ASCII character 31
                        set playbackValue to player state as text
                        set loudnessLevel to sound volume
                        set t to ""
                        set a to ""
                        set d to 0
                        set p to 0
                        try
                            set t to name of current track
                            set a to artist of current track
                            set d to \(duration)
                            set p to player position
                        on error number errNum
                            if errNum is -1743 then return "\(ScriptedPlayback.denied)"
                        end try
                        if t is missing value then set t to ""
                        if a is missing value then set a to ""
                        if p is missing value then set p to 0
                        if d is missing value then set d to 0
                        if (count t) > 256 then set t to text 1 thru 256 of t
                        if (count a) > 256 then set a to text 1 thru 256 of a
                        return t & sep & a & sep & playbackValue & sep & (p as integer) & sep & (d as integer) & sep & loudnessLevel
                    end tell
                end timeout
            on error number errNum
                if errNum is -1743 then return "\(ScriptedPlayback.denied)"
                return ""
            end try
            """
    }
}

extension MediaSnapshot {
    func sameTrack(as other: MediaSnapshot) -> Bool {
        title == other.title && artist == other.artist && duration == other.duration
    }
}

enum ScriptedPlayback {
    static let denied = "continoid:automation-denied"
    static let retries: [TimeInterval] = [0.35, 1, 2]

    /// Only an explicit Apple event permission error warrants sending the user to Settings.
    static func parse(_ output: String?) -> MediaSnapshot? {
        if output == denied {
            return MediaSnapshot(detail: L10n.text("media.automation", fallback: "Allow Continoid in System Settings, Privacy & Security, Automation"))
        }
        guard let fields = output?.components(separatedBy: "\u{1f}"), fields.count == 6, !fields[2].isEmpty,
              let position = Int(fields[3]), let duration = Int(fields[4]), let volume = Int(fields[5]) else { return nil }
        return MediaSnapshot(title: String(fields[0].prefix(256)), artist: String(fields[1].prefix(256)),
                             playing: fields[2] == "playing", position: min(max(position, 0), 604800),
                             duration: min(max(duration, 0), 604800), volume: min(max(volume, 0), 100),
                             controls: MediaSnapshot.allControls)
    }

    static func lostMetadata(_ next: MediaSnapshot, previous: MediaSnapshot) -> Bool {
        next.detail.isEmpty && ((!previous.title.isEmpty && next.title.isEmpty) ||
            (previous.duration > 0 && next.duration == 0 && next.title == previous.title))
    }
}
