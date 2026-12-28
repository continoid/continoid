import AppKit
import Combine
import SwiftUI

// The optimisation chip ("Original", "Optimised · −68%") with its per-send popover, the estimate behind
// it and the per-transfer overrides shared by the send window and Tray.

// MARK: - Chip label and estimate

enum OptimizationLabel {
    /// The chip text for `options`, with the measured or estimated saving when known.
    static func chip(_ options: SendOptimization, saving: Double?, compact: Bool = false) -> String {
        if options.isOriginal { return L10n.text("chip.original", fallback: "Original") }
        if options.imageMode == .original && options.videoMode == .original && options.folderMode == .asIs {
            let locationOnly = options.stripLocation && !options.stripCamera && !options.stripDates
            if compact {
                return locationOnly
                    ? L10n.text("chip.noLocation", fallback: "Original, no location")
                    : L10n.text("chip.noMetadata", fallback: "Original, metadata removed")
            }
            return locationOnly
                ? L10n.text("chip.fullSizeNoLocation", fallback: "Full size · remove photo location")
                : L10n.text("chip.fullSizeNoMetadata", fallback: "Full size · remove photo metadata")
        }
        let base = L10n.text("chip.optimised", fallback: "Optimised")
        guard let saving, saving >= 0.01 else { return base }
        return "\(base) \u{00B7} \u{2212}\(Int((saving * 100).rounded()))%"
    }

    /// Fraction saved: 0.68 for 100 MB sent as 32 MB.
    static func saving(original: Int64, optimized: Int64) -> Double? {
        guard original > 0 else { return nil }
        return max(0, Double(original - optimized) / Double(original))
    }
}

/// Measures what the chosen settings would save on the items about to be sent: images are optimised for
/// real (the copies land in the cache, so the send itself is then instant), videos are estimated from their
/// bitrate, folders and other files count as unchanged. Bounded, cancelled when the selection changes.
@MainActor
final class SendEstimator: ObservableObject {
    @Published private(set) var saving: Double?

    nonisolated static let maximumImages = 40
    nonisolated static let maximumImageBytes: Int64 = 400 * 1024 * 1024

    private var task: Task<Void, Never>?
    private var cancel = OptimizerCancel()
    private var lastKey = ""

    func update(urls: [URL], options: SendOptimization) {
        let key = urls.map(\.path).joined(separator: "\n") + "|\(options.imageFingerprint)|\(options.videoFingerprint)|\(options.folderMode.rawValue)"
        guard key != lastKey else { return }
        lastKey = key
        task?.cancel()
        cancel.cancel()
        saving = nil
        guard !urls.isEmpty, !options.isOriginal else { return }
        let cancel = OptimizerCancel()
        self.cancel = cancel
        task = Task.detached(priority: .utility) { [weak self] in
            var original: Int64 = 0
            var optimized: Int64 = 0
            var images = 0
            var imageBytes: Int64 = 0
            for url in urls {
                if cancel.isCancelled { return }
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard SendOptimizer.mightChange(url, with: options) else {
                    original += size
                    optimized += size
                    continue
                }
                let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
                if type?.conforms(to: .image) == true {
                    images += 1
                    imageBytes += size
                    if images > Self.maximumImages || imageBytes > Self.maximumImageBytes { continue }
                    if let item = try? await SendOptimizer.optimize(url, with: options, cancel: cancel) {
                        original += item.originalBytes
                        optimized += item.outputBytes
                    }
                } else if let estimate = await SendOptimizer.estimatedVideoBytes(url, options: options) {
                    original += size
                    optimized += min(size, estimate)
                } else {
                    original += size
                    optimized += size
                }
            }
            let value = OptimizationLabel.saving(original: original, optimized: optimized)
            await MainActor.run { [weak self] in
                guard let self, !cancel.isCancelled else { return }
                self.saving = value
            }
        }
    }
}

// MARK: - Per-send popover

/// The chip's popover: change the settings for this send only.
struct SendOptimizationPopover: View {
    let options: SendOptimization
    let defaults: SendOptimization
    let change: (SendOptimization) -> Void
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("chip.popover.title", fallback: "For this send"))
                .font(BrandFont.heading(14))
                .foregroundStyle(c.on)
            row(L10n.text("optimize.images", fallback: "Photos")) {
                menu(imageTitle(options)) {
                    [PopUpMenuItem(title: L10n.text("optimize.images.original", fallback: "Original size"), checked: options.imageMode == .original) {
                        var next = options; next.imageMode = .original; change(next)
                    }] + SendOptimization.maxEdgeChoices.map { edge in
                        PopUpMenuItem(title: edgeTitle(edge), checked: options.imageMode == .optimize && options.maxEdge == edge) {
                            var next = options; next.imageMode = .optimize; next.maxEdge = edge; change(next)
                        }
                    }
                }
            }
            if options.imageMode == .optimize {
                row(L10n.text("optimize.format", fallback: "Format")) {
                    menu("\(formatTitle(options.format)), \(options.quality)") {
                        SendOptimization.ImageFormat.allCases.flatMap { format in
                            SendOptimization.qualityChoices.map { quality in
                                PopUpMenuItem(title: "\(formatTitle(format)), \(String(format: L10n.text("optimize.quality.value", fallback: "quality %d"), quality))",
                                              checked: options.format == format && options.quality == quality) {
                                    var next = options; next.format = format; next.quality = quality; change(next)
                                }
                            }
                        }
                    }
                }
            }
            row(L10n.text("optimize.videos", fallback: "Videos")) {
                menu(videoTitle(options.videoMode)) {
                    SendOptimization.VideoMode.allCases.map { mode in
                        PopUpMenuItem(title: videoTitle(mode), checked: options.videoMode == mode) { var next = options; next.videoMode = mode; change(next) }
                    }
                }
            }
            row(L10n.text("optimize.folders", fallback: "Folders")) {
                menu(folderTitle(options.folderMode)) {
                    SendOptimization.FolderMode.allCases.map { mode in
                        PopUpMenuItem(title: folderTitle(mode), checked: options.folderMode == mode) { var next = options; next.folderMode = mode; change(next) }
                    }
                }
            }
            Toggle(isOn: Binding(get: { options.stripLocation }, set: { var next = options; next.stripLocation = $0; change(next) })) {
                Text(L10n.text("optimize.strip.photoLocation", fallback: "Remove location from supported photos"))
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on)
            }
            .toggleStyle(BrandSwitchStyle(compact: true))
            Text(L10n.text("chip.popover.copyNote", fallback: "These choices apply to the sent copies. Source files stay as they are."))
                .font(BrandFont.body(11))
                .foregroundStyle(c.on2)
                .fixedSize(horizontal: false, vertical: true)
            if defaults != options {
                Button(L10n.text("chip.useDefaults", fallback: "Use defaults")) { change(defaults) }
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 24))
            }
        }
        .padding(16)
        .frame(width: 300)
        .macWindowBackdrop(.popover)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).font(BrandFont.body(12)).foregroundStyle(c.on2)
            Spacer()
            content()
        }
    }

    private func menu(_ value: String, items: @escaping () -> [PopUpMenuItem]) -> some View {
        ChoiceButton(value: value, items: items)
    }
}

func edgeTitle(_ edge: Int) -> String { String(format: L10n.text("optimize.edge", fallback: "Up to %d px"), edge) }

func formatTitle(_ format: SendOptimization.ImageFormat) -> String {
    switch format {
    case .jpeg: "JPEG"
    case .webp: "WebP"
    }
}

func imageTitle(_ options: SendOptimization) -> String {
    options.imageMode == .original ? L10n.text("optimize.images.original", fallback: "Original size") : edgeTitle(options.maxEdge)
}

func videoTitle(_ mode: SendOptimization.VideoMode) -> String {
    switch mode {
    case .original: L10n.text("optimize.video.original", fallback: "Original")
    case .hd1080Balanced: L10n.text("optimize.video.1080", fallback: "1080p, balanced")
    case .hd1080Small: L10n.text("optimize.video.1080small", fallback: "1080p, small")
    case .hd720Balanced: L10n.text("optimize.video.720", fallback: "720p, balanced")
    case .hd720Small: L10n.text("optimize.video.720small", fallback: "720p, small")
    }
}

func folderTitle(_ mode: SendOptimization.FolderMode) -> String {
    switch mode {
    case .asIs: L10n.text("optimize.folders.asIs", fallback: "Keep as folder")
    case .zip: L10n.text("optimize.folders.zip", fallback: "ZIP archive")
    }
}

/// The chip plus its popover, for the send sheet and the Tray.
struct OptimizationChipButton: View {
    let options: SendOptimization
    let defaults: SendOptimization
    let saving: Double?
    let change: (SendOptimization) -> Void
    @State private var open = false

    var body: some View {
        OptimizationChip(label: OptimizationLabel.chip(options, saving: saving),
                         compactLabel: OptimizationLabel.chip(options, saving: saving, compact: true)) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .top) {
                BrandRoot(reduceMotion: UserDefaults.standard.bool(forKey: "settings.reduceMotion")) {
                    SendOptimizationPopover(options: options, defaults: defaults, change: change)
                }
            }
    }
}
