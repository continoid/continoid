import AppKit
import SwiftUI

/// What the call card asks of the system. Tests replace each part to stall or finish animations,
/// lock the screen or keep a window on screen behind AppKit's back.
@MainActor
struct CallOverlayEnvironment {
    /// Fades `window` to `alpha`; `completion` runs when the fade ends, late, or never.
    var fade: @MainActor (_ window: NSWindow, _ alpha: CGFloat, _ duration: TimeInterval, _ completion: @escaping @Sendable () -> Void) -> Void
    /// The screen is locked or asleep: the card appears and goes without a fade.
    var screenUnavailable: @MainActor () -> Bool
    /// The window server still draws the window with this number, whatever AppKit believes.
    var windowServerShows: @MainActor (_ windowNumber: Int) -> Bool
    var fadeDuration: TimeInterval = 0.18
    /// When a fade has not finished by then, the card is ordered out (or shown) anyway.
    var transitionDeadline: TimeInterval = 0.6
    /// How often the card is checked while it is on screen or not yet confirmed gone.
    var watchdogInterval: TimeInterval = 2
    /// Where the card positions itself. Tests replace this with an off-screen rect.
    var screenVisibleFrame: @MainActor () -> NSRect? = { (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame }

    static var live: CallOverlayEnvironment {
        CallOverlayEnvironment(
            fade: { window, alpha, duration, completion in
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = duration
                    window.animator().alphaValue = alpha
                }, completionHandler: completion)
            },
            screenUnavailable: { ContinoidWindows.screenUnavailable() },
            windowServerShows: { ContinoidWindows.windowServerShows($0) }
        )
    }
}

/// The call on the card. It stays set while the card fades out, so the card never shows empty.
@MainActor
final class CallCardContent: ObservableObject {
    @Published var call: RemoteCallStatus?
    @Published var showsPhoneScreen = false
    @Published var controlStatus: String?
    @Published var canDeclineWithSms = false
    @Published var showingCustomSms = false
    @Published var customSmsText = ""
}

let callOverlayWindowIdentifier = NSUserInterfaceItemIdentifier("com.continoid.app.call-card")

/// The floating call card. Hiding always ends with the window ordered out: a fade that is
/// interrupted, finishes late or never finishes (a locked or sleeping screen) is cut short by a
/// deadline, and a watchdog orders out a card that is on screen without a call. A card the window
/// server keeps drawing after it was ordered out is closed and replaced by a new window.
@MainActor
final class CallOverlayWindowController {
    var onHide: () -> Void = {}
    var onAction: (RemoteCallAction) -> Void = { _ in }
    var onDeclineSms: (String) -> Void = { _ in }
    var onPhoneScreen: (String) -> Void = { _ in }
    /// The card repaired itself (reason, the call it last showed): for the calls log.
    var onRepair: (String, RemoteCallStatus?) -> Void = { _, _ in }

    let content = CallCardContent()
    private let environment: CallOverlayEnvironment
    private(set) var panel: NSPanel?
    /// A call should be on screen.
    private(set) var isShowing = false
    /// Bumped by every show and hide: a fade that finishes after the next one started does nothing.
    private var transition = 0
    private var transitionInFlight = false
    private var deadline: DispatchWorkItem?
    private var watchdog: Timer?
    private var lastCall: RemoteCallStatus?
    /// Checks in a row that found the hidden card gone; the watchdog stops after a few.
    private var cleanChecks = 0
    /// The window server still drew the hidden card at the last check.
    private var ghostSeen = false
    private nonisolated(unsafe) var observers: [(NotificationCenter, NSObjectProtocol)] = []

    deinit {
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
    }
    private var renderVersion = 0

    init(environment: CallOverlayEnvironment? = nil) {
        self.environment = environment ?? .live
        observeSystemChanges()
    }

    /// Shows `call`, or updates the card already on screen. Placed once when it appears; updates
    /// while it is on screen never move it. A show during a fade-out cancels the fade.
    func show(_ call: RemoteCallStatus, showsPhoneScreen: Bool = false, canDeclineWithSms: Bool = false) {
        if !isShowing || lastCall?.notificationID != call.notificationID || lastCall?.deviceID != call.deviceID {
            content.controlStatus = nil
            content.showingCustomSms = false
            content.customSmsText = ""
        }
        content.call = call
        content.canDeclineWithSms = canDeclineWithSms && call.type == "incoming"
        // The call card keeps to call controls; Show Phone Screen lives in the panel's menu.
        content.showsPhoneScreen = false
        lastCall = call
        let panel = self.panel ?? makePanel()
        fitAndReposition(panel, keepTopEdge: panel.isVisible)
        let wasOnScreen = panel.isVisible && isShowing
        isShowing = true
        ghostSeen = false
        cleanChecks = 0
        if wasOnScreen && !transitionInFlight {
            panel.alphaValue = 1
            return
        }
        transition += 1
        let current = transition
        if !panel.isVisible { position(panel) }
        if environment.screenUnavailable() {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            finishTransition(current)
        } else {
            if !panel.isVisible { panel.alphaValue = 0 }
            panel.orderFrontRegardless()
            beginTransition(current, panel: panel, alpha: 1)
        }
        startWatchdog()
    }

    func showControlStatus(_ status: String?, notificationID: String, deviceID: String) {
        guard isShowing, lastCall?.notificationID == notificationID, lastCall?.deviceID == deviceID,
              content.controlStatus != status, let panel else { return }
        content.controlStatus = status
        fitAndReposition(panel, keepTopEdge: true)
    }

    /// Hides the card. It always ends ordered out, emptied and transparent.
    func hide() {
        isShowing = false
        cleanChecks = 0
        transition += 1
        let current = transition
        guard let panel, panel.isVisible, !environment.screenUnavailable() else {
            finishTransition(current)
            startWatchdog()
            return
        }
        beginTransition(current, panel: panel, alpha: 0)
        startWatchdog()
    }

    /// The watchdog's check, also run when the screen wakes, unlocks or changes.
    func verify() {
        guard !transitionInFlight else { return }
        guard let panel else {
            stopWatchdog()
            return
        }
        if isShowing {
            guard content.call != nil else {
                // Never a card without a call on it.
                repair("empty_card")
                isShowing = false
                orderOut(panel)
                return
            }
            if panel.alphaValue < 1 { panel.alphaValue = 1 }
            if !panel.isVisible { panel.orderFrontRegardless() }
            return
        }
        if panel.isVisible {
            repair("visible_without_call")
            orderOut(panel)
            return
        }
        if environment.windowServerShows(panel.windowNumber) {
            if ghostSeen {
                // Ordered out twice and still drawn: this window goes for good.
                repair("window_replaced")
                retire(panel)
            } else {
                repair("window_server_ghost")
                ghostSeen = true
                orderOut(panel)
            }
            return
        }
        ghostSeen = false
        cleanChecks += 1
        if cleanChecks >= 3 { stopWatchdog() }
    }

    private func beginTransition(_ current: Int, panel: NSPanel, alpha: CGFloat) {
        transitionInFlight = true
        deadline?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.finishTransition(current) }
        }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + environment.transitionDeadline, execute: work)
        environment.fade(panel, alpha, environment.fadeDuration) { [weak self] in
            MainActor.assumeIsolated { self?.finishTransition(current) }
        }
    }

    /// Where every show and hide lands, from the fade, the deadline, or at once.
    private func finishTransition(_ current: Int) {
        guard current == transition else { return }
        deadline?.cancel()
        deadline = nil
        transitionInFlight = false
        guard let panel else { return }
        if isShowing {
            panel.alphaValue = 1
        } else {
            orderOut(panel)
        }
    }

    private func orderOut(_ panel: NSPanel) {
        // Transparent first: a window the window server keeps after this shows nothing.
        panel.alphaValue = 0
        panel.orderOut(nil)
        content.call = nil
    }

    /// Closes a window that would not leave the screen; the next call gets a new one.
    private func retire(_ panel: NSPanel) {
        orderOut(panel)
        panel.close()
        self.panel = nil
        ghostSeen = false
        stopWatchdog()
    }

    private func repair(_ reason: String) {
        onRepair(reason, lastCall)
    }

    private func startWatchdog() {
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: environment.watchdogInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.verify() }
        }
        timer.tolerance = environment.watchdogInterval / 4
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func stopWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
    }

    /// A woken, unlocked or rearranged screen is where a card can be left behind: check at once.
    private func observeSystemChanges() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.activeSpaceDidChangeNotification,
        ] {
            observe(workspace, name)
        }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked"))
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel != nil else { return }
                self.cleanChecks = 0
                self.verify()
                self.startWatchdog()
            }
        }
        observers.append((center, observer))
    }

    private func makeRootView(version: Int) -> CallOverlayView {
        CallOverlayView(
            content: content,
            version: version,
            hide: { [weak self] in self?.onHide() },
            perform: { [weak self] in self?.onAction($0) },
            declineWithSms: { [weak self] message in self?.onDeclineSms(message) },
            showPhoneScreen: { [weak self] in self?.onPhoneScreen($0) }
        )
    }

    private func makePanel() -> NSPanel {
        renderVersion &+= 1
        let panel = NSPanel(contentViewController: NSHostingController(rootView: makeRootView(version: renderVersion)))
        panel.identifier = callOverlayWindowIdentifier
        panel.styleMask = [.nonactivatingPanel, .fullSizeContentView]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = callOverlayWindowLevel
        // On every Space and over full-screen apps; stationary so Mission Control does not hide it.
        panel.collectionBehavior = callOverlayCollectionBehavior
        // The card fades itself (see show and hide); AppKit's own ordering animation could leave
        // the window on screen when it never finished (a call ending on a locked Mac).
        panel.animationBehavior = .none
        let view = panel.contentViewController?.view
        view?.layoutSubtreeIfNeeded()
        let fitting = (panel.contentViewController as? NSHostingController<CallOverlayView>)?
            .sizeThatFits(in: NSSize(width: 372, height: 600)) ?? view?.fittingSize ?? NSSize(width: 372, height: 118)
        panel.setContentSize(NSSize(width: 372, height: max(96, fitting.height)))
        self.panel = panel
        return panel
    }

    private func fitAndReposition(_ panel: NSPanel, keepTopEdge: Bool) {
        renderVersion &+= 1
        (panel.contentViewController as? NSHostingController<CallOverlayView>)?.rootView = makeRootView(version: renderVersion)
        guard let view = panel.contentViewController?.view else { return }
        view.layoutSubtreeIfNeeded()
        let fitting = (panel.contentViewController as? NSHostingController<CallOverlayView>)?
            .sizeThatFits(in: NSSize(width: 372, height: 600)) ?? view.fittingSize
        let targetSize = NSSize(width: 372, height: max(96, fitting.height))
        if panel.frame.size != targetSize {
            let top = panel.frame.maxY
            panel.setContentSize(targetSize)
            if keepTopEdge {
                panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: top - panel.frame.height))
            }
        }
    }

    private func position(_ window: NSWindow) {
        guard let visible = environment.screenVisibleFrame() else { return }
        let frame = window.frame
        window.setFrameOrigin(NSPoint(
            x: visible.maxX - frame.width - 16,
            y: visible.maxY - frame.height - 16
        ))
    }
}

let callOverlayWindowLevel = NSWindow.Level.statusBar
let callOverlayCollectionBehavior: NSWindow.CollectionBehavior = [
    .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
]

/// A soft ring repeated while a call rings on the phone, until it is answered, declined, hidden or
/// ends. Stops by itself after `maximumDuration`, as a phone stops ringing.
@MainActor
final class CallRinger {
    static let interval: TimeInterval = 3
    static let maximumDuration: TimeInterval = 120
    private let sound: NSSound?
    private var startedAt: Date?
    private var next: DispatchWorkItem?

    init(sound: NSSound? = NSSound(named: NSSound.Name("Glass"))) {
        self.sound = sound
        sound?.volume = 0.6
    }

    var isRinging: Bool { next != nil }

    func update(ringing: Bool) {
        if ringing {
            guard startedAt == nil else { return }
            startedAt = Date()
            ring()
        } else {
            next?.cancel()
            next = nil
            startedAt = nil
            sound?.stop()
        }
    }

    private func ring() {
        guard let startedAt, Date().timeIntervalSince(startedAt) < Self.maximumDuration else {
            next = nil
            self.startedAt = nil
            return
        }
        sound?.stop()
        sound?.play()
        let work = DispatchWorkItem { [weak self] in self?.ring() }
        next = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.interval, execute: work)
    }
}

struct CallOverlayView: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ObservedObject var content: CallCardContent
    var version: Int = 0
    let hide: () -> Void
    let perform: (RemoteCallAction) -> Void
    var declineWithSms: (String) -> Void = { _ in }
    var showPhoneScreen: (String) -> Void = { _ in }

    var body: some View {
        // The glass is part of the card: with no call there is nothing to draw, not an empty panel.
        if let call = content.call {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SourceAppIconView(
                        iconData: call.callerPhoto ?? call.applicationIconData,
                        packageName: call.packageName,
                        applicationName: call.applicationName,
                        isCall: true,
                        size: 38
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if call.callerPhoto != nil {
                            SourceAppIconView(
                                iconData: call.applicationIconData,
                                packageName: call.packageName,
                                applicationName: call.applicationName,
                                isCall: true,
                                size: 20
                            )
                            .offset(x: 3, y: 3)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(remoteCallStatusTitle(call.type))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(call.caller.isEmpty ? call.applicationName : call.caller)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        hide()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color(nsColor: opaque ? .controlBackgroundColor : .quaternaryLabelColor)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(MacActionStyle(radius: 100))
                    .help(L10n.text("callcard.hide.help", fallback: "Hide call controls; they remain available in Continoid"))
                    .accessibilityLabel(L10n.text("callcard.hide", fallback: "Hide call controls"))
                }

                let rows = splitCallActionRows(call.actions, limit: CallControlsLimits.visibleControls)
                if !rows.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 8) {
                                ForEach(row) { action in
                                    CallOverlayActionButton(action: action, perform: perform)
                                }
                            }
                        }
                    }
                } else {
                    Text(L10n.text("callcard.usePhone", fallback: "Use the device to control this call."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if content.canDeclineWithSms {
                    if content.showingCustomSms {
                        HStack(spacing: 6) {
                            TextField(
                                L10n.text("callcard.decline_sms.placeholder", fallback: "Write a reply…"),
                                text: $content.customSmsText
                            )
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { sendCustomSms() }
                            Button(L10n.text("callcard.decline_sms.send", fallback: "Send")) {
                                sendCustomSms()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(content.customSmsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    } else {
                        Menu {
                            ForEach(defaultDeclineSmsReplies(), id: \.self) { reply in
                                Button(reply) { declineWithSms(reply) }
                            }
                            Divider()
                            Button(L10n.text("callcard.decline_sms.custom", fallback: "Custom message…")) {
                                content.showingCustomSms = true
                            }
                        } label: {
                            Label(
                                L10n.text("callcard.decline_sms.button", fallback: "Decline with message"),
                                systemImage: "message.fill"
                            )
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                        }
                        .menuStyle(.borderlessButton)
                        .frame(maxWidth: .infinity)
                    }
                }

                if let status = content.controlStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(width: 372, alignment: .leading)
            .background { MacFloatingGlassBackdrop(cornerRadius: 20) }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            Color.clear.frame(width: 372, height: 118)
        }
    }
    private func sendCustomSms() {
        let trimmed = content.customSmsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        content.showingCustomSms = false
        content.customSmsText = ""
        declineWithSms(String(trimmed.prefix(CallDeclineSmsLimits.messageMaxChars)))
    }
}

private struct CallOverlayActionButton: View {
    let action: RemoteCallAction
    let perform: (RemoteCallAction) -> Void

    var body: some View {
        let button = Button {
            perform(action)
        } label: {
            Label {
                Text(action.displayTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            } icon: {
                Image(systemName: callActionSymbol(for: action))
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CallActionButtonStyle(action: action))
        .disabled(!action.isEnabled)
        .frame(maxWidth: .infinity)

        if let active = action.isActive {
            button.accessibilityValue(active ? L10n.text("action.on", fallback: "On") : L10n.text("action.off", fallback: "Off"))
        } else {
            button
        }
    }
}

/// Shared by the incoming call panel and the menu-bar controls.
struct CallActionButtonStyle: PrimitiveButtonStyle {
    let action: RemoteCallAction
    var height: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: action.role.isTerminal ? .destructive : nil, action: configuration.trigger) {
            configuration.label
        }
        .controlSize(height > 30 ? .large : .regular)
        .macClickPointer()
        switch action.role {
        case .answer:
            button.buttonStyle(.borderedProminent).tint(.green)
        case .decline, .hangUp:
            button.buttonStyle(.borderedProminent).tint(.red)
        default:
            if action.isActive == true {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
    }
}
