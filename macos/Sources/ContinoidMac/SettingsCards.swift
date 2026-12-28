import SwiftUI

/*
 * Settings, direction A (26 Nov 2026): six groups in the sidebar, and one card per feature. A card has the
 * feature's switch in its header, the two or three rows people use most, one Devices row of chips for the
 * per-device choice, and More options for the rest. Every setting has one home. The old panes live on as
 * `SettingsPane`, the id deep links, notifications and setup still use: each maps to a group and a card.
 */

/// The destinations in the Settings sidebar.
enum SettingsGroup: String, CaseIterable, Identifiable {
    case devices, sharing, phone, control, privacy, support, app

    var id: String { rawValue }

    var title: String {
        switch self {
        case .devices: L10n.text("settings.group.devices", fallback: "Devices")
        case .sharing: L10n.text("settings.group.sharing", fallback: "Sharing")
        case .phone: L10n.text("settings.group.phone", fallback: "Device")
        case .control: L10n.text("settings.group.control", fallback: "Control")
        case .privacy: L10n.text("settings.group.privacy", fallback: "Privacy")
        case .support: L10n.text("settings.group.support", fallback: "Support")
        case .app: L10n.text("settings.group.app", fallback: "App")
        }
    }

    var symbol: String {
        switch self {
        case .devices: "laptopcomputer.and.iphone"
        case .sharing: "arrow.right.square"
        case .phone: "iphone"
        case .control: "cursorarrow"
        case .privacy: "shield"
        case .support: "heart.fill"
        case .app: "gearshape"
        }
    }

    var tint: TileTint {
        switch self {
        case .devices, .sharing, .support: .blue
        case .phone: .purple
        case .control: .green
        case .privacy, .app: .neutral
        }
    }

    /// The cards, top to bottom. Developer shows only while it is on.
    func cards(developer: Bool) -> [SettingsCardID] {
        SettingsCardID.allCases.filter { $0.group == self && ($0 != .developer || developer) }
    }
}

/// One card: a feature, or a part of the app (This Mac, Permissions, About).
enum SettingsCardID: String, CaseIterable, Identifiable {
    // Devices
    case thisMac, pairedDevices, pair, tailscale
    // Sharing
    case clipboard, files, media, links
    // Phone
    case notifications, codes, focus, messages, calls, callsWindow, callQuiet, battery, find, ping
    // Control
    case remoteControl, macScreen, macActions
    // Privacy
    case activity, permissions, revealAuth, logging, reset
    // App
    case updates, general, sync, about, developer

    var id: String { rawValue }

    var group: SettingsGroup {
        switch self {
        case .thisMac, .pairedDevices, .pair, .tailscale: .devices
        case .clipboard, .files, .media, .links: .sharing
        case .notifications, .codes, .focus, .messages, .calls, .callsWindow, .callQuiet, .battery, .find, .ping: .phone
        case .remoteControl, .macScreen, .macActions: .control
        case .activity, .permissions, .revealAuth, .logging, .reset: .privacy
        case .updates, .general, .sync, .about, .developer: .app
        }
    }

    /// The card's heading: the feature's name.
    var title: String {
        switch self {
        case .thisMac: L10n.text("settings.thisMac", fallback: "This Mac")
        case .pairedDevices: L10n.text("settings.card.paired", fallback: "Paired devices")
        case .pair: L10n.text("devices.pair", fallback: "Pair a new device")
        case .tailscale: "Tailscale"
        case .battery: L10n.text("settings.card.battery", fallback: "Battery")
        case .find: L10n.text("settings.card.find", fallback: "Find device")
        case .ping: L10n.text("settings.card.ping", fallback: "Ping")
        case .clipboard: L10n.text("settings.clipboard", fallback: "Clipboard")
        case .files: L10n.text("settings.files", fallback: "Files")
        case .media: L10n.text("settings.card.media", fallback: "Media")
        case .links: L10n.text("settings.card.links", fallback: "Links")
        case .notifications: L10n.text("settings.notifications", fallback: "Notifications")
        case .codes: L10n.text("codes.title", fallback: "Codes from messages")
        case .focus: L10n.text("focus.title", fallback: "Do Not Disturb Sync")
        case .messages: L10n.text("sms.title", fallback: "Text messages")
        case .calls: L10n.text("settings.calls", fallback: "Calls")
        case .callsWindow: L10n.text("calls.window.title", fallback: "Calls window")
        case .callQuiet: L10n.text("callMedia.title", fallback: "Quiet media during calls")
        case .remoteControl: L10n.text("settings.remoteControl", fallback: "Remote control")
        case .macScreen: MacScreenSettings.cardTitle
        case .macActions: L10n.text("settings.macActions", fallback: "Mac actions")
        case .activity: L10n.text("settings.activity", fallback: "Activity")
        case .permissions: L10n.setup("permissions.title", fallback: "Permissions")
        case .revealAuth: L10n.text("revealAuth.title", fallback: "Unlock to reveal")
        case .logging: L10n.text("settings.logging", fallback: "Logging")
        case .reset: L10n.setup("reset.title", fallback: "Reset Continoid on this device")
        case .updates: L10n.text("settings.updates", fallback: "Updates")
        case .general: L10n.text("settings.general", fallback: "General")
        case .sync: L10n.text("settings.card.sync", fallback: "Sync settings")
        case .about: L10n.text("settings.about", fallback: "About")
        case .developer: L10n.text("settings.developer", fallback: "Developer and experimental")
        }
    }

    var symbol: String {
        switch self {
        case .thisMac: "laptopcomputer"
        case .pairedDevices: "laptopcomputer.and.iphone"
        case .pair: "plus"
        case .tailscale: "network"
        case .battery: "battery.75"
        case .find: "dot.radiowaves.left.and.right"
        case .ping: "bell.badge"
        case .clipboard: "doc.on.clipboard"
        case .files: "folder"
        case .media: "music.note"
        case .links: "link"
        case .notifications: "bell"
        case .codes: "number"
        case .focus: "moon"
        case .messages: "message"
        case .calls: "phone"
        case .callsWindow: "circle.grid.3x3"
        case .callQuiet: "speaker.slash"
        case .remoteControl: "cursorarrow.rays"
        case .macScreen: "display"
        case .macActions: "lock"
        case .activity: "clock.arrow.circlepath"
        case .permissions: "lock.shield"
        case .revealAuth: "touchid"
        case .logging: "doc.text"
        case .reset: "arrow.counterclockwise"
        case .updates: "arrow.triangle.2.circlepath"
        case .general: "gearshape"
        case .sync: "gearshape.2"
        case .about: "info.circle"
        case .developer: "hammer"
        }
    }

    var tint: TileTint {
        switch self {
        case .thisMac, .pairedDevices, .pair, .tailscale, .clipboard, .media, .links, .find, .ping: .blue
        case .battery, .files, .messages, .calls, .callsWindow: .green
        case .notifications, .codes, .focus, .callQuiet, .remoteControl, .macScreen, .macActions, .updates: .purple
        case .activity, .permissions, .revealAuth, .logging, .reset, .general, .sync, .about, .developer: .neutral
        }
    }
}

extension SettingsPane {
    /// The group an old pane's settings live in now. Every pane has one (SettingsGroupTests).
    var group: SettingsGroup { card.group }

    /// The card a link to this pane scrolls to.
    var card: SettingsCardID { cards[0] }

    /// The cards that hold what this pane held, in order: what setup's More options shows for it.
    var cards: [SettingsCardID] {
        switch self {
        case .thisMac: [.thisMac]
        case .devices: [.pairedDevices, .pair, .tailscale]
        case .away: [.tailscale]
        case .clipboard: [.clipboard]
        case .notifications: [.notifications, .codes, .focus]
        case .messages: [.messages]
        case .calls: [.calls, .callsWindow, .callQuiet]
        case .files: [.files]
        case .media: [.media, .links, .battery, .find, .ping, .macActions]
        case .remoteControl: [.remoteControl, .macScreen]
        case .privacy: [.activity, .permissions, .revealAuth, .logging, .reset]
        case .permissions: [.permissions]
        case .reset: [.reset]
        case .updates: [.updates]
        case .general: [.general, .sync]
        case .about: [.about]
        case .developer: [.developer]
        }
    }
}

/// Where a card sits, for scrolling to it.
struct SettingsCardScrollID: Hashable {
    let card: SettingsCardID
}

// MARK: - Environment

private struct CardFlatKey: EnvironmentKey { static let defaultValue = false }
private struct ExpandAllKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Inside a feature card: a SettingsCard draws as a section of the card, not a box of its own.
    var settingsCardFlat: Bool {
        get { self[CardFlatKey.self] }
        set { self[CardFlatKey.self] = newValue }
    }

    /// Every card's More options open (setup's More options, screenshots, the registry tests).
    var settingsExpandAll: Bool {
        get { self[ExpandAllKey.self] }
        set { self[ExpandAllKey.self] = newValue }
    }
}

// MARK: - The card

/// Glass sits behind the controls so switches and text keep their native rendering.
struct SettingsGroupBox<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.brand) private var c
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                if opaque || snapshot {
                    shape.fill(opaque ? Color(nsColor: .controlBackgroundColor) : c.s1)
                        .overlay(shape.strokeBorder(c.olv, lineWidth: 0.5))
                } else {
                    Color.clear.macGlassSurface(cornerRadius: 16, material: .ultraThinMaterial)
                }
            }
            .overlay {
                if contrast == .increased { shape.strokeBorder(c.on2).allowsHitTesting(false) }
            }
    }
}

/// A feature's switch, drawn in its card's header.
struct CardToggle {
    /// The switch's own name: the row search finds it by, and what VoiceOver adds when it differs from the card's title.
    let title: String
    let isOn: Bool
    var enabled = true
    let set: (Bool) -> Void
}

/// A feature card: header (icon, name, switch), the common rows, then More options.
struct FeatureCard<Content: View, More: View>: View {
    let card: SettingsCardID
    var title: String?
    /// A line under the title, only where the name alone does not say what turning it on means.
    var detail: String?
    var toggle: CardToggle?
    /// The header's search anchor when it has no switch (Pair a new device, Permissions).
    var headerAnchor: String?
    /// Full explanation shown in an `i` popover beside the card's title.
    var info: String?
    /// Under the card, or at the end of More options when there is one.
    var footnote: String?
    private let hasMore: Bool
    private let showMore: Bool
    private var showsHeader = true
    private var disclosureTitle: String?
    private var moreLabel: String { disclosureTitle ?? L10n.text("settings.more", fallback: "More options") }
    private let content: Content
    private let more: More
    @State private var expanded = false
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.settingsExpandAll) private var expandAll
    @Environment(\.settingsSearchHighlight) private var highlight

    init(card: SettingsCardID, title: String? = nil, detail: String? = nil, toggle: CardToggle? = nil, headerAnchor: String? = nil,
         info: String? = nil, footnote: String? = nil, showMore: Bool = true,
         showsHeader: Bool = true, disclosureTitle: String? = nil,
         @ViewBuilder content: () -> Content, @ViewBuilder more: () -> More) {
        self.card = card
        self.title = title
        self.detail = detail
        self.toggle = toggle
        self.headerAnchor = headerAnchor
        self.info = info
        self.footnote = footnote
        self.showMore = showMore
        self.showsHeader = showsHeader
        self.disclosureTitle = disclosureTitle
        self.content = content()
        self.more = more()
        hasMore = true
    }

    private var open: Bool { expanded || expandAll || (snapshot && highlight?.expand == card) }
    private var name: String { title ?? card.title }

    var body: some View {
        let displaysMore = hasMore && showMore
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    if showsHeader { header }
                    content
                    if displaysMore {
                        if expandAll {
                            additionalOptions
                        } else if snapshot {
                            Divider()
                            Label(moreLabel,
                                  systemImage: open ? "chevron.down" : "chevron.right")
                                .padding(.vertical, 8)
                            if open { additionalOptions }
                        } else {
                            Divider()
                            DisclosureGroup(isExpanded: Binding(get: { open }, set: { expanded = $0 })) {
                                additionalOptions
                            } label: {
                                Text(moreLabel)
                                    .accessibilityLabel(disclosureTitle ?? String(format: L10n.text("settings.more.label", fallback: "More options for %@"), name))
                            }
                            .disclosureGroupStyle(MacDisclosureStyle())
                        }
                    }
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.settingsCardFlat, true)
            }
            if !displaysMore, let footnote {
                Text(footnote)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.horizontal, 4)
            }
        }
        .id(SettingsCardScrollID(card: card))
        .onAppear { if highlight?.expand == card { expanded = true } }
        .onChange(of: highlight?.token) { _ in if highlight?.expand == card { expanded = true } }
    }

    @ViewBuilder private var header: some View {
        if let toggle {
            HStack(spacing: 12) {
                headerText
                    .allowsHitTesting(false)
                    .opacity(toggle.enabled ? 1 : 0.45)
                    .accessibilityHidden(true)
                if let info, !info.isEmpty {
                    SettingsInfoButton(title: name, text: info)
                }
                Spacer(minLength: 0)
                Toggle(isOn: Binding(get: { toggle.isOn }, set: toggle.set)) { EmptyView() }
                    .labelsHidden()
                    .toggleStyle(BrandSwitchStyle())
                    .fixedSize()
                    .disabled(!toggle.enabled)
                    .accessibilityLabel(name)
                    .modifier(OptionalHint(text: [toggle.title == name ? nil : toggle.title, detail].compactMap { $0 }.joined(separator: ". ")))
            }
            .padding(.vertical, 8)
            .macSwitchRow(isOn: toggle.isOn, enabled: toggle.enabled, set: toggle.set)
            .settingsSearchAnchor(toggle.title)
        } else {
            HStack(spacing: 6) {
                headerText
                if let info, !info.isEmpty {
                    SettingsInfoButton(title: name, text: info)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .modifier(OptionalAnchor(title: headerAnchor))
        }
    }

    private var headerText: some View {
        HStack(spacing: 12) {
            IconTile(symbol: card.symbol, tint: card.tint, size: 30, corner: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(BrandFont.body(15, .semibold))
                    .foregroundStyle(c.on)
                    .accessibilityAddTraits(toggle == nil ? .isHeader : [])
                if let detail {
                    Text(detail)
                        .font(BrandFont.body(12))
                        .foregroundStyle(c.on2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var additionalOptions: some View {
        VStack(alignment: .leading, spacing: 0) {
            more
            if let footnote { note(footnote) }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(BrandFont.body(12))
            .foregroundStyle(c.on2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
    }
}

extension FeatureCard where More == EmptyView {
    /// A card with nothing more to show.
    init(card: SettingsCardID, title: String? = nil, detail: String? = nil, toggle: CardToggle? = nil, headerAnchor: String? = nil,
         info: String? = nil, footnote: String? = nil, @ViewBuilder content: () -> Content) {
        self.card = card
        self.title = title
        self.detail = detail
        self.toggle = toggle
        self.headerAnchor = headerAnchor
        self.info = info
        self.footnote = footnote
        self.content = content()
        more = EmptyView()
        hasMore = false
        showMore = false
    }
}

/// A hint only when there is something to add: an empty hint still makes VoiceOver pause.
private struct OptionalHint: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text, !text.isEmpty { content.accessibilityHint(Text(text)) } else { content }
    }
}

private struct OptionalAnchor: ViewModifier {
    let title: String?

    func body(content: Content) -> some View {
        if let title { content.settingsSearchAnchor(title) } else { content }
    }
}

// MARK: - Devices row

/// One device's chip: its name, and whether this feature is on for it.
struct DeviceChoiceChip: Identifiable {
    let id: String
    let name: String
    let isOn: Bool
    var enabled = true
    /// The row title the old per-device switch had: search finds the chip by it, in the device's scope.
    let anchor: String
    /// Why it does not work although chosen ("Off on OnePlus 11"); the Devices row lists these.
    var note: String?
    let set: (Bool) -> Void
}

/// "Devices" and a chip per paired device, wrapping to the right.
struct DeviceChoicesRow: View {
    /// What the chips turn on, for VoiceOver ("OnePlus 11, Clipboard").
    let feature: String
    let chips: [DeviceChoiceChip]
    /// The row's title: "Devices", or what a second row of chips chooses.
    var title: String?
    /// The row's own search anchor, where an old list became this row ("Phones allowed to control this Mac").
    var anchor: String?
    /// A line under the title: the chips' notes, or why every chip is off.
    var subtitle: String?
    @Environment(\.brand) private var c

    var body: some View {
        let notes = chips.compactMap(\.note)
        let line = subtitle ?? (notes.isEmpty ? nil : notes.joined(separator: "\n"))
        HStack(alignment: .center, spacing: 12) {
            RowText(title: title ?? L10n.text("settings.devicesRow", fallback: "Devices"), subtitle: line, warning: subtitle == nil && !notes.isEmpty)
                .frame(minWidth: 140, alignment: .leading)
            if chips.isEmpty {
                Text(L10n.text("devices.none", fallback: "No paired devices yet"))
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
            } else {
                TrailingWrap(spacing: 8, lineSpacing: 8) {
                    ForEach(chips) { chip in
                        DeviceChoiceChipView(chip: chip, feature: feature)
                            .settingsSearchAnchor(chip.anchor, inset: -3)
                            .settingsSearchScope(chip.id)
                    }
                }
                // The chips take the room they need first; the title and notes wrap in what is left.
                .layoutPriority(1)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .modifier(OptionalAnchor(title: anchor))
        .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
    }
}

struct DeviceChoiceChipView: View {
    let chip: DeviceChoiceChip
    let feature: String
    @Environment(\.brand) private var c
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.brandReduceMotion) private var reduce

    var body: some View {
        let on = chip.isOn
        Button {
            withAnimation(BrandMotion.animation(BrandMotion.small, reduce: reduce)) { chip.set(!on) }
        } label: {
            HStack(spacing: 5) {
                Text(chip.name)
                    .font(BrandFont.body(12, .semibold))
                    .lineLimit(1)
                if chip.note != nil {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(c.tpi)
                }
            }
            .foregroundStyle(on ? c.tbi : c.on2)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Capsule().fill(on ? c.tb : Color.clear))
            .overlay(Capsule().strokeBorder(on ? Color.clear : c.ol, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(MacActionStyle(radius: 100))
        .disabled(!chip.enabled)
        .opacity(chip.enabled && isEnabled ? 1 : 0.45)
        .help(chip.note ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: L10n.text("settings.chip.label", fallback: "%1$@, %2$@"), chip.name, feature))
        .modifier(OptionalHint(text: chip.note))
        .switchAccessibility(isOn: on)
    }
}

/// Chips in rows, right-aligned; a row wraps when the next chip does not fit.
struct TrailingWrap: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: min(proposal.width ?? used, max(used, 0)), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.maxX - row.width
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var items: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.items.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row(y: row.y + row.height + lineSpacing)
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Chips for each per-device choice

/// The chips each feature card draws. They read and write exactly what the per-device switches on the old Devices
/// page did (DeviceChipsTests).
enum DeviceChoices {
    /// A feature every device gets unless turned off for it (Clipboard, Files, Notifications...).
    static func feature(_ feature: ContinoidFeature, _ model: SettingsModel, _ actions: SettingsActions) -> [DeviceChoiceChip] {
        model.trustedDevices.map { device in
            let remote = model.phoneFeatures[device.id] ?? (model.connectedDeviceID == device.id ? model.remoteFeatures : [:])
            let on = model.isEnabled(feature, for: device.id)
            return DeviceChoiceChip(id: device.id, name: device.name, isOn: on,
                              enabled: model.globalFeatures[feature] != false, anchor: feature.title,
                              note: on && !feature.incomingAlert && remote[feature] == false ? String(format: L10n.text("permission.offRemote", fallback: "Off on %@"), device.name) : nil,
                              set: { actions.setForDevice(device.id, feature, $0) })
        }
    }

    /// Automatic clipboard for each device (Clipboard > More options).
    static func autoClipboard(_ model: SettingsModel, _ actions: SettingsActions) -> [DeviceChoiceChip] {
        model.trustedDevices.map { device in
            DeviceChoiceChip(id: device.id, name: device.name, isOn: model.isAutoClipboardEnabled(for: device.id),
                       enabled: model.autoClipboard && model.isEnabled(.clipboard, for: device.id),
                       anchor: L10n.text("settings.autoClipboard", fallback: "Automatic clipboard"),
                       set: { actions.setAutoClipboardForDevice(device.id, $0) })
        }
    }

    /// Remote control: granted to each device on its own, off by default.
    static func remoteControl(_ model: SettingsModel, _ actions: SettingsActions) -> [DeviceChoiceChip] {
        model.trustedDevices.map { device in
            let granted = model.remoteGrant(for: device.id)
            var note: String?
            if granted, model.globalFeatures[.remoteInput] == true, model.phoneFeatures[device.id]?[.remoteInput] == false {
                note = String(format: L10n.text("remote.grant.phoneOff", fallback: "Remote control is unavailable on %@. Update Continoid there."), device.name)
            }
            return DeviceChoiceChip(id: device.id, name: device.name, isOn: granted, anchor: L10n.text("remote.grant", fallback: "Allow remote control"),
                              note: note, set: { actions.setForDevice(device.id, .remoteInput, $0) })
        }
    }

    /// Mac actions: granted to each device on its own, off by default.
    static func macActions(_ model: SettingsModel, _ actions: SettingsActions) -> [DeviceChoiceChip] {
        model.trustedDevices.map { device in
            let granted = model.deviceFeatures[device.id]?[.macActions] == true
            var note: String?
            if granted, model.globalFeatures[.macActions] == true, model.phoneFeatures[device.id]?[.macActions] == false {
                note = String(format: L10n.text("actions.grant.phoneOff", fallback: "Mac actions are unavailable on %@. Update Continoid there."), device.name)
            }
            return DeviceChoiceChip(id: device.id, name: device.name, isOn: granted, anchor: L10n.text("actions.grant", fallback: "Allow Mac actions"),
                              note: note, set: { actions.setForDevice(device.id, .macActions, $0) })
        }
    }

    /// Call status and media quieting: each device on its own, never a server or agent.
    static func callQuiet(_ model: SettingsModel, _ actions: SettingsActions) -> [DeviceChoiceChip] {
        model.trustedDevices.map { device in
            DeviceChoiceChip(id: device.id, name: device.name,
                       isOn: model.globalFeatures[.callQuiet] == true && model.deviceFeatures[device.id]?[.callQuiet] == true,
                       enabled: model.globalFeatures[.callQuiet] == true && !model.restrictedDevices.contains(device.id),
                       anchor: L10n.text("callMedia.grant", fallback: "Allow call status and media quieting"),
                       set: { actions.setForDevice(device.id, .callQuiet, $0) })
        }
    }

    /// Settings sync with each device.
    static func settingsSync(_ model: SettingsModel, _ actions: SettingsActions) -> [DeviceChoiceChip] {
        model.trustedDevices.map { device in
            let on = model.isSettingsSyncEnabled(for: device.id)
            return DeviceChoiceChip(id: device.id, name: device.name, isOn: on, enabled: model.settingsSyncEnabled,
                              anchor: L10n.text("settings.sync.device", fallback: "Sync settings with this device"),
                              note: on && model.phoneSettingsSync[device.id] == false
                                  ? String(format: L10n.text("permission.offRemote", fallback: "Off on %@"), device.name) : nil,
                              set: { actions.setSettingsSyncForDevice(device.id, $0) })
        }
    }
}
