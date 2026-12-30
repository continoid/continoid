import AppKit
import Combine
import SwiftUI

/// The panes Settings had before the six groups. They stay as ids: deep links, notifications (their raw value is in
/// the notification's userInfo), setup's More options and the test hooks name them. Each maps to a group and the
/// card it scrolls to (SettingsCards.swift).
enum SettingsPane: String, CaseIterable, Identifiable {
    case thisMac, devices, clipboard, notifications, messages, calls, files, media, remoteControl, privacy, updates, general, about
    /// Were Privacy sub-pages; now cards in Privacy.
    case permissions, reset
    /// Was a Devices sub-page; now a card in Devices.
    case away
    /// The card at the end of App, while the version in About has been clicked five times (DeveloperMenu.swift).
    case developer

    var id: String { rawValue }

    /// The pane's name: setup's More options heading.
    var title: String {
        switch self {
        case .thisMac: L10n.text("settings.thisMac", fallback: "This Mac")
        case .devices: L10n.text("settings.devicesPermissions", fallback: "Devices and permissions")
        case .clipboard: L10n.text("settings.clipboard", fallback: "Clipboard")
        case .notifications: L10n.text("settings.notifications", fallback: "Notifications")
        case .messages: L10n.text("sms.title", fallback: "Text messages")
        case .calls: L10n.text("settings.calls", fallback: "Calls")
        case .files: L10n.text("settings.files", fallback: "Files")
        case .media: L10n.text("settings.mediaActions", fallback: "Media and quick actions")
        case .remoteControl: L10n.text("settings.remoteControl", fallback: "Remote control")
        case .privacy: L10n.text("settings.privacy", fallback: "Privacy")
        case .updates: L10n.text("settings.updates", fallback: "Updates")
        case .general: L10n.text("settings.general", fallback: "General")
        case .about: L10n.text("settings.about", fallback: "About")
        case .permissions: L10n.setup("permissions.title", fallback: "Permissions")
        case .reset: L10n.setup("reset.title", fallback: "Reset Continoid on this device")
        case .away: "Tailscale"
        case .developer: L10n.text("settings.developer", fallback: "Developer and experimental")
        }
    }
}

/// A link to an old pane: the card to show. `token` makes the same link scroll again.
struct SettingsCardRequest: Equatable {
    let card: SettingsCardID
    var token = UUID()
}

/// Settings navigation, search and window presentation. SettingsGroupViews builds the
/// selected group's cards from the model and actions supplied by LiveSettingsView.
struct SettingsWindowView: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Binding var group: SettingsGroup
    /// A link to an old pane: the card to scroll to (screenshots start the group at it).
    let request: SettingsCardRequest?
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.brandReduceMotion) private var reduce
    @State private var query: String
    @State private var selected: Int
    @State private var target: SettingsSearchTarget?
    @State private var searchFocused = false
    @StateObject private var keys = SettingsSearchKeys()
    /// Screenshots draw the search field as focused.
    private let showsSearchFocus: Bool

    static let size = CGSize(width: 880, height: 600)

    /// `searchQuery`, `searchSelection` and `searchTarget` start the window mid-search, for screenshots.
    init(model: SettingsModel, actions: SettingsActions, group: Binding<SettingsGroup>, request: SettingsCardRequest? = nil,
         searchQuery: String = "", searchSelection: Int = 0, searchTarget: SettingsSearchTarget? = nil, showsSearchFocus: Bool = false) {
        self.model = model
        self.actions = actions
        _group = group
        self.request = request
        _query = State(initialValue: searchQuery)
        _selected = State(initialValue: searchSelection)
        _target = State(initialValue: searchTarget)
        self.showsSearchFocus = showsSearchFocus
    }

    /// The window opened at an old pane: its group, scrolled to its card.
    init(model: SettingsModel, actions: SettingsActions, pane: Binding<SettingsPane>,
         searchQuery: String = "", searchSelection: Int = 0, searchTarget: SettingsSearchTarget? = nil, showsSearchFocus: Bool = false) {
        let start = pane.wrappedValue
        self.init(model: model, actions: actions, group: .constant(start.group),
                  request: start.card == start.group.cards(developer: true).first ? nil : SettingsCardRequest(card: start.card),
                  searchQuery: searchQuery, searchSelection: searchSelection, searchTarget: searchTarget, showsSearchFocus: showsSearchFocus)
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let outcome = searching ? SettingsSearchOutcome.run(query, entries: SettingsSearchRegistry.entries(model)) : SettingsSearchOutcome()
        let content = MacSplitView(width: 224, minimum: 188, maximum: 260) {
            SettingsSidebar(model: model, group: $group, query: $query, focused: $searchFocused, showsFocus: showsSearchFocus || searchFocused,
                            outcome: outcome, selected: selected, open: open, hover: { if !outcome.isEmpty { selected = $0 } },
                            choose: { target = nil })
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                if group != .support && (snapshot || !usesNavigationTitle) {
                    detailHeader
                }
                ScrollViewReader { proxy in
                    BoundedScroll {
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 16) {
                                SettingsGroupView(group: group, model: model, actions: actions,
                                                  startCard: snapshot ? (request?.card ?? target?.card) : nil)
                            }
                            .frame(maxWidth: 760)
                            .padding(.horizontal, 20)
                            .padding(.top, 20)
                            .padding(.bottom, 24)
                            .frame(maxWidth: .infinity)
                            .id(group)
                            .transition(reduce ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
                        }
                    }
                    .onChange(of: target) { shown in reveal(shown, proxy: proxy) }
                }
                if group == .app { releaseNotesFooter }
            }
            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(group.title)
            .environment(\.settingsSearchHighlight, target?.group == group ? target : nil)
        }
        .macWindowBackdrop()
        Group {
            if snapshot {
                content.frame(width: Self.size.width, height: Self.size.height)
            } else {
                content.frame(minWidth: 700, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: query) { _ in
            selected = -1
            keys.hasQuery = searching
        }
        .onChange(of: searchFocused) { keys.fieldFocused = $0 }
        .onChange(of: request) { showCard($0) }
        .onReceive(keys.commands) { command in handle(command, outcome: outcome) }
        #if DEBUG
        .task(id: SettingsTestHooks.Probe(query: query, selected: selected, pane: group.rawValue, target: target?.title,
                                          fieldFocused: searchFocused, choosable: outcome.choosable.map(\.id))) {
            if TestInstance.enabled {
                SettingsTestHooks.shared.probe = SettingsTestHooks.Probe(query: query, selected: selected, pane: group.rawValue, target: target?.title,
                                                                         fieldFocused: searchFocused, choosable: outcome.choosable.map(\.id))
            }
        }
        #endif
        .onAppear {
            if !snapshot {
                keys.install()
                showCard(request)
            }
        }
        .onDisappear { keys.remove() }
    }

    private var usesNavigationTitle: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    private var detailHeader: some View {
        Text(group.title)
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .frame(maxWidth: .infinity)
    }

    private var releaseNotesFooter: some View {
        HStack {
            Spacer()
            Button(L10n.text("updates.releaseNotes", fallback: "Release notes")) { actions.openURL(SettingsLinks.releases) }
                .buttonStyle(MacLinkStyle())
                .font(BrandFont.body(12, .semibold))
                .foregroundStyle(c.pri)
        }
        .padding(.horizontal, 28)
        .frame(height: 40)
        .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
    }

    // MARK: Search

    /// Opens the result's group and shows its row, opening its card's More options first when the row is in them; the
    /// results stay, as in System Settings, until Escape.
    private func open(_ row: SettingsSearchRow) {
        let entry = row.entry
        withAnimation(BrandMotion.animation(BrandMotion.small, reduce: reduce)) { group = entry.group }
        // A row hidden until its switch is on (the Calls window's options) shows that switch instead.
        target = SettingsSearchTarget(group: entry.group, scope: entry.scope, title: entry.anchorTitle(in: model), card: entry.card,
                                      expand: entry.expands(in: model))
    }

    /// A link to an old pane: its group, scrolled to the top of its card.
    private func showCard(_ request: SettingsCardRequest?) {
        guard let request else { return }
        group = request.card.group
        target = SettingsSearchTarget(group: request.card.group, card: request.card)
    }

    /// Scrolls the found row to the middle (or a linked card to the top) once its group has laid out; the row pulses
    /// by itself (SearchPulse). The highlight is dropped after it has faded, so coming back later shows no stale mark.
    private func reveal(_ shown: SettingsSearchTarget?, proxy: ScrollViewProxy) {
        guard let shown else { return }
        let id: AnyHashable?
        let anchor: UnitPoint
        if let title = shown.title {
            id = SearchAnchorID(scope: shown.scope, title: title)
            anchor = .center
        } else if let card = shown.card {
            id = SettingsCardScrollID(card: card)
            anchor = .top
        } else {
            id = nil
            anchor = .top
        }
        if let id {
            // An agent's card opens first (AgentBlock), and so do More options: their rows exist only once they have.
            let settle = shown.scope?.hasPrefix("agent:") == true ? 0.45 : shown.expand != nil ? 0.3 : 0.12
            DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                if reduce {
                    proxy.scrollTo(id, anchor: anchor)
                } else {
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: anchor) }
                    // An animation that cannot run (the window hidden behind the lock screen or another Space) leaves the
                    // group where it was: land on the row anyway once the animation would have ended.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        if target?.token == shown.token { proxy.scrollTo(id, anchor: anchor) }
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            if target?.token == shown.token { target = nil }
        }
    }

    private func handle(_ command: SettingsSearchKeys.Command, outcome: SettingsSearchOutcome) {
        let rows = outcome.choosable
        switch command {
        case .focus:
            searchFocused = true
        case let .move(delta):
            guard !rows.isEmpty else { return }
            selected = min(max(selected + delta, 0), rows.count - 1)
        case .submit:
            if let row = outcome.submittedRow(at: selected) {
                if selected < 0 { selected = 0 }
                open(row)
            }
        case .clear:
            query = ""
            target = nil
        }
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    private static let rows = SettingsGroup.allCases.filter { $0 != .support && $0 != .app }
    // Allow for a 32-point label, sidebar row padding, and the list's own insets.
    private static let navigationHeight = CGFloat(rows.count) * 44 + 16

    let model: SettingsModel
    @Binding var group: SettingsGroup
    @Binding var query: String
    @Binding var focused: Bool
    let showsFocus: Bool
    let outcome: SettingsSearchOutcome
    let selected: Int
    let open: (SettingsSearchRow) -> Void
    let hover: (Int) -> Void
    /// A group chosen from the list: the search highlight is dropped.
    let choose: () -> Void
    @Environment(\.snapshotRendering) private var snapshot

    private func groupLabel(_ item: SettingsGroup) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: item.symbol, tint: item.tint, size: 26, corner: 7)
            Text(item.title).font(.body.weight(.medium))
        }
        .frame(minHeight: 32)
    }

    private var selection: Binding<SettingsGroup?> {
        Binding(get: { Self.rows.contains(group) ? group : nil }, set: { item in
            guard let item else { return }
            select(item)
        })
    }

    private func select(_ item: SettingsGroup) {
        choose()
        group = item
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacSearchField(prompt: L10n.text("settings.search", fallback: "Search"), text: $query,
                           focused: snapshot ? .constant(showsFocus) : $focused,
                           label: L10n.text("settings.search.label", fallback: "Search settings"))
                .padding(12)
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                SettingsSearchResultsList(query: query, outcome: outcome, selected: selected, open: open, hover: hover)
                    .padding(.horizontal, 8)
                footer()
            } else if snapshot {
                ForEach(Self.rows) { item in
                    groupLabel(item)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(item == group ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(.horizontal, 10)
                Spacer()
                footer()
            } else {
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 0) {
                        navigationList()
                            .frame(minHeight: Self.navigationHeight)
                        footer()
                    }
                    navigationList(includesFooter: true)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func navigationList(includesFooter: Bool = false) -> some View {
        List(selection: selection) {
            ForEach(Self.rows) { item in
                groupLabel(item)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .badge(item == .devices ? model.trustedDevices.count : 0)
                    .macSelectableRow()
                    .tag(item)
            }
            if includesFooter {
                footer(inset: 0)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private func footer(inset: CGFloat = 8) -> some View {
        VStack(spacing: 2) {
            footerButton(.support, inset: inset) { groupLabel(.support) }
            footerButton(.app, inset: inset) {
                HStack(spacing: 9) {
                    AuroraMark(size: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Edition.displayName).font(.body.weight(.medium))
                        Text(UpdateFlowText.label(model.shortVersion)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, inset)
    }

    private func footerButton<Label: View>(_ item: SettingsGroup, inset: CGFloat, @ViewBuilder label: () -> Label) -> some View {
        Button {
            focused = false
            query = ""
            select(item)
        } label: {
            label()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inset)
                .padding(.vertical, 6)
                .background(group == item ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(MacActionStyle(highlightsHover: false))
        .accessibilityAddTraits(group == item ? .isSelected : [])
    }
}

// MARK: - Panes

/// What an old pane held: its cards, in order (setup's More options, screenshots of one feature).
struct SettingsPaneView: View {
    let pane: SettingsPane
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        SettingsCardsView(cards: pane.cards.filter { $0 != .developer || model.developerMenu }, model: model, actions: actions)
    }
}

// MARK: - Live settings

@MainActor
final class SettingsWindowController {
    private let discovery: BonjourDiscovery
    private let pairing: PairingCoordinator
    private let settings: ContinoidSettings
    private let updater: AppUpdater
    private var window: NSWindow?

    init(discovery: BonjourDiscovery, pairing: PairingCoordinator, settings: ContinoidSettings, updater: AppUpdater) {
        self.discovery = discovery
        self.pairing = pairing
        self.settings = settings
        self.updater = updater
    }

    func show() {
        if window == nil {
            let content = LiveSettingsView(discovery: discovery, pairing: pairing, settings: settings, updater: updater)
            let hosting = NSHostingController(rootView: content)
            hosting.sizingOptions = []
            let created = SettingsWindow.make(content: hosting,
                                              title: L10n.text("settings.window", fallback: "Continoid Settings"))
            window = created
        }
        ContinoidWindows.activateAndShow(window)
        (window as? SettingsWindow)?.trace("show")
    }

    /// Opens Settings at `pane` (a notification that points at a setting, such as the email code model prompt).
    func show(pane: SettingsPane) {
        SettingsPaneRequest.shared.pane = pane
        show()
    }
}

/// A pane the Settings window should switch to; the window takes it and clears it.
@MainActor
final class SettingsPaneRequest: ObservableObject {
    static let shared = SettingsPaneRequest()
    @Published var pane: SettingsPane?
}
