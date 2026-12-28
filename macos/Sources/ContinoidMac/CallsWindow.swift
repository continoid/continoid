import AppKit
import SwiftUI

/*
 * Calls window (draft dialer_draft1): a keypad, the phone's contacts and recent calls, and the SIM to
 * call from. Calls go through the phone, and WhatsApp calls through the phone's WhatsApp; call audio
 * stays on the phone or its earbuds, as the window says. Keyboard first: type digits or a name, the
 * arrows move through the list, Return calls, Option-Return is a WhatsApp call (Shift for video),
 * Command-1 and Command-2 pick the SIM, Escape clears and then closes. Direction B "Stream"
 * (BrandTheme). CallsView is pure (a model and actions), so the screenshots render it from sample state.
 */

// MARK: - Model

struct CallsPhoneItem: Identifiable, Equatable {
    let id: String
    let name: String
}

/// Why the window cannot call yet, or that it can.
enum CallsAvailability: Equatable {
    case ready
    /// The phone does not allow this Mac (or has the window off).
    case phoneOff(String)
    /// The phone runs a Continoid without protocol 2.
    case phoneTooOld(String)
    case noPhone
    case loading(String)
}

struct CallsModel {
    static let size = NSSize(width: 820, height: 580)
    static let minimumSize = NSSize(width: 700, height: 540)

    var phones: [CallsPhoneItem] = []
    var phoneID: String?
    var phoneName = ""
    var availability: CallsAvailability = .noPhone
    /// Basic calling can work before the phone shares its Calls window status.
    var historyAvailability: CallsAvailability = .noPhone
    var status: DialerPhoneStatus?
    var query = ""
    var rows: [CallsRow] = []
    var selection: String?
    var simPreference: CallsSimPreference = .ask
    /// The SIM picked in the window for the next call.
    var pickedSim: Int?
    /// Two SIMs and none picked: the window asks which one before calling.
    var askingSim: CallsTarget?
    var tab: CallsTab = .recent
    var whatsAppOnMac = false
    var calling: CallsTarget?
    var notice: (text: String, good: Bool, id: String)?
    var hasMoreContacts = false
    var directoryError = false
    var showingPhone: Bool { !hasQuery && tab == .phone }
    var searching = false
    var contactsError: String?
    /// Settings > Calls > Calls window > Include contacts from this Mac, and whether it is allowed.
    var macContactsOn = false
    var macContactsAccess: MacContactsAccess = .notDetermined
    var recentsLoading = false
    var recentsError: String?
    var now = Date()

    var sims: [SmsSim] { status?.sims ?? [] }
    var showsSims: Bool { sims.count >= 2 }
    var selectedRow: CallsRow? { rows.first { $0.id == selection } ?? rows.first }
    /// What Return calls: the selected row's number.
    var primaryNumber: String? { selectedRow?.number }
    var whatsAppAvailable: Bool { whatsAppOnMac && status?.whatsApp == true }
    var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var showingRecents: Bool { !hasQuery && tab == .recent }
}

struct CallsActions {
    var selectTab: (CallsTab) -> Void = { _ in }
    var setQuery: (String) -> Void = { _ in }
    var key: (String) -> Void = { _ in }
    var backspace: () -> Void = {}
    var select: (String) -> Void = { _ in }
    /// Call a number through the phone (the SIM is worked out from the pick and the setting).
    var callNumber: (String) -> Void = { _ in }
    var whatsApp: (_ dataID: Int, _ video: Bool) -> Void = { _, _ in }
    var openWhatsAppOnMac: (String) -> Void = { _ in }
    var copyNumber: (String) -> Void = { _ in }
    var pickSim: (Int?) -> Void = { _ in }
    /// The answer to "Call from which SIM?".
    var callWithSim: (Int) -> Void = { _ in }
    var cancelSim: () -> Void = {}
    var selectPhone: (String) -> Void = { _ in }
    var openDevices: () -> Void = {}
    var openContactsSettings: () -> Void = {}
    var enableMacContacts: () -> Void = {}
    var dismissNotice: () -> Void = {}
    var browsePhone: (_ more: Bool) -> Void = { _ in }
}

// MARK: - Window

@MainActor
final class CallsSelection: ObservableObject {
    @Published var phoneID: String?
    @Published var tab: CallsTab?
    @Published var query = ""
    @Published var selection: String?
    @Published var pickedSim: Int?
    @Published var askingSim: CallsTarget?
    /// Changes each time the window is shown: the field takes the keyboard.
    @Published var focusToken = 0

    func open(defaultTab: CallsTab) {
        if tab == nil { tab = defaultTab }
    }

    func close() {
        query = ""
        tab = nil
        selection = nil
        askingSim = nil
    }

    /// Selecting the active tab is also an explicit reload, even when the binding doesn't change.
    func selectTab(_ newTab: CallsTab, calls: PhoneCalls) {
        selection = nil
        tab = newTab
        guard let phoneID else { return }
        switch newTab {
        case .recent: calls.refreshRecents(phoneID)
        case .phone: calls.browseContacts(phoneID)
        case .contacts: break
        }
    }

    func selectPhone(_ id: String?) {
        guard phoneID != id else { return }
        phoneID = id
        query = ""
        selection = nil
        pickedSim = nil
        askingSim = nil
    }
}

@MainActor
enum CallsWindowController {
    private static var window: NSWindow?
    private static weak var client: PhoneCalls?
    private static let delegate = CallsWindowDelegate()
    static let selection = CallsSelection()

    /// Opens the window, on `phoneID` when given; it fades in and its content settles into place.
    static func show(pairing: PairingCoordinator, phoneID: String? = nil) {
        // Privacy > Unlock to reveal: calls and contacts are a phone-window reveal (RevealAuth.swift).
        RevealAuth.shared.require(L10n.text("revealAuth.reason.calls", fallback: "Show your device’s calls")) { [weak pairing] in
            guard let pairing else { return }
            present(pairing: pairing, phoneID: phoneID)
        }
    }

    private static func present(pairing: PairingCoordinator, phoneID: String? = nil) {
        client = pairing.phoneCalls
        if let old = selection.phoneID, let phoneID, old != phoneID { client?.clearContacts(old) }
        if let phoneID { selection.selectPhone(phoneID) }
        selection.open(defaultTab: pairing.observedSettings.callsDefaultTab)
        if window == nil {
            let root = CallsLiveView(pairing: pairing, calls: pairing.phoneCalls, settings: pairing.observedSettings, selection: selection)
            let hosting = NSHostingController(rootView: root)
            hosting.sizingOptions = []
            let created = ContinoidWindows.makeWindow(NSWindow.self,
                                                  content: hosting,
                                                  title: L10n.text("calls.window", fallback: "Calls"),
                                                  size: CallsModel.size,
                                                  styleMask: ContinoidWindows.splitWindowStyle)
            created.isReleasedWhenClosed = false
            created.contentMinSize = CallsModel.minimumSize
            if !created.setFrameUsingName("ContinoidCallsWindow") { created.center() }
            created.setFrameAutosaveName("ContinoidCallsWindow")
            created.delegate = delegate
            window = created
        }
        guard let window else { return }
        if !window.isVisible { window.alphaValue = 0 }
        ContinoidWindows.activateAndShow(window)
        ContinoidWindows.fadeIn(window, duration: 0.18)
        selection.focusToken += 1
    }

    /// Fades out, then orders out; the window is kept for the next show.
    static func close() {
        if let id = selection.phoneID { client?.clearContacts(id) }
        selection.close()
        ContinoidWindows.fadeOut(window, duration: 0.15)
    }

    static func owns(_ candidate: NSWindow?) -> Bool { candidate != nil && candidate === window }
}

private final class CallsWindowDelegate: NSObject, NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        MainActor.assumeIsolated { CallsWindowController.close() }
        return false
    }
}

// MARK: - Live

private struct CallsLiveView: View {
    @ObservedObject var pairing: PairingCoordinator
    @ObservedObject var calls: PhoneCalls
    @ObservedObject var settings: ContinoidSettings
    @ObservedObject var selection: CallsSelection
    @StateObject private var macContacts = MacContactsStore()
    @State private var whatsAppOnMac = false
    @AppStorage("settings.reduceMotion") private var reduceMotion = false
    @State private var keyMonitor: Any?

    var body: some View {
        BrandRoot(reduceMotion: reduceMotion) {
            CallsView(model: model, actions: actions, focusToken: selection.focusToken)
        }
        .onAppear {
            reconcile()
            installKeys()
            Task { await macContacts.prepare(enabled: settings.callsMacContacts) }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
        .onChange(of: pairing.callsPhones.map(\.id)) { _ in reconcile() }
        .onChange(of: phoneID.map(calls.data)?.status) { status in
            if status?.contacts == .on, status?.browseContacts == true, selection.tab == .phone,
               selection.query.isEmpty, let phoneID, calls.data(phoneID).directory.isEmpty {
                calls.browseContacts(phoneID)
            }
        }
        .onChange(of: settings.callsRecentCount) { _ in
            if let phoneID { calls.loadRecents(phoneID) }
        }
        .onChange(of: settings.callsMacContacts) { on in
            Task { await macContacts.prepare(enabled: on) }
        }
        .onChange(of: selection.focusToken) { _ in
            reconcile()
            Task { await macContacts.prepare(enabled: settings.callsMacContacts) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            whatsAppOnMac = WhatsAppOnMac.isInstalled
            Task { await macContacts.prepare(enabled: settings.callsMacContacts) }
        }
        .onChange(of: calls.notice) { notice in
            guard let notice, notice.kind != .sent else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if calls.notice?.id == notice.id { calls.dismissNotice() } }
        }
    }

    private var phoneID: String? { selection.phoneID }

    private func reconcile() {
        whatsAppOnMac = WhatsAppOnMac.isInstalled
        let phones = pairing.callsPhones
        if phones.first(where: { $0.id == selection.phoneID }) == nil { selection.selectPhone(phones.first?.id) }
        if let phoneID {
            calls.refreshRecents(phoneID)
            if selection.tab == .phone && selection.query.isEmpty { calls.browseContacts(phoneID) }
        }
    }

    private var model: CallsModel {
        var model = CallsModel()
        model.phones = pairing.callsPhones.map { CallsPhoneItem(id: $0.id, name: $0.name) }
        model.phoneID = phoneID
        model.phoneName = model.phones.first { $0.id == phoneID }?.name ?? ""
        model.availability = phoneID.map(pairing.callsWindowAvailability(for:)) ?? .noPhone
        model.historyAvailability = phoneID.map(pairing.callsAvailability(for:)) ?? .noPhone
        let data = phoneID.map(calls.data) ?? CallsPhoneData()
        model.status = data.status
        model.query = selection.query
        let matches = data.status?.contacts == .on && calls.contactsQuery == selection.query.trimmingCharacters(in: .whitespacesAndNewlines) ? calls.contacts : []
        let historyAllowed = data.status?.recents == .on
        let canBrowseContacts = settings.callsMacContacts && macContacts.access == .authorized
        model.tab = selection.tab ?? settings.callsDefaultTab
        let contacts = model.showingPhone ? data.directory : matches
        let localContacts = canBrowseContacts && (model.hasQuery || model.tab == .contacts) ? macContacts.matching(selection.query, limit: 200) : []
        model.rows = callsRows(query: selection.query, contacts: contacts, localContacts: localContacts,
                               recents: historyAllowed ? data.recents : [], limit: settings.callsRecentCount, tab: model.tab)
        model.macContactsOn = settings.callsMacContacts
        model.macContactsAccess = macContacts.access
        model.selection = selection.selection
        model.simPreference = settings.callsSim
        model.pickedSim = selection.pickedSim ?? callsInitialSim(preference: settings.callsSim, sims: model.sims)
        model.askingSim = selection.askingSim
        model.whatsAppOnMac = whatsAppOnMac
        if let calling = calls.calling {
            model.calling = calling
        } else if pairing.isCallRequestInFlight {
            model.calling = .number("", subId: nil)
        }
        if let notice = calls.notice, notice.phoneID == phoneID {
            model.notice = (callsNoticeText(notice, phone: model.phoneName), notice.good, notice.id)
        } else if let status = pairing.callStatus {
            let lowered = status.lowercased()
            let bad = lowered.contains("reject") || lowered.contains("not connected")
                || lowered.contains("not confirm") || lowered.contains("turned off")
                || lowered.contains("valid") || lowered.contains("first") || lowered.contains("time")
            model.notice = (StatusText.localized(status), !bad, "call-status-\(status)")
        }
        model.hasMoreContacts = data.nextOffset != nil
        model.directoryError = data.directoryError
        model.searching = model.showingPhone ? data.loadingContacts : model.hasQuery && calls.searching
        model.contactsError = calls.contactsError
        model.recentsLoading = data.loadingRecents || data.checkingStatus
        model.recentsError = data.recentsError
        model.now = Date()
        return model
    }

    private var actions: CallsActions {
        var actions = CallsActions()
        actions.setQuery = setQuery
        actions.selectTab = { selection.selectTab($0, calls: calls) }
        actions.browsePhone = { more in
            if let phoneID { calls.browseContacts(phoneID, more: more) }
        }
        actions.key = { setQuery(selection.query + $0) }
        actions.backspace = { if !selection.query.isEmpty { setQuery(String(selection.query.dropLast())) } }
        actions.select = { selection.selection = $0 }
        actions.callNumber = callNumber
        actions.whatsApp = { dataID, video in
            guard let phoneID else { return }
            calls.call(.whatsApp(dataID: dataID, video: video), phoneID: phoneID)
        }
        actions.openWhatsAppOnMac = { WhatsAppOnMac.open($0) }
        actions.copyNumber = { number in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(number, forType: .string)
        }
        actions.pickSim = { selection.pickedSim = $0 }
        actions.callWithSim = { subId in
            selection.pickedSim = subId
            guard case let .number(number, _)? = selection.askingSim else { return }
            selection.askingSim = nil
            send(number, subId: subId)
        }
        actions.cancelSim = { selection.askingSim = nil }
        actions.selectPhone = { id in
            if let phoneID, phoneID != id { calls.clearContacts(phoneID) }
            selection.selectPhone(id)
            reconcile()
        }
        actions.openDevices = { pairing.openSettingsPane?(.devices) }
        actions.openContactsSettings = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") {
                NSWorkspace.shared.open(url)
            }
        }
        actions.enableMacContacts = { settings.setCallsMacContacts(true) }
        actions.dismissNotice = {
            calls.dismissNotice()
            pairing.dismissCallStatus()
        }
        return actions
    }

    private func setQuery(_ query: String) {
        selection.query = query
        selection.selection = nil
        if let phoneID {
            calls.search(query, phoneID: phoneID)
            if query.isEmpty && selection.tab == .phone && calls.data(phoneID).directory.isEmpty {
                calls.browseContacts(phoneID)
            }
        }
    }

    private func callNumber(_ number: String) {
        let sims = phoneID.map(calls.data)?.status?.sims ?? []
        switch callsSimDecision(preference: settings.callsSim, sims: sims, picked: selection.pickedSim) {
        case .phoneDefault: send(number, subId: nil)
        case let .use(subId): send(number, subId: subId)
        case .ask: selection.askingSim = .number(number, subId: nil)
        }
    }

    private func send(_ number: String, subId: Int?) {
        guard let phoneID else { return }
        if calls.isAvailable(phoneID) {
            calls.call(.number(number, subId: subId), phoneID: phoneID)
        } else {
            _ = pairing.sendCallFromWindow(number, to: phoneID)
        }
    }

    // MARK: Keyboard

    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { handleKey(event) }
            return handled ? nil : event
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard CallsWindowController.owns(event.window),
              (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let current = model
        if event.keyCode == 53 {
            if selection.askingSim != nil { selection.askingSim = nil } else if !selection.query.isEmpty { setQuery("") } else { CallsWindowController.close() }
            return true
        }
        guard current.availability == .ready else { return false }
        if flags == .command, key == "f" { selection.focusToken += 1; return true }
        if selection.askingSim != nil, flags.isEmpty, let index = Int(key), (1...current.sims.count).contains(index) {
            actions.callWithSim(current.sims[index - 1].subId)
            return true
        }
        if flags == .command, let index = Int(key), (1...2).contains(index), current.sims.count >= index {
            selection.pickedSim = current.sims[index - 1].subId
            return true
        }
        let rows = current.rows
        if flags.isEmpty, event.keyCode == 125 || event.keyCode == 126, !rows.isEmpty {
            let index = rows.firstIndex { $0.id == current.selectedRow?.id } ?? 0
            let next = event.keyCode == 125 ? min(rows.count - 1, index + 1) : max(0, index - 1)
            selection.selection = rows[next].id
            return true
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            if flags.contains(.option), case let .contact(contact)? = current.selectedRow, current.whatsAppAvailable {
                let video = flags.contains(.shift)
                if let row = contact.whatsApp.first(where: { (video ? $0.video : $0.voice) != nil }), let id = video ? row.video : row.voice {
                    actions.whatsApp(id, video)
                }
                return true
            }
            if flags.isEmpty, let number = current.primaryNumber, current.calling == nil {
                callNumber(number)
                return true
            }
            return flags.isEmpty
        }
        return false
    }
}

// MARK: - View

struct CallsView: View {
    let model: CallsModel
    let actions: CallsActions
    var focusToken = 0
    @Environment(\.brand) private var c
    var body: some View {
        return ZStack {
            switch model.availability {
            case .ready:
                MacSplitView(width: 296, minimum: 280, maximum: 320) {
                    DialPad(model: model, actions: actions, focusToken: focusToken)
                } detail: {
                    CallsList(model: model, actions: actions)
                        .frame(minWidth: 365, maxWidth: .infinity, maxHeight: .infinity)
                        .navigationTitle(L10n.text("calls.window", fallback: "Calls"))
                }
                .transition(.opacity)
            default:
                CallsStateCard(model: model, actions: actions)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: CallsModel.minimumSize.width, minHeight: CallsModel.minimumSize.height)
        .macWindowBackdrop()
    }
}

/// The left side: phone, the field, the keypad, the SIM and the call button.
private struct DialPad: View {
    let model: CallsModel
    let actions: CallsActions
    let focusToken: Int
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.snapshotRendering) private var snapshot
    @State private var fieldFocused = false

    private static let keys: [(String, String)] = [
        ("1", ""), ("2", "ABC"), ("3", "DEF"), ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
        ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"), ("+", ""), ("0", ""), ("\u{232B}", ""),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                PhoneChip(model: model, actions: actions)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(height: 44)

            VStack(spacing: 8) {
                field
                Spacer(minLength: 0)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: 18), count: 3), spacing: 8) {
                    ForEach(Self.keys, id: \.0) { key in
                        Button {
                            if key.0 == "\u{232B}" { actions.backspace() } else { actions.key(key.0) }
                        } label: {
                            KeyFace(digit: key.0, letters: key.1)
                        }
                        .buttonStyle(PillButtonStyle(kind: .neutral, height: 46, horizontalPadding: 12))
                        .accessibilityLabel(key.0 == "\u{232B}" ? L10n.text("calls.delete", fallback: "Delete") : key.0)
                    }
                }
                if model.showsSims { SimPicker(model: model, actions: actions) }
                CallButton(model: model, actions: actions)
                Label(String(format: L10n.text("calls.audio.destination", fallback: "Audio on %@ or its earbuds"), model.phoneName),
                      systemImage: "speaker.wave.2")
                    .font(BrandFont.body(11, .medium))
                    .foregroundStyle(c.on2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 17)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .onAppear { fieldFocused = true }
        .onChange(of: focusToken) { _ in fieldFocused = true }
    }

    @ViewBuilder private var field: some View {
        MacSearchField(prompt: L10n.text("calls.field", fallback: "Name or number"),
                       text: Binding(get: { model.query }, set: actions.setQuery), focused: $fieldFocused, large: true)
            .help(L10n.text("calls.clear", fallback: "Clear (Esc)"))
    }
}

private struct KeyFace: View {
    let digit: String
    let letters: String
    @Environment(\.brand) private var c

    var body: some View {
        VStack(spacing: 0) {
            if digit == "\u{232B}" {
                Image(systemName: "delete.left").font(.system(size: 18, weight: .regular))
            } else {
                Text(digit).font(BrandFont.heading(digit == "+" ? 22 : 24))
                Text(letters.isEmpty ? " " : letters).font(BrandFont.body(9, .semibold)).kerning(1.2).foregroundStyle(c.on2)
            }
        }
        .foregroundStyle(c.on)
        .frame(width: 40, height: 38)
        .contentShape(Rectangle())
    }
}

/// The phone the window calls through; a menu when there are several.
private struct PhoneChip: View {
    let model: CallsModel
    let actions: CallsActions
    var body: some View {
        if model.phones.count > 1 {
            ChoiceButton(value: model.phoneName) {
                model.phones.map { phone in
                    PopUpMenuItem(title: phone.name, checked: phone.id == model.phoneID) { actions.selectPhone(phone.id) }
                }
            }
        } else {
            Label(model.phoneName, systemImage: "iphone").font(.headline).lineLimit(1)
        }
    }
}

/// A shared, keyboard-focusable control for sources and SIMs. AppKit supplies the glass.
private struct CallsChoice: View {
    let title: String
    let symbol: String
    let selected: Bool
    var stretch = false
    var textOnly = false
    let action: () -> Void
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if !textOnly { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(selected ? c.tbi : c.on)
            .padding(.horizontal, stretch ? 5 : textOnly ? 8 : 11)
            .frame(maxWidth: stretch ? .infinity : nil)
            .frame(height: 30)
            .background(Capsule().fill(selected ? c.tb : hovered ? c.on.opacity(0.07) : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .macClickPointer()
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(BrandMotion.animation(BrandMotion.small, reduce: reduce), value: selected)
    }
}

private struct SimPicker: View {
    let model: CallsModel
    let actions: CallsActions

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(model.sims.enumerated()), id: \.element.subId) { index, sim in
                let name = sim.label.isEmpty ? String(format: L10n.text("calls.sim", fallback: "SIM %d"), sim.slot + 1) : sim.label
                let selected = model.pickedSim == sim.subId
                CallsChoice(title: name, symbol: "\(sim.slot + 1).circle" + (selected ? ".fill" : ""), selected: selected, stretch: true) {
                    actions.pickSim(selected ? nil : sim.subId)
                }
                .help(String(format: L10n.text("calls.sim.help", fallback: "Call from this SIM (Command-%d)"), index + 1))
            }
        }
        .padding(3)
        .macGlassCapsule(material: .thinMaterial)
    }
}

private struct CallButton: View {
    let model: CallsModel
    let actions: CallsActions
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    var body: some View {
        ZStack {
            if let asking = model.askingSim, case .number = asking {
                SimQuestion(model: model, actions: actions)
                    .transition(reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
            } else {
                Button { if let number = model.primaryNumber { actions.callNumber(number) } } label: {
                    ZStack {
                        Circle().fill(Color(nsColor: .systemGreen))
                        if model.calling != nil {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "phone.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 60, height: 60)
                    .opacity(model.primaryNumber == nil ? 0.4 : 1)
                }
                .buttonStyle(MacActionStyle(radius: 100))
                .disabled(model.primaryNumber == nil || model.calling != nil)
                .help(L10n.text("calls.call.help", fallback: "Call (Return)"))
                .accessibilityLabel(L10n.text("calls.call", fallback: "Call"))
                .transition(.opacity)
            }
        }
        .frame(height: 64)
        .animation(BrandMotion.animation(BrandMotion.pop, reduce: reduce), value: model.askingSim != nil)
    }
}

/// "Call from which SIM?" with one button per SIM; 1 and 2 on the keyboard answer it.
private struct SimQuestion: View {
    let model: CallsModel
    let actions: CallsActions
    @Environment(\.brand) private var c

    var body: some View {
        VStack(spacing: 8) {
            Text(L10n.text("calls.sim.question", fallback: "Call from which SIM?"))
                .font(BrandFont.body(12, .semibold)).foregroundStyle(c.on2)
            HStack(spacing: 8) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        ForEach(Array(model.sims.enumerated()), id: \.element.subId) { index, sim in
            Button { actions.callWithSim(sim.subId) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "phone.fill").font(.system(size: 11, weight: .semibold))
                    Text(sim.label.isEmpty ? String(format: L10n.text("calls.sim", fallback: "SIM %d"), sim.slot + 1) : sim.label).lineLimit(1)
                }
            }
            .buttonStyle(PillButtonStyle(kind: .good, height: 40))
            .help(String(format: L10n.text("calls.sim.key", fallback: "Press %d"), index + 1))
        }
        Button(action: actions.cancelSim) { Image(systemName: "xmark") }
            .buttonStyle(PillButtonStyle(kind: .neutral, height: 40))
            .accessibilityLabel(L10n.text("action.cancel", fallback: "Cancel"))
            .help(L10n.text("action.cancel", fallback: "Cancel"))
    }
}

extension CallsTab {
    var title: String {
        switch self {
        case .recent: L10n.text("calls.source.recent", fallback: "Recents")
        case .phone: L10n.text("calls.source.phone", fallback: "Phone contacts")
        case .contacts: L10n.text("calls.source.mac", fallback: "Mac contacts")
        }
    }
    var help: String {
        switch self {
        case .recent: L10n.text("calls.recents", fallback: "Recent calls")
        case .phone: L10n.text("calls.source.phone", fallback: "Phone contacts")
        case .contacts: L10n.text("calls.macContacts.title", fallback: "Contacts on this Mac")
        }
    }
    var selectedHelp: String {
        switch self {
        case .recent: L10n.text("calls.recents.refresh", fallback: "Refresh call history")
        case .phone: L10n.text("calls.phone.refresh", fallback: "Refresh phone contacts")
        case .contacts: help
        }
    }
    var symbol: String {
        switch self {
        case .recent: "clock"
        case .phone: "iphone"
        case .contacts: "laptopcomputer"
        }
    }
}

/// Browse each source separately. Typing searches all three.
private struct CallsList: View {
    let model: CallsModel
    let actions: CallsActions
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if model.hasQuery {
                    Text(L10n.text("calls.results", fallback: "Results"))
                        .font(BrandFont.body(13, .semibold)).foregroundStyle(c.on)
                } else {
                    tabs
                }
                if model.searching || (model.showingRecents && model.recentsLoading) {
                    ProgressView().controlSize(.mini)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
            if model.tab == .contacts && !model.hasQuery {
                if !model.macContactsOn {
                    macContactsOffBanner
                } else if model.macContactsAccess == .denied || model.macContactsAccess == .restricted {
                    macContactsBanner
                }
            }
            if model.showingRecents, !model.rows.isEmpty, let message = recentsMessage {
                Text(message)
                    .font(BrandFont.body(11))
                    .foregroundStyle(c.on2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            if model.rows.isEmpty {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if snapshot {
                VStack(spacing: 2) { rows }.padding(.horizontal, 10).frame(maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) { rows }.padding(.horizontal, 10).padding(.bottom, 8)
                    }
                    .onChange(of: model.selection) { id in
                        guard let id else { return }
                        withAnimation(BrandMotion.animation(BrandMotion.small, reduce: reduce)) { proxy.scrollTo(id) }
                    }
                }
            }
            if model.showingPhone && !model.searching && (model.hasMoreContacts || model.directoryError) {
                Button(model.directoryError ? L10n.text("action.retry", fallback: "Try Again") : L10n.text("calls.phone.more", fallback: "Load more contacts")) {
                    actions.browsePhone(model.hasMoreContacts)
                }
                .buttonStyle(PillButtonStyle(kind: .neutral, height: 30))
                .padding(.vertical, 8)
            }
            footer
        }
    }

    @ViewBuilder private var rows: some View {
        ForEach(model.rows) { row in
            CallsRowView(row: row, model: model, actions: actions, selected: model.selectedRow?.id == row.id)
                .id(row.id)
                .transition(reduce ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity))
        }
    }

    private var tabs: some View {
        ViewThatFits(in: .horizontal) {
            sourceButtons(compact: false)
            sourceButtons(compact: true)
        }
    }

    private func sourceButtons(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(CallsTab.allCases, id: \.self) { tab in
                CallsChoice(title: tab.title, symbol: tab.symbol, selected: model.tab == tab,
                            textOnly: compact) { actions.selectTab(tab) }
                    .help(model.tab == tab ? tab.selectedHelp : tab.help)
            }
        }
        .padding(3)
        .fixedSize()
        .macGlassCapsule(material: .thinMaterial)
    }

    private var macContactsOffBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.crop.circle").foregroundStyle(c.on2)
            Text(L10n.text("calls.macContacts.off", fallback: "Turn on Contacts from this Mac to browse and call them here."))
                .font(BrandFont.body(11)).foregroundStyle(c.on2).lineLimit(2)
            Spacer(minLength: 0)
            Button(L10n.text("action.turnOn", fallback: "Turn On"), action: actions.enableMacContacts)
                .buttonStyle(PillButtonStyle(kind: .tonal, height: 26))
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var macContactsBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(c.on2)
            Text(L10n.text("calls.macContacts.denied", fallback: "Contacts access is off. Allow Continoid in System Settings to search this Mac\u{2019}s contacts."))
                .font(BrandFont.body(11)).foregroundStyle(c.on2).lineLimit(2)
            Spacer(minLength: 0)
            Button(L10n.text("calls.macContacts.openSettings", fallback: "Open System Settings"), action: actions.openContactsSettings)
                .buttonStyle(PillButtonStyle(kind: .tonal, height: 26))
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var recentsMessage: String? {
        let phone = model.phoneName
        if model.recentsLoading && model.status?.recents != .on {
            return String(format: L10n.text("calls.empty.checkingHistory", fallback: "Checking call history access on %@…"), phone)
        }
        switch model.status?.recents {
        case .off?:
            return String(format: L10n.text("calls.empty.recentsOff", fallback: "On %@, open Continoid Settings › Device › Calls window and allow Call history."), phone)
        case .unavailable?:
            return String(format: L10n.text("calls.empty.recentsUnavailable", fallback: "%@ doesn’t share recent calls. Type a number or a name."), phone)
        case nil:
            switch model.historyAvailability {
            case .phoneTooOld:
                return String(format: L10n.text("calls.state.tooOld", fallback: "Update Continoid on %@"), phone)
            case .phoneOff:
                return String(format: L10n.text("calls.empty.windowOff", fallback: "%@ isn’t sharing the Calls window with this Mac. Check this Mac’s access under Settings › Device › Calls window on the phone."), phone)
            default:
                return String(format: L10n.text("calls.empty.historyPending", fallback: "No call history status from %@ yet. Click Recents to check again."), phone)
            }
        case .on?:
            if model.recentsError != nil {
                return L10n.text("calls.empty.recentsError", fallback: "Couldn’t load call history. Click Recents to try again.")
            }
            return nil
        }
    }

    private var emptyText: String {
        let phone = model.phoneName
        if model.showingRecents {
            if let message = recentsMessage { return message }
            return model.recentsLoading ? "" : L10n.text("calls.empty.noRecents", fallback: "No recent calls.")
        }
        if model.showingPhone {
            guard let status = model.status else {
                return String(format: L10n.text("calls.phone.notShared", fallback: "Turn on Calls window in Continoid on %@ to share contacts."), phone)
            }
            if status.contacts == .off { return String(format: L10n.text("calls.phone.allow", fallback: "Allow Contacts in Continoid on %@."), phone) }
            if status.contacts == .unavailable { return L10n.text("calls.empty.contactsUnavailable", fallback: "Type a number to call it.") }
            if !status.browseContacts { return String(format: L10n.text("calls.phone.update", fallback: "Type a name to search contacts, or update Continoid on %@ to browse them."), phone) }
            if model.directoryError { return L10n.text("calls.phone.error", fallback: "Couldn’t load contacts.") }
            return model.searching ? "" : L10n.text("calls.phone.empty", fallback: "No contacts with phone numbers.")
        }
        if model.hasQuery {
            if model.status?.contacts == .off || model.contactsError == "permission" {
                return String(format: L10n.text("calls.empty.contactsOff", fallback: "Allow Contacts in Continoid on %@ to search names. Numbers work now."), phone)
            }
            if model.status?.contacts == .unavailable { return L10n.text("calls.empty.contactsUnavailable", fallback: "Type a number to call it.") }
            return model.searching ? "" : L10n.text("calls.empty.noMatch", fallback: "No contacts match.")
        }
        guard model.macContactsOn, model.macContactsAccess == .authorized else {
            return L10n.text("calls.empty.searchPhone", fallback: "Type a name to search your device’s contacts or enter a number to call.")
        }
        return L10n.text("calls.empty.macContactsNone", fallback: "No contacts with phone numbers on this Mac. Type a number to call it.")
    }

    private var empty: some View {
        Text(emptyText)
            .font(BrandFont.body(13))
            .foregroundStyle(c.on2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
            .transition(.opacity)
    }

    @ViewBuilder private var footer: some View {
        if let notice = model.notice {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: notice.good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(notice.good ? c.good : c.warn)
                    Text(notice.text).font(BrandFont.body(12, .medium)).foregroundStyle(c.on).lineLimit(2)
                    Spacer(minLength: 0)
                    Button(action: actions.dismissNotice) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24)
                    }
                        .buttonStyle(MacActionStyle()).foregroundStyle(c.on2)
                        .accessibilityLabel(L10n.text("action.dismiss", fallback: "Dismiss"))
                }
                .id(notice.id)
                .transition(reduce ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
            }
            .padding(.horizontal, 20)
            .frame(height: 46)
            .background(.ultraThinMaterial)
            .overlay(Rectangle().fill(c.ol).frame(height: 1), alignment: .top)
            .animation(BrandMotion.animation(BrandMotion.small, reduce: reduce), value: model.notice?.id)
        }
    }
}

private struct CallsRowView: View {
    @Environment(\.locale) private var locale
    let row: CallsRow
    let model: CallsModel
    let actions: CallsActions
    let selected: Bool
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(BrandFont.body(13, .semibold)).foregroundStyle(c.on).lineLimit(1)
                detail
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? c.tb : c.s2).opacity(selected || hovering ? 1 : 0)
        )
        .contentShape(Rectangle())
        .macClickPointer()
        .onTapGesture(count: 2) { if let number = row.number { actions.callNumber(number) } }
        .onTapGesture { actions.select(row.id) }
        .onHover { hovering = $0 }
        .animation(BrandMotion.animation(BrandMotion.small, reduce: reduce), value: selected)
        .animation(BrandMotion.animation(BrandMotion.effects, reduce: reduce), value: hovering)
        .contextMenu { menu }
    }

    private var title: String {
        switch row {
        case let .number(number): String(format: L10n.text("calls.row.callNumber", fallback: "Call %@"), number)
        case let .contact(contact): contact.name
        case let .local(contact): contact.name
        case let .recent(call): call.title
        }
    }

    @ViewBuilder private var avatar: some View {
        ZStack {
            Circle().fill(row.isMissed ? c.warningBackground : c.tb)
            switch row {
            case .number: Image(systemName: "phone.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(c.tbi)
            case let .contact(contact):
                if let data = contact.photo, let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                } else {
                    Text(callsInitials(contact.name)).font(BrandFont.body(13, .semibold)).foregroundStyle(c.tbi)
                }
            case let .local(contact): Text(callsInitials(contact.name)).font(BrandFont.body(13, .semibold)).foregroundStyle(c.tbi)
            case let .recent(call):
                if let photo = call.photo, let image = NSImage(data: photo) {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: 34, height: 34).clipShape(Circle()).accessibilityHidden(true)
                } else if let name = call.name { Text(callsInitials(name)).font(BrandFont.body(13, .semibold)).foregroundStyle(row.isMissed ? c.warn : c.tbi) } else {
                    Image(systemName: "person.fill").font(.system(size: 14)).foregroundStyle(row.isMissed ? c.warn : c.tbi)
                }
            }
        }
        .frame(width: 34, height: 34)
    }

    @ViewBuilder private var detail: some View {
        switch row {
        case .number:
            Text(L10n.text("calls.row.typed", fallback: "Through the device")).font(BrandFont.body(11)).foregroundStyle(c.on2)
        case let .contact(contact):
            let first = contact.numbers.first
            HStack(spacing: 4) {
                if contact.starred { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(c.tpi) }
                Text([first?.label, first?.address].compactMap { $0 }.joined(separator: " \u{00B7} ").ifEmpty(L10n.text("calls.row.whatsAppOnly", fallback: "WhatsApp")))
                    .font(BrandFont.body(11)).foregroundStyle(c.on2).lineLimit(1)
                if contact.numbers.count > 1 {
                    Text("+\(contact.numbers.count - 1)").font(BrandFont.body(11, .medium)).foregroundStyle(c.on2)
                }
            }
        case let .local(contact):
            let first = contact.numbers.first
            HStack(spacing: 4) {
                Text([first?.label, first?.address].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(BrandFont.body(11)).foregroundStyle(c.on2).lineLimit(1)
                if contact.numbers.count > 1 {
                    Text("+\(contact.numbers.count - 1)").font(BrandFont.body(11, .medium)).foregroundStyle(c.on2)
                }
            }
        case let .recent(call):
            let address = call.name != nil ? call.address : nil
            let timing = [callsRelativeTime(call.at, now: model.now, locale: locale), callsDuration(call.duration, locale: locale)]
                .compactMap { $0 }.joined(separator: " \u{00B7} ")
            HStack(spacing: 5) {
                Image(systemName: call.type.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(row.isMissed ? c.warn : c.on2)
                ViewThatFits(in: .horizontal) {
                    if let address, !address.isEmpty {
                        Text(address + " \u{00B7} " + timing)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(address)
                            Text(timing)
                        }
                    } else {
                        Text(timing)
                    }
                }
                .font(BrandFont.body(11)).foregroundStyle(row.isMissed ? c.warn : c.on2).lineLimit(1)
                if model.showsSims, let sub = call.subId, let slot = model.sims.first(where: { $0.subId == sub })?.slot {
                    Text("\(slot + 1)").font(BrandFont.body(9, .semibold)).foregroundStyle(c.on2)
                        .frame(width: 14, height: 14).background(Circle().fill(c.s3))
                        .help(String(format: L10n.text("calls.sim", fallback: "SIM %d"), slot + 1))
                }
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        HStack(spacing: 6) {
            if case let .contact(contact) = row, model.whatsAppAvailable, let entry = contact.whatsApp.first {
                if let voice = entry.voice {
                    RowAction(symbol: "phone.bubble", help: L10n.text("calls.whatsApp.voice", fallback: "WhatsApp call (Option-Return)"), tint: .whatsApp) {
                        actions.whatsApp(voice, false)
                    }
                }
                if let video = entry.video {
                    RowAction(symbol: "video", help: L10n.text("calls.whatsApp.video", fallback: "WhatsApp video call (Shift-Option-Return)"), tint: .whatsApp) {
                        actions.whatsApp(video, true)
                    }
                }
            }
            if let number = row.number {
                RowAction(symbol: "phone.fill", help: L10n.text("calls.call.help", fallback: "Call (Return)"), tint: .call) { actions.callNumber(number) }
            }
        }
        .opacity(selected || hovering ? 1 : 0.55)
    }

    private func command(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }
    }

    @ViewBuilder private var menu: some View {
        if let number = row.number {
            command(String(format: L10n.text("calls.menu.call", fallback: "Call %@"), number), symbol: "phone") { actions.callNumber(number) }
        }
        if case let .contact(contact) = row {
            ForEach(contact.numbers.dropFirst(), id: \.self) { number in
                command(String(format: L10n.text("calls.menu.call", fallback: "Call %@"), [number.label, number.address].compactMap { $0 }.joined(separator: " ")), symbol: "phone") {
                    actions.callNumber(number.address)
                }
            }
            if model.whatsAppAvailable {
                ForEach(contact.whatsApp, id: \.self) { entry in
                    if let voice = entry.voice { command(L10n.text("calls.menu.whatsApp", fallback: "WhatsApp Call"), symbol: "phone.bubble") { actions.whatsApp(voice, false) } }
                    if let video = entry.video { command(L10n.text("calls.menu.whatsAppVideo", fallback: "WhatsApp Video Call"), symbol: "video") { actions.whatsApp(video, true) } }
                }
            }
        }
        if case let .local(contact) = row {
            ForEach(contact.numbers.dropFirst(), id: \.self) { number in
                command(String(format: L10n.text("calls.menu.call", fallback: "Call %@"), [number.label, number.address].compactMap { $0 }.joined(separator: " ")), symbol: "phone") {
                    actions.callNumber(number.address)
                }
            }
        }
        if model.whatsAppOnMac, let number = row.whatsAppNumber {
            Divider()
            command(L10n.text("calls.menu.whatsAppMac", fallback: "Open in WhatsApp on This Mac"), symbol: "arrow.up.forward.app") { actions.openWhatsAppOnMac(number) }
        }
        if let number = row.number {
            Divider()
            command(L10n.text("calls.menu.copy", fallback: "Copy Number"), symbol: "doc.on.doc") { actions.copyNumber(number) }
        }
    }
}

private struct RowAction: View {
    enum Tint { case call, whatsApp }
    let symbol: String
    let help: String
    let tint: Tint
    let action: () -> Void
    @Environment(\.brand) private var c

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint == .call ? c.tgi : c.good)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint == .call ? c.tg : c.s3))
        }
        .buttonStyle(MacActionStyle(radius: 100))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The whole window when it cannot call yet: what is missing and the one thing to do.
private struct CallsStateCard: View {
    let model: CallsModel
    let actions: CallsActions
    @Environment(\.brand) private var c

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 30, weight: .regular)).foregroundStyle(c.tbi)
                .frame(width: 64, height: 64).background(Circle().fill(c.tb))
            Text(title).font(BrandFont.heading(20)).foregroundStyle(c.on).multilineTextAlignment(.center)
            if let detail { Text(detail).font(BrandFont.body(13)).foregroundStyle(c.on2).multilineTextAlignment(.center).frame(maxWidth: 380) }
            button
        }
        .padding(32)
    }

    private var symbol: String {
        switch model.availability {
        case .phoneOff, .phoneTooOld: "iphone"
        case .noPhone: "iphone.slash"
        case .loading, .ready: "phone"
        }
    }

    private var title: String {
        switch model.availability {
        case let .phoneOff(name): String(format: L10n.text("calls.state.phoneOff", fallback: "Allow this Mac on %@"), name)
        case let .phoneTooOld(name): String(format: L10n.text("calls.state.tooOld", fallback: "Update Continoid on %@"), name)
        case .noPhone: L10n.text("calls.state.noPhone", fallback: "Connect your device to call from this Mac")
        case let .loading(name): String(format: L10n.text("calls.state.loading", fallback: "Connecting to %@\u{2026}"), name)
        case .ready: ""
        }
    }

    private var detail: String? {
        switch model.availability {
        case .phoneOff: L10n.text("calls.state.phoneOff.detail", fallback: "On the device, open Continoid Settings > Device > Calls window, then allow this Mac.")
        case .phoneTooOld: L10n.text("calls.state.tooOld.detail", fallback: "The Calls window needs the newest Continoid on both devices.")
        case .noPhone, .loading, .ready: nil
        }
    }

    @ViewBuilder private var button: some View {
        switch model.availability {
        case .phoneOff, .phoneTooOld:
            EmptyView()
        case .loading:
            if model.recentsLoading { ProgressView().controlSize(.small) }
        case .noPhone:
            Button(L10n.text("devices.openSettings", fallback: "Open Device Settings"), action: actions.openDevices)
                .buttonStyle(PillButtonStyle(kind: .tonal, height: 32))
        case .ready:
            EmptyView()
        }
    }
}

private extension RecentCallType {
    var symbol: String {
        switch self {
        case .incoming: "arrow.down.left"
        case .outgoing: "arrow.up.right"
        case .missed: "arrow.down.left"
        case .rejected, .blocked: "nosign"
        case .voicemail: "recordingtape"
        }
    }
}

private extension CallsRow {
    var isMissed: Bool {
        if case let .recent(call) = self { return call.type == .missed }
        return false
    }

    /// The number WhatsApp Desktop can open a chat with.
    var whatsAppNumber: String? {
        switch self {
        case let .contact(contact): contact.whatsApp.first?.address.ifEmpty(nil) ?? contact.numbers.first?.address
        case let .local(contact): contact.numbers.first?.address
        case let .number(number): number
        case let .recent(call): call.address.isEmpty ? nil : call.address
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
    func ifEmpty(_ fallback: String?) -> String? { isEmpty ? fallback : self }
}

// MARK: - Panel entry

/// The menu bar panel's way into the Calls window, while it is on for the phone.
struct CallsPanelButton: View {
    let action: () -> Void
    @Environment(\.brand) private var c

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "phone").font(.system(size: 12, weight: .medium))
                Text(L10n.text("calls.window", fallback: "Calls")).font(BrandFont.body(12, .medium))
            }
            .foregroundStyle(c.on)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(c.s1))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(c.olv, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(MacActionStyle())
        .help(L10n.text("calls.entry.help", fallback: "Call through your device from this Mac"))
    }
}
