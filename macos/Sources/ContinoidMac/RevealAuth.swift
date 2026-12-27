import AppKit
import Foundation
import LocalAuthentication
import SwiftUI

/*
 * Unlock to reveal (Nearside's "Touch ID, Windows Hello or your password before phone apps, texts,
 * calls, photos and files are shown").
 *
 * Continoid shows a phone's messages, calls, files and screen on a Mac that may be locked, asleep or
 * in someone else's hands, so a Mac can be told to ask for Touch ID or the account password first.
 * The policy is this Mac's own and is never synced: a Mac without a password or Touch ID would
 * silently lose the protection if another device turned it on.
 *
 * - Never (default): windows open as before.
 * - After the Mac wakes or is unlocked: one authentication after a wake, a screen wake or the lock
 *   screen; windows opened while the Mac stayed logged in and awake do not ask again.
 * - Every time: each reveal asks, with a short grace so one action that opens two windows (a
 *   notification that opens Messages on a conversation) asks once.
 *
 * When LocalAuthentication says the Mac has no password and no biometrics, the gate opens the
 * window and logs why: a policy nobody can satisfy must not make the app look broken. Failures and
 * cancellations keep the window closed.
 */

enum RevealAuthPolicy: String, CaseIterable, Identifiable {
    case never
    case afterWake
    case always

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: L10n.text("revealAuth.never", fallback: "Never")
        case .afterWake: L10n.text("revealAuth.afterWake", fallback: "After the Mac wakes")
        case .always: L10n.text("revealAuth.always", fallback: "Every time")
        }
    }

    /// The stored value: an unknown or missing string is Never, the default.
    static func stored(_ raw: String?) -> RevealAuthPolicy {
        raw.flatMap(RevealAuthPolicy.init(rawValue:)) ?? .never
    }
}

/// How long a successful authentication covers a second window opened by the same action.
let revealAuthGrace: TimeInterval = 8

/// Whether a reveal needs authentication now. Pure, so the rules are tested without a prompt.
func revealAuthRequired(_ policy: RevealAuthPolicy, needsAuth: Bool, lastSuccess: Date?, now: Date,
                        grace: TimeInterval = revealAuthGrace) -> Bool {
    switch policy {
    case .never:
        return false
    case .afterWake:
        guard needsAuth else { return false }
    case .always:
        break
    }
    guard let lastSuccess else { return true }
    return now.timeIntervalSince(lastSuccess) >= grace
}

/// The row's own title, which the search registry finds it by.
enum RevealAuthText {
    static var row: String { L10n.text("revealAuth.ask", fallback: "Ask before showing device content") }
    static var title: String { L10n.text("revealAuth.title", fallback: "Unlock to reveal") }
}

/// Settings > Privacy > Unlock to reveal.
struct RevealAuthCard: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        FeatureCard(card: .revealAuth, info: L10n.text("revealAuth.note",
            fallback: "Continoid asks macOS for Touch ID, Apple Watch or your Mac password. This Mac keeps the choice; other Macs are not changed. A Mac without a password or Touch ID opens without asking.")) {
            SettingsRow(title: RevealAuthText.row, info: L10n.text("revealAuth.detail",
                fallback: "Texts, calls, photos, files and device screens, which keep working while the device is locked.")) {
                Picker("", selection: Binding(get: { model.revealAuth }, set: actions.setRevealAuth)) {
                    ForEach(RevealAuthPolicy.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .macClickPointer()
                .accessibilityLabel(RevealAuthText.row)
                .frame(maxWidth: 270)
            }
        }
    }
}

@MainActor
final class RevealAuth {
    static let grace = revealAuthGrace
    static let defaultsKey = "settings.revealAuth"
    private static let maxPending = 64

    static let shared = RevealAuth()

    private let defaults: UserDefaults
    private let workspace: NSWorkspace
    private let distributed: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var started = false

    /// The Mac was locked or woke: the next reveal asks (with the afterWake policy).
    private(set) var needsAuth = false
    private var lastSuccess: Date?
    /// One prompt at a time; every window that asked runs when it succeeds (or its `deny` callback runs when declined/cancelled).
    private var pending: [(allow: () -> Void, deny: (() -> Void)?)] = []
    private var prompting = false
    private var promptGeneration: UInt64 = 0
    /// The prompt in flight, invalidated as soon as it answers.
    private var activeContext: LAContext?
    /// Set when the Mac has neither a password nor biometrics: log once per launch.
    private var reportedUnavailable = false

    init(defaults: UserDefaults = .standard, workspace: NSWorkspace = .shared,
         distributed: NotificationCenter = DistributedNotificationCenter.default()) {
        self.defaults = defaults
        self.workspace = workspace
        self.distributed = distributed
    }

    /// The current choice, read at call time so a Settings change applies to the next window.
    var policy: RevealAuthPolicy {
        get { RevealAuthPolicy.stored(defaults.string(forKey: Self.defaultsKey)) }
        set { defaults.set(newValue.rawValue, forKey: Self.defaultsKey) }
    }

    /// Watches wake and lock. Called once, at launch; harmless to call again.
    func start() {
        guard !started else { return }
        started = true
        let centre = workspace.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.noteUnattended("wake") }
            })
        }
        // The lock screen is a distributed notification; the workspace has no equivalent for it.
        observers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"),
                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteUnattended("lock") }
        })
    }

    /// The Mac locked or woke: the next reveal asks again.
    private func noteUnattended(_ reason: String) {
        needsAuth = true
        lastSuccess = nil
        promptGeneration &+= 1
        prompting = false
        let waiting = pending
        pending = []
        activeContext?.invalidate()
        activeContext = nil
        ContinoidLog.windows.notice("reveal auth: the Mac was unattended reason=\(reason, privacy: .public)")
        for item in waiting { item.deny?() }
    }

    /// Runs `then` now, after a successful authentication, or calls `onDeny` if the person declines or the prompt is cancelled.
    func require(_ reason: String, then: @escaping () -> Void, onDeny: (() -> Void)? = nil) {
        let current = policy
        guard revealAuthRequired(current, needsAuth: needsAuth, lastSuccess: lastSuccess, now: Date()) else {
            then()
            return
        }
        guard pending.count < Self.maxPending else {
            ContinoidLog.windows.notice("reveal auth: too many pending requests; declining")
            onDeny?()
            return
        }
        pending.append((allow: then, deny: onDeny))
        prompt(reason: reason)
    }

    /// For tests and Settings: forget the grace and the unattended mark.
    func reset() {
        needsAuth = false
        lastSuccess = nil
    }

    private func prompt(reason: String) {
        guard !prompting else { return }
        prompting = true
        promptGeneration &+= 1
        let generation = promptGeneration
        let context = LAContext()
        context.localizedReason = reason
        activeContext = context
        var error: NSError?
        // deviceOwnerAuthentication is Touch ID, then Apple Watch, then the account password.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if !reportedUnavailable {
                reportedUnavailable = true
                ContinoidLog.windows.notice("reveal auth: no password or biometrics on this Mac; opening without asking")
            }
            finish(allowed: true, generation: generation)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] allowed, _ in
            Task { @MainActor [weak self] in self?.finish(allowed: allowed, generation: generation) }
        }
    }

    private func finish(allowed: Bool, generation: UInt64) {
        guard generation == promptGeneration else { return }
        prompting = false
        let waiting = pending
        pending = []
        activeContext?.invalidate()
        activeContext = nil
        if allowed {
            needsAuth = false
            lastSuccess = Date()
        }
        guard allowed else {
            ContinoidLog.windows.notice("reveal auth: declined; nothing opened")
            for item in waiting { item.deny?() }
            return
        }
        for item in waiting { item.allow() }
    }
}
