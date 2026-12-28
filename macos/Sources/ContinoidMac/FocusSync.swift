import AppIntents
import Foundation
import SwiftUI

/*
 * Focus and Do Not Disturb sync, draft `focus_sync_draft1` (docs/protocol.md; what macOS allows
 * is in docs/automation.md). Both directions are off by default.
 * - Mac to phone ("Share Focus with phones"): macOS has no public way to read the Focus without
 *   the Communication Notifications entitlement, which needs a paid developer account. Continoid
 *   learns it from its Focus filter (added to a Focus in System Settings > Focus) or from the
 *   "Share Focus with Phones" Shortcuts action, for example in a Focus automation.
 * - Phone to Mac ("Follow the phone's Do Not Disturb"): macOS has no public way to set a Focus
 *   either, so Continoid runs a Shortcut the person chose for on and one for off (the Shortcuts app's
 *   own "Set Focus" action does the work).
 */

let focusSyncFeatureKey = "focus_sync_draft1"

/// A focus.state plaintext: at most 256 bytes of strict JSON, `version` 1 and a boolean `active`; nil otherwise.
func decodeFocusState(_ data: Data) -> Bool? {
    guard data.count <= 256, isStrictJSONObject(data),
          let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          jsonInteger(payload["version"]) == 1 else { return nil }
    return jsonBool(payload["active"])
}

func focusStatePayload(_ active: Bool) -> [String: Any] { ["version": 1, "active": active] }

struct FocusSyncSettings: Codable, Equatable {
    var share = false
    var follow = false
    var onShortcut: String?
    var offShortcut: String?
}

@MainActor
final class FocusSync: ObservableObject {
    static let echoWindow: TimeInterval = 10
    /// At most one Shortcut run this often, and one at a time; the latest state wins.
    static let minimumRunInterval: TimeInterval = 2

    @Published private(set) var settings: FocusSyncSettings
    /// The Mac's Focus as last reported by the filter or the Shortcuts action; nil until then.
    @Published private(set) var localActive: Bool?
    /// What Continoid last asked the Mac's Focus to be, following the phones.
    @Published private(set) var applied: Bool?

    /// Sends `focus.state` to every phone that understands it.
    var broadcast: (Bool) -> Void = { _ in }
    /// Runs a Shortcut by name and calls back on the main queue when it has finished; tests replace it.
    var runShortcut: (String, @escaping () -> Void) -> Void = { name, done in
        DispatchQueue.global(qos: .userInitiated).async {
            _ = ShortcutsCLI.run(name, timeout: 60)
            DispatchQueue.main.async(execute: done)
        }
    }
    /// Runs work on the main queue after a delay; tests replace it.
    var schedule: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { work() }
    }
    var onSettingsChange: () -> Void = {}

    private let defaults: UserDefaults?
    private let clock: () -> Date
    private var phoneStates: [String: Bool] = [:]
    private var suppressUntil = Date.distantPast
    private var running = false
    private var waiting = false
    private var lastRunAt = Date.distantPast

    init(defaults: UserDefaults? = .standard, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.clock = clock
        settings = defaults?.data(forKey: "settings.focusSync").flatMap { try? JSONDecoder().decode(FocusSyncSettings.self, from: $0) } ?? FocusSyncSettings()
    }

    /// This Mac advertises `focus_sync_draft1` while either direction is on.
    var advertised: Bool { settings.share || settings.follow }

    func update(_ change: (inout FocusSyncSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        let previous = settings
        settings = next
        if let data = try? JSONEncoder().encode(next) { defaults?.set(data, forKey: "settings.focusSync") }
        if previous.follow && !next.follow {
            // Hand the Focus back: undo what Continoid turned on.
            if applied == true, let off = next.offShortcut { runShortcut(off) {} }
            applied = nil
            phoneStates.removeAll()
        }
        onSettingsChange()
        if next.share, let localActive { broadcast(localActive) }
        // A phone can already be in DND when the user finishes choosing a Shortcut.
        if next.follow, next.onShortcut != nil, next.onShortcut != previous.onShortcut,
           phoneStates.values.contains(true) {
            applyLatest()
        }
    }

    /// The Focus filter or the Shortcuts action reported the Mac's Focus.
    func localFocusChanged(_ active: Bool) {
        let changed = localActive != active
        localActive = active
        guard settings.share, changed, clock() >= suppressUntil else { return }
        broadcast(active)
    }

    /// What to send a phone right after its features.update: the current state, if sharing and known.
    var stateForNewPhone: Bool? { settings.share ? localActive : nil }

    /// `focus.state` from a phone.
    func received(active: Bool, from deviceID: String) {
        guard settings.follow else { return }
        phoneStates[deviceID] = active
        applyLatest()
    }

    /// Runs the Shortcut for what the phones want now, unless one is running or ran under
    /// `minimumRunInterval` ago; then the latest state is applied once that allows.
    private func applyLatest() {
        guard settings.follow, !running, !waiting else { return }
        let want = phoneStates.values.contains(true)
        guard want != applied else { return }
        guard let name = want ? settings.onShortcut : settings.offShortcut else { return }
        let wait = lastRunAt.addingTimeInterval(Self.minimumRunInterval).timeIntervalSince(clock())
        if wait > 0 {
            waiting = true
            schedule(wait) { [weak self] in
                self?.waiting = false
                self?.applyLatest()
            }
            return
        }
        applied = want
        // The Focus filter will fire for our own change: do not send it back to the phones.
        suppressUntil = clock().addingTimeInterval(Self.echoWindow)
        localActive = want
        running = true
        lastRunAt = clock()
        runShortcut(name) { [weak self] in
            self?.running = false
            self?.applyLatest()
        }
    }

    func forget(_ deviceID: String) {
        phoneStates.removeValue(forKey: deviceID)
        applyLatest()
    }
}

// MARK: - Focus filter and Shortcuts action

/// System Settings > Focus > [a Focus] > Focus filters > Continoid. macOS runs it when that Focus
/// turns on (with the person's choice) and off (with the default, false).
struct ContinoidFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("focus.filter.title", defaultValue: "Continoid")
    static var description = IntentDescription(LocalizedStringResource("focus.filter.description", defaultValue: "Tell your devices when this Focus is on, if Share Focus with devices is on in Continoid."))

    @Parameter(title: LocalizedStringResource("focus.filter.quiet", defaultValue: "Share this Focus with my devices"), default: false)
    var shareWithPhones: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: shareWithPhones
            ? LocalizedStringResource("focus.filter.on", defaultValue: "Devices go quiet")
            : LocalizedStringResource("focus.filter.off", defaultValue: "Devices stay as they are"))
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHost.pairing?.focusSync.localFocusChanged(shareWithPhones)
        return .result()
    }
}

/// For a Shortcuts automation ("When Focus turns on/off"): tells the phones the Mac's Focus state.
struct ShareFocusIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("focus.intent.title", defaultValue: "Share Focus with Devices")
    static var description = IntentDescription(LocalizedStringResource("focus.intent.description", defaultValue: "Tells devices that follow this Mac\u{2019}s Focus whether it is on."))

    @Parameter(title: LocalizedStringResource("focus.intent.on", defaultValue: "Focus is on"), default: true)
    var on: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let pairing = IntentHost.pairing else { throw IntentFailure.failed }
        guard pairing.focusSync.settings.share else { throw IntentFailure.featureOff(L10n.text("focus.share", fallback: "Share Focus with devices")) }
        pairing.focusSync.localFocusChanged(on)
        return .result()
    }
}

// MARK: - Settings

struct FocusSyncCard: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        let focus = model.focusSync
        FeatureCard(card: .focus,
                    detail: L10n.text("focus.detail", fallback: "Link this Mac’s Focus with Do Not Disturb on your phone. You can set up either direction.")) {
            SettingsToggle(title: L10n.text("focus.share", fallback: "Phone follows Mac Focus"),
                           subtitle: L10n.text("focus.share.detail", fallback: "When a Focus you share starts, your phone turns on Do Not Disturb."),
                           isOn: focus.share, set: { value in actions.setFocusSync { $0.share = value } })
            SyncStatusLine(key: .focusShare, model: model, actions: actions)
            if focus.share {
                SettingsRow(title: L10n.text("focus.share.setup", fallback: "Choose which Mac Focus modes to share"),
                            subtitle: L10n.text("focus.share.filters", fallback: "In System Settings → Focus, pick a mode such as Do Not Disturb. Under Focus Filters, add Continoid and switch on sharing. Repeat for each mode you want to share."),
                            stackWhenNarrow: true) {
                    Button(L10n.text("focus.share.openSettings", fallback: "Open Focus Settings")) {
                        actions.openURL(URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension")!)
                    }
                }
                RowText(title: L10n.text("focus.phone.setup", fallback: "On your phone"),
                        subtitle: L10n.text("focus.share.phone.detail", fallback: "In Continoid → Settings → Device → Do Not Disturb Sync, turn on Phone follows Mac Focus and allow Do Not Disturb access."))
                    .padding(.vertical, 8)
            }
            SettingsToggle(title: L10n.text("focus.follow", fallback: "Mac follows phone Do Not Disturb"),
                           subtitle: L10n.text("focus.follow.detail", fallback: "When your phone’s Do Not Disturb changes, this Mac can turn a Focus such as Do Not Disturb or Work on or off."),
                           isOn: focus.follow, set: { value in actions.setFocusSync { $0.follow = value } })
            SyncStatusLine(key: .focusFollow, model: model, actions: actions)
            if focus.follow {
                SettingsRow(title: L10n.text("focus.follow.setup", fallback: "Set up Apple Shortcuts"),
                            subtitle: L10n.text("focus.follow.setup.detail", fallback: "Continoid uses Shortcuts to change Focus. Create two shortcuts with the Set Focus action. Set one to turn your chosen Focus on until turned off, and the other to turn that same Focus off. Then select them below."),
                            stackWhenNarrow: true) {
                    Button(L10n.text("focus.follow.create", fallback: "New Shortcut")) {
                        actions.openURL(URL(string: "shortcuts://create-shortcut")!)
                    }
                }
                shortcutRow(L10n.text("focus.follow.on", fallback: "When phone Do Not Disturb turns on"), focus.onShortcut) { name in
                    actions.setFocusSync { $0.onShortcut = name }
                }
                shortcutRow(L10n.text("focus.follow.off", fallback: "When phone Do Not Disturb turns off"), focus.offShortcut) { name in
                    actions.setFocusSync { $0.offShortcut = name }
                }
                RowText(title: L10n.text("focus.phone.setup", fallback: "On your phone"),
                        subtitle: L10n.text("focus.follow.phone.detail", fallback: "In Continoid → Settings → Device → Do Not Disturb Sync, turn on Mac follows phone Do Not Disturb."))
                    .padding(.vertical, 8)
            }
        }
    }

    private func shortcutRow(_ title: String, _ value: String?, set: @escaping (String?) -> Void) -> some View {
        let missing = value.map { model.availableShortcuts?.contains($0) == false } ?? false
        let status = missing ? L10n.text("focus.follow.missing", fallback: "This shortcut could not be found. Choose another.") : nil
        return SettingsRow(title: title, subtitle: status, subtitleIsWarning: missing, stackWhenNarrow: true) {
            ChoiceButton(value: value ?? L10n.text("focus.follow.select", fallback: "Choose Shortcut")) {
                var items: [PopUpMenuItem] = []
                if let names = model.availableShortcuts {
                    items += names.prefix(200).map { name in PopUpMenuItem(title: name, checked: name == value) { set(name) } }
                } else {
                    items.append(PopUpMenuItem(title: L10n.text("actions.shortcuts.loading", fallback: "Loading Shortcuts\u{2026}"), enabled: false) {})
                }
                if !items.isEmpty { items.append(.separator) }
                items.append(PopUpMenuItem(title: L10n.text("focus.follow.noAction", fallback: "Run Nothing"), checked: value == nil) { set(nil) })
                return items
            }
            .accessibilityLabel(title)
            .accessibilityValue(value ?? L10n.text("focus.follow.noAction", fallback: "Run Nothing"))
        }
    }
}
