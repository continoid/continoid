import Combine
import SwiftUI

enum AndroidDownload {
    static var title: String { L10n.text("androidDownload.title", fallback: "Download Continoid for Android") }
    static var subtitle: String { L10n.text("androidDownload.subtitle", fallback: "Scan with your Android device’s camera.") }

    private static let assetBase = SettingsLinks.releases.appendingPathComponent("download", isDirectory: true)

    static func resolveURL() async -> URL {
        let feedBase = assetBase.appendingPathComponent("channels")
        let request = URLRequest(url: UpdateChannel.stable.feedURL(base: feedBase), timeoutInterval: 4)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let url = apkURL(from: data) else { return SettingsLinks.releases }
        return url
    }

    static func apkURL(from data: Data) -> URL? {
        guard let feed = try? UpdateFeeds.parse(data, expectedChannel: .stable, appID: "com.continoid.app",
                                                assetURLPrefix: assetBase.absoluteString),
              let asset = feed.android, let url = URL(string: asset.url),
              url.pathExtension.lowercased() == "apk" else { return nil }
        return url
    }
}

struct AndroidDownloadCode: View {
    @State private var destination: Destination?
    @State private var generation = UUID()
    @State private var webOnly = false
    @State private var localUnavailable = false
    @Environment(\.brand) private var c
    @Environment(\.openURL) private var openURL
    @Environment(\.snapshotRendering) private var snapshot

    private struct Destination {
        let url: URL
        let image: NSImage?
        let deadline: Date?

        init(url: URL, deadline: Date? = nil) {
            self.url = url
            self.deadline = deadline
            image = QRCodeImage.make(for: url)
        }
    }

    var body: some View {
        let displayed = snapshot ? Destination(url: SettingsLinks.releases) : destination
        HStack(spacing: 16) {
            Group {
                if let image = displayed?.image {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .accessibilityLabel(L10n.text("androidDownload.qrLabel", fallback: "Android download QR code"))
                } else if displayed == nil {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(L10n.text("androidDownload.loading", fallback: "Loading download link"))
                } else {
                    Image(systemName: "link")
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 136, height: 136)

            VStack(alignment: .leading, spacing: 6) {
                Text(AndroidDownload.title)
                    .font(BrandFont.body(15, .semibold))
                    .foregroundStyle(c.on)
                    .accessibilityAddTraits(.isHeader)
                Text(instructions(for: displayed?.url))
                    .font(BrandFont.body(13))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                if let displayed {
                    if let deadline = displayed.deadline { QRCountdown(deadline: deadline) }
                    if displayed.image == nil {
                        Text(displayed.url.absoluteString).font(.caption).textSelection(.enabled)
                    }
                    Button(L10n.text("androidDownload.link", fallback: "Open download link")) {
                        openURL(displayed.url)
                    }
                    .buttonStyle(MacLinkStyle())
                    .font(BrandFont.body(12, .medium))
                    .foregroundStyle(c.pri)
                }
                if displayed?.deadline != nil {
                    Button(L10n.text("androidDownload.useWeb", fallback: "Use web download instead")) {
                        webOnly = true
                        generation = UUID()
                    }
                    .macClickPointer()
                }
                if localUnavailable {
                    Text(L10n.text("androidDownload.webFallback", fallback: "The local download is unavailable. This link uses the web."))
                        .font(.caption)
                    Button(L10n.text("androidDownload.retryLocal", fallback: "Try a new local download link")) {
                        webOnly = false
                        generation = UUID()
                    }
                    .macClickPointer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: generation) {
            guard !snapshot else { return }
            await showDownload()
        }
    }

    private func instructions(for url: URL?) -> String {
        if url?.scheme == "http" {
            return L10n.text("androidDownload.local", fallback: "Connect your device to the same Wi-Fi as this Mac and scan with its camera. Keep this screen open until the download finishes.")
        }
        if url == SettingsLinks.releases {
            return L10n.text("androidDownload.releases", fallback: "Scan with your device’s camera, then choose the Android APK on the releases page.")
        }
        return AndroidDownload.subtitle
    }

    @MainActor
    private func showDownload() async {
        destination = nil
        localUnavailable = false
        if !webOnly, let installer = LocalPairingPage.bundledInstaller, let host = LocalPairingPage.preferredHost() {
            let page = LocalPairingPage(host: host, installer: installer)
            page.start()
            for await (url, failed) in page.$url.combineLatest(page.$failed).values {
                if failed { break }
                if let url { destination = Destination(url: url, deadline: page.expiresAt) }
            }
            page.expire()
            guard !Task.isCancelled else { return }
            localUnavailable = true
        }
        guard !Task.isCancelled else { return }
        destination = nil
        let url = await AndroidDownload.resolveURL()
        guard !Task.isCancelled else { return }
        destination = Destination(url: url)
    }
}

struct AndroidDownloadRow: View {
    @State private var showsCode = false
    @Environment(\.brand) private var c

    var body: some View {
        SettingsRow(title: AndroidDownload.title,
                    subtitle: AndroidDownload.subtitle, divider: false) {
            Button(L10n.text("androidDownload.showInstaller", fallback: "Show download QR")) { showsCode.toggle() }
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                .popover(isPresented: $showsCode, arrowEdge: .bottom) {
                    AndroidDownloadCode()
                        .padding(16)
                        .frame(width: 370)
                        .environment(\.brand, c)
                }
        }
    }
}
