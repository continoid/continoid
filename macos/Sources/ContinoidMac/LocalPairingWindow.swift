import AppKit
import Network
import SwiftUI

/// Serves the bundled installer and, when a device ID is supplied, the local pairing page.
@MainActor
final class LocalPairingPage: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var failed = false
    @Published private(set) var expiresAt: Date?
    static let lifetime: TimeInterval = 600
    private static let installerType = "application/vnd.android.package-archive"
    static let bundledInstaller = Bundle.main.url(forResource: "Continoid-Android", withExtension: "apk")
    let installer: URL?
    private let host: String
    private let deviceID: String?
    private var token = ""
    private var downloads: Set<UUID> = []
    private var chunkTimeouts: [UUID: DispatchWorkItem] = [:]
    private var listener: NWListener?
    private var clients: [UUID: NWConnection] = [:]

    init(host: String, deviceID: String? = nil, installer: URL?) {
        self.host = host
        self.deviceID = deviceID
        self.installer = installer
    }

    var appLink: URL? {
        guard let deviceID, let localPort = url?.port, let expiresAt else { return nil }
        let expires = Int(expiresAt.timeIntervalSince1970)
        // The fragment stays on the phone. The browser can use the last two fields to open the LAN installer page.
        var link = URLComponents()
        link.scheme = "https"
        link.host = "continoid.github.io"
        link.path = "/pair/"
        link.fragment = "\(host):\(TestInstance.listeningPort):\(deviceID):\(expires):\(localPort):\(token)"
        return link.url
    }

    static func preferredHost() -> String? {
        let names = localInterfaceNames()
        let addresses = localIPv4Networks().compactMap { network -> String? in
            let ip = network.address
            guard ip >> 24 == 10 || ip >> 20 == 0xAC1 || ip >> 16 == 0xC0A8 else { return nil }
            return [24, 16, 8, 0].map { String((ip >> $0) & 255) }.joined(separator: ".")
        }
        return addresses.first { names[$0] == "en0" } ?? addresses.first { names[$0]?.hasPrefix("en") == true }
            ?? addresses.first
    }

    func start() {
        guard listener == nil else { return }
        failed = false
        token = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        guard deviceID.map({ UUID(uuidString: $0) != nil }) ?? (installer != nil) else { failed = true; return }
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: .any)
            let server = try NWListener(using: params)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] state in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready:
                        if let port = server.port {
                            let path = self.deviceID == nil ? "\(self.token)/android.apk" : self.token
                            self.expiresAt = Date().addingTimeInterval(Self.lifetime)
                            self.url = URL(string: "http://\(self.host):\(port.rawValue)/\(path)")
                            DispatchQueue.main.asyncAfter(deadline: .now() + Self.lifetime) { [weak self, weak server] in
                                guard let self, let server, self.listener === server else { return }
                                self.expire()
                            }
                        }
                    case .failed:
                        self.expire()
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated {
                    guard let self, self.clients.count < 8 else { connection.cancel(); return }
                    let id = UUID()
                    self.clients[id] = connection
                    connection.start(queue: .main)
                    self.read(connection, id: id, data: Data())
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                        if let self, !self.downloads.contains(id) { self.end(id) }
                    }
                }
            }
            server.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak server] in
                guard let self, let server, self.listener === server, self.url == nil else { return }
                self.expire()
            }
        } catch {
            failed = true
        }
    }

    func regenerate() {
        expire()
        start()
    }

    func expire() {
        listener?.cancel()
        listener = nil
        for id in Set(clients.keys).subtracting(downloads) { end(id) }
        expiresAt = nil
        url = nil
        failed = true
    }

    func stop() {
        expire()
        for id in Array(clients.keys) { end(id) }
    }

    private func end(_ id: UUID) {
        downloads.remove(id)
        chunkTimeouts.removeValue(forKey: id)?.cancel()
        clients.removeValue(forKey: id)?.cancel()
    }

    private func read(_ client: NWConnection, id: UUID, data: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 4096 - data.count) { [weak self, weak client] bytes, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, let client else { return }
                guard let bytes, error == nil else { self.end(id); return }
                var buffer = data
                buffer.append(bytes)
                if let end = buffer.range(of: Data("\r\n\r\n".utf8)),
                   let headers = String(data: buffer[..<end.lowerBound], encoding: .utf8) {
                    self.respond(to: headers, client: client, id: id)
                } else if complete || buffer.count >= 4096 {
                    self.end(id)
                } else {
                    self.read(client, id: id, data: buffer)
                }
            }
        }
    }

    private func respond(to headers: String, client: NWConnection, id: UUID) {
        let lines = headers.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        let browserHost = url?.host.map { "\($0):\(url?.port ?? 0)" }
        func header(_ name: String) -> String? {
            let prefix = name + ":"
            return lines.dropFirst().first { $0.lowercased().hasPrefix(prefix) }?
                .dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        }
        guard first.count == 3, first[0] == "GET", let browserHost, header("host") == browserHost else { end(id); return }
        switch (first[1], deviceID) {
        case ("/\(token)", let deviceID?):
            let html = Self.pairingHTML(language: Self.language(header("accept-language")), host: host,
                                        port: TestInstance.listeningPort, deviceID: deviceID,
                                        installerPath: installer == nil ? nil : "/\(token)/android.apk")
            reply(client, id: id, status: "200 OK", type: "text/html; charset=utf-8", data: Data(html.utf8))
        case ("/\(token)/android.apk", _):
            guard let installer, let data = try? Data(contentsOf: installer, options: .mappedIfSafe),
                  !data.isEmpty, data.count <= 150_000_000 else {
                reply(client, id: id, status: "404 Not Found", type: "text/plain", data: Data())
                return
            }
            let rangeHeader = header("range")
            let range = rangeHeader.flatMap { Self.installerRange($0, size: data.count) }
            if rangeHeader != nil, range == nil {
                reply(client, id: id, status: "416 Range Not Satisfiable", type: Self.installerType, data: Data(),
                      extra: "Accept-Ranges: bytes\r\nContent-Range: bytes */\(data.count)\r\n")
                return
            }
            let body = range ?? data.startIndex..<data.endIndex
            let extra = "Accept-Ranges: bytes\r\n" + (range.map { "Content-Range: bytes \($0.lowerBound)-\($0.upperBound - 1)/\(data.count)\r\n" } ?? "")
            downloads.insert(id)
            reply(client, id: id, status: range == nil ? "200 OK" : "206 Partial Content", type: Self.installerType,
                  data: data, range: body, extra: extra)
        default:
            reply(client, id: id, status: "404 Not Found", type: "text/plain", data: Data())
        }
    }

    static func installerRange(_ header: String, size: Int) -> Range<Int>? {
        guard size > 0, header.hasPrefix("bytes=") else { return nil }
        let bounds = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        if bounds[0].isEmpty {
            guard let suffix = Int(bounds[1]), suffix > 0 else { return nil }
            return max(0, size - suffix)..<size
        }
        guard let start = Int(bounds[0]), (0..<size).contains(start) else { return nil }
        if bounds[1].isEmpty { return start..<size }
        guard let end = Int(bounds[1]), end >= start else { return nil }
        return start..<(min(end, size - 1) + 1)
    }

    static func language(_ accept: String?, fallback: String = L10n.bundle.preferredLocalizations.first ?? "en") -> String {
        let choices = (accept ?? "").split(separator: ",").compactMap { item -> (String, Double)? in
            let parts = item.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard let language = parts.first?.split(separator: "-").first,
                  language == "en" || language == "ru" else { return nil }
            let quality = parts.dropFirst().first(where: { $0.hasPrefix("q=") }).map { Double($0.dropFirst(2)) ?? 0 } ?? 1
            return quality > 0 ? (String(language), quality) : nil
        }
        return choices.sorted(by: { $0.1 > $1.1 }).first?.0 ?? (fallback.hasPrefix("ru") ? "ru" : "en")
    }

    static func pairingHTML(language: String, host: String, port: UInt16, deviceID: String, installerPath: String?) -> String {
        let russian = language == "ru"
        let title = russian ? "Сопряжение с Continoid" : "Pair with Continoid"
        let network = russian ? "Подключите Mac и телефон к одной локальной сети." : "Keep this Mac and phone on the same local network."
        let installer = russian ? "Установить или обновить приложение для Android" : "Install or update the Android app"
        let open = russian ? "Открыть Continoid для сопряжения" : "Open Continoid to pair"
        let verify = russian ? "Перед подтверждением убедитесь, что шестизначные коды совпадают." : "Check that both devices show the same six-digit code before approving."
        let install = installerPath.map { #"<p><a href="\#($0)">\#(installer)</a></p>"# } ?? ""
        let link = "continoid://lan-pair?host=\(host)&amp;port=\(port)&amp;device=\(deviceID)"
        return """
        <!doctype html><html lang="\(russian ? "ru" : "en")"><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(title)</title><h1>\(title)</h1>
        <p>\(network)</p>
        \(install)
        <p><a href="\(link)">\(open)</a></p>
        <p>\(verify)</p></html>
        """
    }

    private func reply(_ client: NWConnection, id: UUID, status: String, type: String, data: Data,
                       range: Range<Int>? = nil, extra: String = "") {
        let body = range ?? data.startIndex..<data.endIndex
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
            + "Connection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
            + "X-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; frame-ancestors 'none'\r\n"
            + extra + "\r\n"
        client.send(content: Data(head.utf8), completion: .contentProcessed { error in
            MainActor.assumeIsolated {
                if error != nil { self.end(id) }
                else { self.sendChunk(client, id: id, data: data, remaining: body) }
            }
        })
    }

    private func sendChunk(_ client: NWConnection, id: UUID, data: Data, remaining: Range<Int>) {
        guard clients[id] === client else { return }
        let next = min(remaining.upperBound, remaining.lowerBound + 256 * 1024)
        let last = next == remaining.upperBound
        // A slow download keeps going while it makes progress. Only a stalled chunk is timed out.
        let timeout = DispatchWorkItem { [weak self] in self?.end(id) }
        chunkTimeouts[id] = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: timeout)
        client.send(content: data.subdata(in: remaining.lowerBound..<next),
                    contentContext: last ? .finalMessage : .defaultMessage, isComplete: true,
                    completion: .contentProcessed { error in
            MainActor.assumeIsolated {
                self.chunkTimeouts.removeValue(forKey: id)?.cancel()
                if last || error != nil { self.end(id) }
                else { self.sendChunk(client, id: id, data: data, remaining: next..<remaining.upperBound) }
            }
        })
    }

}

@MainActor
final class LocalPairingWindow: NSObject, NSWindowDelegate {
    private static let shared = LocalPairingWindow()
    private var window: NSWindow?
    private weak var returnWindow: NSWindow?
    private var page: LocalPairingPage?

    static func show(pairing: PairingCoordinator) {
        shared.present(pairing: pairing)
    }

    private func present(pairing: PairingCoordinator) {
        if let window { ContinoidWindows.activateAndShow(window); return }
        guard let host = LocalPairingPage.preferredHost() else {
            let alert = NSAlert()
            alert.messageText = L10n.text("localPair.noNetwork", fallback: "Connect this Mac to a local IPv4 network to pair by QR code.")
            alert.runModal()
            return
        }
        let page = LocalPairingPage(host: host, deviceID: pairing.localPairingDeviceID, installer: LocalPairingPage.bundledInstaller)
        switch pairing.pairingFlow {
        case .paired, .failed: pairing.cancel()
        default: break
        }
        returnWindow = NSApp.keyWindow
        let view = LocalPairingView(page: page, pairing: pairing)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = L10n.text("localPair.title", fallback: "Pair with a QR code")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.page = page
        self.window = window
        page.start()
        pairing.armPairing()
        ContinoidWindows.activateAndShow(window)
    }

    func windowWillClose(_ notification: Notification) {
        page?.expire()
        page = nil
        window = nil
        if let previous = returnWindow, previous.isVisible {
            DispatchQueue.main.async { [weak previous] in previous?.makeKeyAndOrderFront(nil) }
        }
        returnWindow = nil
    }
}

private struct LocalPairingView: View {
    @ObservedObject var page: LocalPairingPage
    @ObservedObject var pairing: PairingCoordinator
    @State private var openDirectly = false

    var body: some View {
        BrandRoot(reduceMotion: false) {
            VStack(spacing: 14) {
                switch pairing.pairingFlow {
                case .idle, .connected:
                    qrContent
                default:
                    PairingFlowContent(state: pairing.pairingFlow, actions: .live(pairing))
                }
            }
            .padding(22)
            .frame(width: 410)
        }
    }

    @ViewBuilder private var qrContent: some View {
        VStack(spacing: 14) {
            if let url = page.url {
                let appLink = openDirectly ? page.appLink : nil
                if let image = QRCodeImage.make(for: appLink ?? url) {
                    Image(nsImage: image).interpolation(.none).resizable().frame(width: 200, height: 200)
                        .accessibilityLabel(L10n.text("localPair.title", fallback: "Pair with a QR code"))
                }
                Text(appLink == nil
                     ? L10n.text("localPair.instructions", fallback: "Scan with your device’s camera. Open Continoid and check that the six-digit code matches.")
                     : L10n.text("localPair.directInstructions", fallback: "If Continoid is installed, scan with your device’s camera to open it. Check that the six-digit code matches."))
                    .fixedSize(horizontal: false, vertical: true)
                if appLink == nil {
                    Text(url.absoluteString).font(.caption.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(L10n.text("localPair.openDirectly", fallback: "Open Continoid directly on Android"), isOn: $openDirectly)
                if let deadline = page.expiresAt {
                    QRCountdown(deadline: deadline)
                }
                Text(approvalStatus)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.text("localPair.allow", fallback: "Allow pairing for two more minutes"), action: pairing.armPairing)
                    .buttonStyle(.borderedProminent).macClickPointer()
                    .controlSize(.regular)
            } else if page.failed {
                Text(L10n.text("localPair.closed.retry", fallback: "The local pairing link is unavailable or has expired. Generate a new code to try again."))
            } else {
                ProgressView()
            }
            if page.url != nil || page.failed {
                Button(L10n.text("localPair.regenerate", fallback: "Generate new QR code")) {
                    page.regenerate()
                    pairing.armPairing()
                }
                .macClickPointer()
            }
            if let request = pairing.pairingRequest {
                PairingRequestContent(request: request, onAllow: pairing.armPairing, onDismiss: pairing.dismissPairingRequest)
            }
            Link(AndroidDownload.title, destination: SettingsLinks.releases)
                .macClickPointer()
        }
        .multilineTextAlignment(.center)
    }

    private var approvalStatus: String {
        if pairing.armedRemainingSeconds > 0 {
            return String(format: L10n.text("localPair.approvalRemaining", fallback: "Pairing approval: %d seconds left"),
                          pairing.armedRemainingSeconds)
        }
        if pairing.pairingArmed {
            return L10n.text("localPair.approvalHeld", fallback: "Pairing is allowed while setup is open.")
        }
        return L10n.text("localPair.approvalExpired", fallback: "Pairing approval expired. Allow pairing again before opening Continoid on the device.")
    }
}

struct QRCountdown: View {
    let deadline: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let time = max(0, Int(ceil(deadline.timeIntervalSince(context.date))))
            Text(String(format: L10n.text("localPair.linkRemaining", fallback: "Local link expires in %d:%02d"), time / 60, time % 60))
                .font(.caption.monospacedDigit())
        }
    }
}
