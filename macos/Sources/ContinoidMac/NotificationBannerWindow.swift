import AppKit
import SwiftUI

// MARK: - Banner model

struct NotificationBannerAction: Identifiable, Equatable {
    enum Kind: Equatable {
        case remote(token: String, allowsReply: Bool)
        case smsReply
        case copyCode(reference: String)
    }

    let id: String
    let title: String
    let kind: Kind

    var allowsReply: Bool {
        switch kind {
        case let .remote(_, allowsReply): allowsReply
        case .smsReply: true
        case .copyCode: false
        }
    }
}

struct NotificationBannerItem: Identifiable, Equatable {
    let id: String
    let deviceID: String
    let notificationID: String
    let packageName: String
    let applicationName: String
    let title: String
    let subtitle: String?
    let body: String
    let applicationIconData: Data?
    let isEmail: Bool
    let codeReference: String?
    let smsThreadID: Int?
    let opensConversation: Bool
    let actions: [NotificationBannerAction]
    let eventID: String?
    var codeCopied = false
    var codeCopiedAutomatically = false
    var automaticallyCopiedCode: String?

    var visibleActions: [NotificationBannerAction] {
        guard codeCopiedAutomatically else { return actions }
        return actions.filter { action in
            if case .copyCode = action.kind { return false }
            return true
        }
    }
}

// MARK: - Banner view

struct NotificationBannerView: View {
    let item: NotificationBannerItem
    let onHover: (Bool) -> Void
    let onDismiss: () -> Void
    let onClick: () -> Void
    let onAction: (NotificationBannerAction, String?) -> Void
    let onReply: () -> Void
    var onReplyingChanged: (Bool) -> Void = { _ in }
    var onLayoutNeeded: () -> Void = {}

    @State private var replyingAction: NotificationBannerAction?
    @State private var replyText = ""
    @State private var hovering = false
    @FocusState private var replyFocused: Bool
    @Environment(\.brand) private var c

    static let width: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    if replyingAction == nil { onClick() }
                } label: {
                    HStack(alignment: .top, spacing: 11) {
                        SourceAppIconView(
                            iconData: item.applicationIconData,
                            packageName: item.packageName,
                            applicationName: item.applicationName,
                            isEmail: item.isEmail,
                            size: 38
                        )
                        .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(BrandFont.body(13, .semibold))
                                .foregroundStyle(c.on)
                                .lineLimit(1)

                            if let subtitle = item.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(BrandFont.body(12, .medium))
                                    .foregroundStyle(c.on.opacity(0.9))
                                    .lineLimit(1)
                            }

                            if !item.body.isEmpty {
                                Text(item.body)
                                    .font(BrandFont.body(12))
                                    .foregroundStyle(c.on2)
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if item.codeCopied && item.automaticallyCopiedCode == nil {
                                Text(item.codeCopiedAutomatically
                                     ? L10n.text("codes.notification.copiedAutomatically", fallback: "Code copied automatically")
                                     : L10n.text("codes.notification.copied", fallback: "Code copied"))
                                    .font(BrandFont.body(12))
                                    .foregroundStyle(c.on2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(MacActionStyle())
                .disabled(replyingAction != nil)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(c.on2)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(c.s3))
                        .contentShape(Circle())
                }
                .buttonStyle(MacActionStyle(radius: 100))
                .accessibilityLabel(L10n.text("action.dismiss", fallback: "Dismiss"))
            }

            if let code = item.automaticallyCopiedCode {
                HStack(spacing: 12) {
                    Text(code)
                        .font(.system(size: 20, weight: .semibold, design: .monospaced))
                        .foregroundStyle(c.on)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)

                    Spacer(minLength: 0)

                    Label(L10n.text("codes.float.copied", fallback: "Copied"), systemImage: "checkmark")
                        .font(BrandFont.body(12, .semibold))
                        .foregroundStyle(c.good)
                        .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(c.s2))
            }

            if let activeReply = replyingAction {
                HStack(spacing: 8) {
                    TextField(L10n.text("sms.reply.placeholder", fallback: "Text message"), text: $replyText)
                        .textFieldStyle(.roundedBorder)
                        .focused($replyFocused)
                        .onSubmit { submitReply(activeReply) }

                    Button(L10n.text("sms.send", fallback: "Send")) {
                        submitReply(activeReply)
                    }
                    .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                    .disabled(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .onExitCommand {
                    resetReply()
                }
            } else if !item.visibleActions.isEmpty {
                BannerActionFlowLayout(spacing: 12, rowSpacing: 6) {
                    ForEach(item.visibleActions) { action in
                        Button {
                            if action.allowsReply {
                                replyingAction = action
                                onReplyingChanged(true)
                                onHover(true)
                                onReply()
                                DispatchQueue.main.async { replyFocused = true }
                            } else {
                                onAction(action, nil)
                            }
                        } label: {
                            Text(action.title).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PillButtonStyle(kind: .tonal, height: 26, horizontalPadding: 10))
                        .help(action.title)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(width: Self.width, alignment: .leading)
        .background { MacFloatingGlassBackdrop(cornerRadius: 18) }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onHover { isOver in
            hovering = isOver
            onHover(isOver || replyingAction != nil)
        }
        .onChange(of: replyingAction) { _ in
            DispatchQueue.main.async { onLayoutNeeded() }
        }
        .onChange(of: item.visibleActions) { actions in
            if let replyingAction, !actions.contains(replyingAction) { resetReply() }
        }
    }

    private func submitReply(_ action: NotificationBannerAction) {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAction(action, trimmed)
        resetReply()
    }

    private func resetReply() {
        replyingAction = nil
        replyText = ""
        onReplyingChanged(false)
        onHover(hovering)
    }

}

/// Lays banner actions out in rows: three email actions fit on one line across the full banner
/// width, while a longer list wraps cleanly instead of leaving a ragged half-column.
struct BannerActionFlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 6

    private struct Row {
        var indices: [Int] = []
        var widths: [CGFloat] = []
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var result: [Row] = []
        var current = Row()
        var used: CGFloat = 0
        for index in subviews.indices {
            let ideal = subviews[index].sizeThatFits(.unspecified)
            let itemWidth = width.isFinite ? min(ideal.width, width) : ideal.width
            let needed = current.indices.isEmpty ? itemWidth : used + spacing + itemWidth
            if !current.indices.isEmpty && needed > width {
                result.append(current)
                current = Row()
                used = 0
            }
            used = current.indices.isEmpty ? itemWidth : used + spacing + itemWidth
            current.indices.append(index)
            current.widths.append(itemWidth)
            current.height = max(current.height, ideal.height)
        }
        if !current.indices.isEmpty { result.append(current) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? .infinity
        let width = proposed.isFinite ? proposed : 10_000
        let rows = rows(for: subviews, width: width)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * rowSpacing
        let naturalWidth = rows.map { row in
            row.widths.reduce(0, +) + CGFloat(max(0, row.widths.count - 1)) * spacing
        }.max() ?? 0
        return CGSize(width: proposed.isFinite ? proposed : naturalWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            let gaps = CGFloat(max(0, row.indices.count - 1)) * spacing
            let natural = row.widths.reduce(0, +) + gaps
            // Equal-width pills with equal gaps and equal edge padding. A row whose labels cannot fit
            // those widths keeps its natural widths instead of truncating them.
            let equalWidth = (bounds.width - gaps) / CGFloat(max(1, row.indices.count))
            let equal = row.widths.allSatisfy { $0 <= equalWidth + 0.5 }
            let extra = equal ? 0 : max(0, bounds.width - natural) / CGFloat(max(1, row.indices.count))
            var x = bounds.minX
            for (position, index) in row.indices.enumerated() {
                let itemWidth = equal ? equalWidth : row.widths[position] + extra
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: itemWidth, height: row.height)
                )
                x += itemWidth + spacing
            }
            y += row.height + rowSpacing
        }
    }
}

// MARK: - Window controller

private final class NotificationBannerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class NotificationBannerWindowController {
    var onDismiss: ((String, String) -> Void)?
    var onAction: ((String, String, String, String?) -> Void)?
    var onSmsReply: ((String, String, String) -> Void)?
    var onCopyCode: ((String) -> Bool)?
    var onOpenConversation: ((String, Int?) -> Void)?
    /// Lowest occupied Y edge in screen coordinates from higher-priority overlays (Call / Code cards).
    var avoidMinY: () -> CGFloat? = { nil }
    /// Where the stack positions itself. Tests replace this with an off-screen rect.
    var screenVisibleFrame: @MainActor () -> NSRect? = { (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame }
    var visiblePanels: [NSPanel] { entries.map(\.panel) }

    private struct Entry {
        var item: NotificationBannerItem
        var viewID: String?
        let panel: NotificationBannerPanel
        let host: NSHostingController<AnyView>
        var dismissWork: DispatchWorkItem?
        var hovered = false
        var replying = false
    }

    private var entries: [Entry] = []
    private let maxVisible = 3
    private let autoHideDelay: TimeInterval = 6.5
    private nonisolated(unsafe) var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        observeSystemChanges()
    }

    deinit {
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
    }

    @discardableResult
    func show(_ item: NotificationBannerItem, alert: Bool, sound: Bool = false) -> Bool {
        guard !ContinoidWindows.screenUnavailable() else { return false }

        if let idx = entries.firstIndex(where: { $0.item.id == item.id }) {
            guard alert || entries[idx].item != item else { return false }
            // A conversation keeps one banner, but a new message is the newest alert: it moves to the top
            // instead of updating underneath older ones, which read as the old notification again.
            var entry = entries.remove(at: idx)
            entry.item = item
            if !entry.replying { entry.viewID = item.eventID }
            entry.panel.sharingType = item.codeReference != nil ? .none : .readOnly
            entry.host.rootView = makeRootView(for: item, viewID: entry.viewID)
            if alert {
                entry.hovered = entry.panel.frame.contains(NSEvent.mouseLocation)
                entries.insert(entry, at: 0)
            } else {
                entries.insert(entry, at: min(idx, entries.count))
            }
            if !entry.replying { scheduleAutoHide(for: item.id) }
            layoutStack()
        } else {
            guard alert else { return false }
            while entries.count >= maxVisible {
                if let oldest = entries.last {
                    closeEntry(id: oldest.item.id, userDismissed: false)
                }
            }
            let host = NSHostingController(rootView: makeRootView(for: item, viewID: item.eventID))
            host.sizingOptions = [.preferredContentSize]
            let panel = NotificationBannerPanel(
                contentRect: NSRect(x: 0, y: 0, width: NotificationBannerView.width, height: 62),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
            )
            panel.contentViewController = host
            panel.identifier = NSUserInterfaceItemIdentifier("com.continoid.app.notification.\(item.id)")
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = true
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.sharingType = item.codeReference != nil ? .none : .readOnly
            host.view.layoutSubtreeIfNeeded()
            let size = host.view.fittingSize
            panel.setContentSize(NSSize(width: NotificationBannerView.width, height: max(62, size.height)))
            panel.alphaValue = 0

            entries.insert(Entry(item: item, viewID: item.eventID, panel: panel, host: host), at: 0)
            layoutStack()
            panel.orderFrontRegardless()
            ContinoidWindows.fadeIn(panel, duration: 0.16)
            scheduleAutoHide(for: item.id)
        }

        if alert && sound {
            if let sound = NSSound(named: NSSound.Name("Tink")) {
                sound.volume = 0.45
                sound.play()
            }
        }
        return true
    }

    func remove(_ id: String) {
        closeEntry(id: id, userDismissed: false)
    }

    func removeAll(deviceID: String) {
        for entry in entries where entry.item.deviceID == deviceID { remove(entry.item.id) }
    }

    func hideAll() {
        let ids = entries.map(\.item.id)
        for id in ids {
            closeEntry(id: id, userDismissed: false)
        }
    }

    func relayout() {
        layoutStack()
    }

    func markCopied(_ reference: String, code: String, automatically: Bool = false) {
        guard let entry = entries.first(where: { $0.item.codeReference == reference }) else { return }
        var item = entry.item
        item.codeCopied = true
        item.codeCopiedAutomatically = automatically
        item.automaticallyCopiedCode = automatically ? code : nil
        show(item, alert: false)
    }

    /// Keep the banner available for a retry if copying fails. A replaced banner cannot copy an older code.
    func copyCode(_ reference: String, from bannerID: String) {
        guard entries.contains(where: { $0.item.id == bannerID && $0.item.codeReference == reference }),
              onCopyCode?(reference) == true else { return }
        closeEntry(id: bannerID, userDismissed: false)
    }

    private func makeRootView(for item: NotificationBannerItem, viewID: String?) -> AnyView {
        let reduceMotion = UserDefaults.standard.bool(forKey: "settings.reduceMotion")
        return AnyView(
            BrandRoot(reduceMotion: reduceMotion) {
                NotificationBannerView(
                    item: item,
                    onHover: { [weak self] hovering in
                        self?.setHovered(hovering, id: item.id)
                    },
                    onDismiss: { [weak self] in
                        self?.closeEntry(id: item.id, userDismissed: true)
                    },
                    onClick: { [weak self] in
                        guard let self else { return }
                        if let codeRef = item.codeReference {
                            self.copyCode(codeRef, from: item.id)
                            return
                        } else if item.opensConversation {
                            self.onOpenConversation?(item.deviceID, item.smsThreadID)
                        }
                        self.closeEntry(id: item.id, userDismissed: false)
                    },
                    onAction: { [weak self] action, replyText in
                        guard let self else { return }
                        switch action.kind {
                        case let .copyCode(reference):
                            self.copyCode(reference, from: item.id)
                            return
                        case .smsReply:
                            if let replyText { self.onSmsReply?(item.notificationID, item.deviceID, replyText) }
                        case let .remote(token, _):
                            self.onAction?(item.notificationID, item.deviceID, token, replyText)
                        }
                        self.closeEntry(id: item.id, userDismissed: false)
                    },
                    onReply: { [weak self] in
                        self?.entries.first(where: { $0.item.id == item.id })?.panel.makeKey()
                    },
                    onReplyingChanged: { [weak self] replying in
                        guard let self, let idx = self.entries.firstIndex(where: { $0.item.id == item.id }) else { return }
                        self.entries[idx].replying = replying
                        if replying {
                            self.entries[idx].dismissWork?.cancel()
                            self.entries[idx].dismissWork = nil
                        } else {
                            self.scheduleAutoHide(for: item.id)
                        }
                    },
                    onLayoutNeeded: { [weak self] in
                        self?.layoutStack()
                    }
                )
                .id(viewID)
            }
        )
    }

    private func setHovered(_ hovering: Bool, id: String) {
        guard let idx = entries.firstIndex(where: { $0.item.id == id }) else { return }
        entries[idx].hovered = hovering
        if hovering || entries[idx].replying {
            entries[idx].dismissWork?.cancel()
            entries[idx].dismissWork = nil
        } else {
            scheduleAutoHide(for: id)
        }
    }

    private func scheduleAutoHide(for id: String) {
        guard let idx = entries.firstIndex(where: { $0.item.id == id }) else { return }
        entries[idx].dismissWork?.cancel()
        guard !entries[idx].hovered, !entries[idx].replying else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.closeEntry(id: id, userDismissed: false)
            }
        }
        entries[idx].dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + autoHideDelay, execute: work)
    }

    private func closeEntry(id: String, userDismissed: Bool) {
        guard let idx = entries.firstIndex(where: { $0.item.id == id }) else { return }
        let entry = entries.remove(at: idx)
        entry.dismissWork?.cancel()
        ContinoidWindows.orderOut(entry.panel)
        entry.panel.close()
        if userDismissed {
            onDismiss?(entry.item.notificationID, entry.item.deviceID)
        }
        layoutStack()
    }

    private func layoutStack() {
        guard let visible = screenVisibleFrame() else { return }
        let margin: CGFloat = 16
        let gap: CGFloat = 10
        var topY = visible.maxY - margin
        if let avoidY = avoidMinY() {
            topY = min(topY, avoidY - gap)
        }
        for entry in entries {
            entry.host.view.layoutSubtreeIfNeeded()
            let size = entry.host.view.fittingSize
            let height = max(62, size.height)
            entry.panel.setContentSize(NSSize(width: NotificationBannerView.width, height: height))
            let y = max(visible.minY + margin, topY - height)
            let x = visible.maxX - NotificationBannerView.width - margin
            entry.panel.setFrameOrigin(NSPoint(x: x, y: y))
            topY = y - gap
        }
    }

    private func observeSystemChanges() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            let obs = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideAll() }
            }
            observers.append((workspace, obs))
        }
        let lockObs = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideAll() }
        }
        observers.append((DistributedNotificationCenter.default(), lockObs))
    }
}
