import Foundation

/// The connection waterfall (docs/connect-anywhere-latency.md): every step of reaching a phone away from
/// home as one log line with the wall clock. The core's steps arrive as `timing` events; the app adds its own
/// (tunnel hand-off, authenticated session). Step names and short device IDs only, never an address.
/// A test instance (debug builds with ContinoidTestInstance) also appends each step to
/// `$TMPDIR/<bundle id>-control/events.jsonl`, so a live test can time connects on one clock.
enum ConnectTiming {
    static func mark(_ step: String, peer: String? = nil, detail: String? = nil, at: Double = Date().timeIntervalSince1970 * 1000) {
        let atMillis = Int64(at)
        ContinoidLog.transport.notice("connect timing \(step, privacy: .public) at=\(atMillis, privacy: .public) peer=\(peer.map(shortDeviceID) ?? "-", privacy: .public) detail=\(detail ?? "-", privacy: .public)")
        guard let directory = TestInstance.controlDirectory else { return }
        var line: [String: Any] = ["step": step, "at": atMillis]
        if let peer { line["peer"] = shortDeviceID(peer) }
        if let detail { line["detail"] = detail }
        guard let data = try? JSONSerialization.data(withJSONObject: line), let text = String(data: data, encoding: .utf8) else { return }
        let url = directory.appendingPathComponent("events.jsonl")
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1 else { return }
        try? handle.write(contentsOf: Data((text + "\n").utf8))
    }
}
