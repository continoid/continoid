import AppKit
import SwiftUI

/*
 * The floating Copy code card (Rahul, 2026-10-31: "The Copy OTP notification and button should
 * float for 60 seconds. This will make it quickest to do.").
 *
 * A code from a message gets a notification banner with Copy code, and the macOS banner is gone
 * after a few seconds. This small card stays at the top right for 60 seconds (or until the code is
 * copied or the card is closed), so Copy is one click away while the code is still fresh.
 *
 * - It never takes focus: a non-activating panel that does not become key when clicked, so Copy
 *   followed at once by Command-V pastes into the app the person was in.
 * - It leaves the screen through ContinoidWindows (WindowLifecycle.swift), whose watchdog repairs a
 *   window that stays drawn. A locked screen, a sleeping display and a switched-out session close it
 *   on the spot, and it is not shown at all while the screen is locked.
 * - It is excluded from screenshots and screen sharing (`sharingType = .none`).
 * - The code is held by the card in memory only. It is never logged.
 *
 * A Time Sensitive notification (to keep the banner itself up longer) needs the restricted
 * `com.apple.developer.usernotifications.time-sensitive` entitlement, which must come from a
 * provisioning profile; none of this app's builds (Developer ID, Continoid or ad hoc signing) carries
 * one, and a restricted entitlement without its profile stops the app from launching. So the
 * notification keeps its normal level and this card is how the button stays on screen.
 */

// MARK: - Setting

/// Settings > Notifications > Codes from messages > Keep the copy button on screen for. Stored as
/// `settings.codes.float` on this Mac only (it is not one of the synced settings). A value this build
/// does not know reads as the default.
enum CodeFloatSetting: String, CaseIterable, Equatable {
    case sixty = "60"
    case thirty = "30"
    /// No floating card: the notification is all there is.
    case off

    static let defaultsKey = "settings.codes.float"
    static let `default`: CodeFloatSetting = .off

    static func stored(_ value: String?) -> CodeFloatSetting {
        value.flatMap(CodeFloatSetting.init(rawValue:)) ?? .default
    }

    /// How long the card stays; nil when there is no card.
    var seconds: TimeInterval? {
        switch self {
        case .sixty: 60
        case .thirty: 30
        case .off: nil
        }
    }

    var title: String {
        switch self {
        case .sixty: L10n.text("codes.float.60", fallback: "60 seconds")
        case .thirty: L10n.text("codes.float.30", fallback: "30 seconds")
        case .off: L10n.text("codes.float.off", fallback: "Only the notification")
        }
    }
}

// MARK: - Controller

/// What the card asks of the system. Tests replace each part to run time by hand or lock the screen.
@MainActor
struct CodeFloatEnvironment {
    /// Runs `work` after `delay` seconds on the main queue; the result cancels it.
    var schedule: @MainActor (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void
    /// The screen is locked or asleep: the card is not shown.
    var screenUnavailable: @MainActor () -> Bool
    var reduceMotion: @MainActor () -> Bool
    /// How long "Copied" shows before the card goes.
    var copiedLinger: TimeInterval = 1.2
    /// A fade that has not ended by then is cut short and the card emptied.
    var cleanupDelay: TimeInterval = ContinoidWindows.fadeDeadline + 0.2
    /// Where the card positions itself. Tests replace this with an off-screen rect.
    var screenVisibleFrame: @MainActor () -> NSRect? = { (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame }

    static var live: CodeFloatEnvironment {
        CodeFloatEnvironment(
            schedule: { delay, work in
                let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
                return { item.cancel() }
            },
            screenUnavailable: { ContinoidWindows.screenUnavailable() },
            reduceMotion: {
                UserDefaults.standard.bool(forKey: "settings.reduceMotion") || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            }
        )
    }
}

/// The code on the card. It stays set while the card fades out, so the card never shows empty.
@MainActor
final class CodeFloatContent: ObservableObject {
    @Published var card: LiveCodeCard?
    @Published var copied = false
    /// "Replaces the code from 1 min ago" while an older code from the same service is still live.
    @Published var replaces: String?
}

let codeFloatWindowIdentifier = NSUserInterfaceItemIdentifier("com.continoid.app.code-float")
/// Below the call card (`.statusBar`) and above notification banners (measured at 21 on macOS 26).
let codeFloatWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
let codeFloatWidth: CGFloat = 348
let codeFloatSize = NSSize(width: 348, height: 146)
/// The card with its "Replaces the code from ..." line.
let codeFloatReplacesSize = NSSize(width: 348, height: 164)

/// A panel that never activates the app. Esc closes it while it has keyboard focus.
final class CodeFloatPanel: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

@MainActor
final class CodeFloatWindowController {
    /// Copy was pressed on the card: the reference of the code to copy.
    var onCopy: (String) -> Void = { _ in }
    /// The frame of a window the card must not cover (the call card), if one is on screen.
    var avoid: () -> NSRect? = { nil }

    let content = CodeFloatContent()
    private let environment: CodeFloatEnvironment
    private let distributed: NotificationCenter
    private(set) var panel: CodeFloatPanel?
    /// A code should be on screen.
    private(set) var isShowing = false
    private var cancelClose: (() -> Void)?
    private var cancelCleanup: (() -> Void)?
    private nonisolated(unsafe) var observers: [(NotificationCenter, NSObjectProtocol)] = []

    deinit {
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
    }
    private var renderVersion = 0

    init(environment: CodeFloatEnvironment? = nil,
         distributed: NotificationCenter = DistributedNotificationCenter.default()) {
        self.environment = environment ?? .live
        self.distributed = distributed
        observeSystemChanges()
    }

    /// Shows `card` for `seconds`. A card already on screen takes the new code and starts the time
    /// again, without moving its top edge. Nothing shows while the screen is locked or asleep. The
    /// coordinator only ever passes the newest code; `replaces` names the older one it replaces.
    func show(_ card: LiveCodeCard, seconds: TimeInterval, replaces: String? = nil) {
        guard seconds > 0, !environment.screenUnavailable() else { return }
        cancelCleanup?()
        cancelCleanup = nil
        content.card = card
        content.copied = false
        content.replaces = replaces
        renderVersion &+= 1
        let panel: CodeFloatPanel
        if let existing = self.panel {
            panel = existing
            (existing.contentView as? NSHostingView<BrandRoot<CodeFloatView>>)?.rootView = makeRootView(version: renderVersion)
        } else {
            panel = makePanel()
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        let fittedHeight = panel.contentView?.fittingSize.height ?? (replaces == nil ? codeFloatSize.height : codeFloatReplacesSize.height)
        let size = NSSize(width: codeFloatWidth, height: max(124, fittedHeight))
        if panel.frame.size != size {
            // Keep the top edge where it was, so the Copy button only moves down.
            let top = panel.frame.maxY
            panel.setContentSize(size)
            if panel.isVisible { panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: top - panel.frame.height)) }
        }
        let wasOnScreen = panel.isVisible && isShowing
        isShowing = true
        ContinoidWindows.cancelFade(panel)
        if wasOnScreen {
            panel.alphaValue = 1
        } else {
            if !panel.isVisible { position(panel) }
            let reduce = environment.reduceMotion()
            panel.alphaValue = reduce ? 1 : 0
            panel.orderFrontRegardless()
            if !reduce { ContinoidWindows.fadeIn(panel) }
        }
        scheduleClose(after: seconds)
    }

    /// The code was copied (from the card, the banner, the panel or automatically): the card says so
    /// and goes. Another code's copy leaves it alone.
    func markCopied(_ reference: String) {
        guard isShowing, content.card?.id == reference else { return }
        content.copied = true
        scheduleClose(after: environment.copiedLinger)
    }

    /// Close button, Esc, or the end of the time.
    func dismiss() {
        hide(animated: true)
    }

    /// A higher-priority card (the call card) appeared, changed size or went away: keep the top-right
    /// corner and move below it when they share the same side of the screen.
    func relayout() {
        guard let panel, panel.isVisible else { return }
        position(panel)
    }

    /// The locked, sleeping or switched-out screen: gone at once, no fade.
    func screenWentAway() {
        hide(animated: false)
    }

    private func scheduleClose(after seconds: TimeInterval) {
        cancelClose?()
        cancelClose = environment.schedule(seconds) { [weak self] in self?.dismiss() }
    }

    /// Always ends with the window ordered out and the code gone from the card.
    private func hide(animated: Bool) {
        cancelClose?()
        cancelClose = nil
        isShowing = false
        guard let panel else {
            empty()
            return
        }
        if animated, panel.isVisible, !environment.reduceMotion() {
            ContinoidWindows.fadeOut(panel)
        } else {
            ContinoidWindows.orderOut(panel)
            empty()
        }
        // A fade that never ended: ordered out and emptied by hand.
        cancelCleanup?()
        cancelCleanup = environment.schedule(environment.cleanupDelay) { [weak self] in
            guard let self, !self.isShowing else { return }
            if let panel = self.panel, panel.isVisible { ContinoidWindows.orderOut(panel) }
            self.empty()
        }
    }

    private func empty() {
        content.card = nil
        content.copied = false
        content.replaces = nil
    }

    private func makeRootView(version: Int) -> BrandRoot<CodeFloatView> {
        BrandRoot(reduceMotion: environment.reduceMotion()) {
            CodeFloatView(
                content: content,
                version: version,
                copy: { [weak self] in
                    guard let self, let id = self.content.card?.id else { return }
                    self.onCopy(id)
                },
                close: { [weak self] in self?.dismiss() }
            )
        }
    }

    private func makePanel() -> CodeFloatPanel {
        let host = NSHostingView(rootView: makeRootView(version: renderVersion))
        let initialSize = NSSize(width: codeFloatWidth, height: max(124, host.fittingSize.height))
        let panel = CodeFloatPanel(contentRect: NSRect(origin: .zero, size: initialSize),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = host
        panel.identifier = codeFloatWindowIdentifier
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // A click on Copy must not make the card the key window: the person pastes into the app they
        // were in, and that app keeps the keyboard.
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = codeFloatWindowLevel
        panel.collectionBehavior = callOverlayCollectionBehavior
        // The card fades itself (ContinoidWindows); AppKit's own ordering animation could leave it drawn.
        panel.animationBehavior = .none
        // Out of screenshots, recordings and screen sharing: the card shows a one-time code.
        panel.sharingType = .none
        panel.onCancel = { [weak self] in self?.dismiss() }
        panel.setContentSize(initialSize)
        self.panel = panel
        return panel
    }

    private func position(_ window: NSWindow) {
        guard let visible = environment.screenVisibleFrame() else { return }
        let frame = window.frame
        let right = visible.maxX - frame.width - 16
        var top = visible.maxY - 16
        if let other = avoid(), other.minX < right + frame.width, other.maxX > right {
            top = min(top, other.minY - 10)
        }
        window.setFrameOrigin(NSPoint(x: right, y: max(visible.minY, top - frame.height)))
    }

    /// Lock, display sleep, system sleep and a switched-out user session: the card goes with them.
    private func observeSystemChanges() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, name)
        }
        observe(distributed, Notification.Name("com.apple.screenIsLocked"))
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenWentAway() }
        }
        observers.append((center, observer))
    }
}

// MARK: - View

/// The card: styled like a native macOS notification banner with Liquid Glass.
struct CodeFloatView: View {
    @ObservedObject var content: CodeFloatContent
    var version: Int = 0
    let copy: () -> Void
    let close: () -> Void
    @Environment(\.brand) private var c

    var body: some View {
        Group {
            if let card = content.card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        SourceAppIconView(
                            iconData: card.applicationIconData,
                            packageName: card.packageName,
                            applicationName: card.sources.first?.app ?? "",
                            isEmail: card.sources.first?.channel == .email,
                            size: 34
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(String(format: L10n.text("codes.float.from", fallback: "Code from %@"), card.sender))
                                .font(BrandFont.body(13, .semibold))
                                .foregroundStyle(c.on)
                                .lineLimit(1)
                            // The phone and how old the code is ("now", "40 s ago"), refreshed every 5 s.
                            TimelineView(.periodic(from: .now, by: 5)) { context in
                                Text("\(card.deviceName) \u{00B7} \(codeRelativeTime(card.postedAt, now: context.date))")
                                    .font(BrandFont.body(11.5))
                                    .foregroundStyle(c.on2)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        Button(action: close) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(c.on2)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(c.s3))
                                .overlay(Circle().strokeBorder(c.olv, lineWidth: 1))
                                .contentShape(Circle())
                        }
                        .buttonStyle(MacActionStyle(radius: 100))
                        .accessibilityLabel(L10n.text("codes.float.close", fallback: "Close"))
                    }
                    Text(card.code)
                        .font(.system(size: 30, weight: .semibold, design: .monospaced))
                        .tracking(2.5)
                        .foregroundStyle(c.on)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let replaces = content.replaces {
                        Text(replaces)
                            .font(BrandFont.body(11.5))
                            .foregroundStyle(c.on2)
                            .lineLimit(1)
                            .padding(.top, -4)
                    }
                    Button(action: copy) {
                        HStack(spacing: 6) {
                            Image(systemName: content.copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12, weight: .semibold))
                            Text(content.copied ? L10n.text("codes.float.copied", fallback: "Copied") : L10n.text("codes.copy", fallback: "Copy code"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle(kind: content.copied ? .good : .tonal, height: 34))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(width: codeFloatWidth, alignment: .leading)
                .background { MacFloatingGlassBackdrop(cornerRadius: 20) }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else {
                Color.clear.frame(width: codeFloatWidth, height: codeFloatSize.height)
            }
        }
    }
}
