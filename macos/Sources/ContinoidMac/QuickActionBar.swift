import SwiftUI

struct QuickActionBar: View {
    let model: PanelModel
    let actions: PanelActions
    let shortcuts: PanelShortcuts
    let glance: PhoneGlanceTab?
    let toggleGlance: (PhoneGlanceTab) -> Void
    let edit: () -> Void
    @ObservedObject private var tray = TrayStore.shared

    var body: some View {
        let commands = PanelCommands(model: model, actions: actions, trayCount: tray.items.count,
                                     glance: glance, toggleGlance: toggleGlance)
        let pinned = shortcuts.pinned.filter { $0.isVisible(in: model) }
        let groups = shortcuts.moreGroups(in: model)
        let inline = pinned.count == 1 && groups.isEmpty
        VStack(spacing: 6) {
            let grid = ShortcutGrid(pinned: pinned, commands: commands)
            if pinned.count > 8 {
                BoundedScroll { grid }.frame(height: 156)
            } else if !pinned.isEmpty && !inline {
                grid
            }
            HStack {
                if inline, let shortcut = pinned.first {
                    ShortcutButton(shortcut: shortcut, item: commands.item(shortcut),
                                   count: commands.badge(shortcut, pinned: pinned), inline: true)
                }
                if !groups.isEmpty {
                    PopUpMenuButton(items: {
                        commands.moreMenu(groups)
                    }) {
                        HStack(spacing: 5) {
                            Text(L10n.text("shortcuts.more", fallback: "More Actions"))
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 25)
                        .contentShape(Rectangle())
                    }
                }
                Spacer(minLength: 4)
                Button(action: edit) {
                    Text(L10n.text("shortcuts.edit", fallback: "Edit"))
                        .padding(.horizontal, 7)
                        .frame(height: 25)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MacActionStyle())
                .foregroundStyle(.tint)
                .accessibilityLabel(L10n.text("shortcuts.edit.title", fallback: "Edit Quick Actions"))
            }
            .font(.system(size: 12))
            .padding(.vertical, 6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("settings.quickActions", fallback: "Quick actions"))
    }
}

private struct ShortcutGrid: View {
    let pinned: [PanelShortcut]
    let commands: PanelCommands
    var editing: Binding<PanelShortcuts>?

    @StateObject private var drag = ShortcutReorder()

    var body: some View {
        let columns = (5...6).contains(pinned.count) ? 3 : min(pinned.count, 4)
        if columns > 0 {
            VStack(spacing: 10) {
                ForEach(0..<((pinned.count + columns - 1) / columns), id: \.self) { row in
                    let pins = pinned.dropFirst(row * columns).prefix(columns)
                    ShortcutRow(columns: columns) {
                        ForEach(pins, id: \.self) { shortcut in
                            let item = commands.item(shortcut)
                            let count = commands.badge(shortcut, pinned: pinned)
                            if let editing {
                                EditableShortcut(shortcut: shortcut, item: item, count: count, shortcuts: editing, drag: drag)
                                    .zIndex(drag.preview?.source == shortcut ? 1 : 0)
                            } else {
                                ShortcutButton(shortcut: shortcut, item: item, count: count)
                            }
                        }
                    }
                    .zIndex(drag.preview.map { pins.contains($0.source) } == true ? 1 : 0)
                }
            }
            .padding(.top, 5)
            .onDisappear { drag.preview = nil }
        }
    }
}

/// Keep the same centre-to-centre distance in every row, including the shorter last row.
private struct ShortcutRow: Layout {
    let columns: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = min(proposal.width ?? .infinity, StreamPanelView.width - 24)
        let cell = ProposedViewSize(width: width / CGFloat(columns), height: nil)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(cell).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let pitch = bounds.width / CGFloat(columns)
        let start = bounds.midX - pitch * CGFloat(subviews.count - 1) / 2
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: start + pitch * CGFloat(index), y: bounds.minY), anchor: .top,
                       proposal: ProposedViewSize(width: pitch, height: nil))
        }
    }
}

private extension PanelCommands {
    func badge(_ shortcut: PanelShortcut, pinned: [PanelShortcut]) -> Int {
        switch shortcut {
        case .messages: model.messagesUnread ?? 0
        case .tray: trayCount
        case .files: pinned.contains(.tray) ? 0 : trayCount
        default: 0
        }
    }
}

private struct ShortcutButton: View {
    let shortcut: PanelShortcut
    let item: PopUpMenuItem
    let count: Int
    var inline = false
    var editMenu: (() -> [PopUpMenuItem])?
    @State private var anchor = MenuAnchor()
    @State private var hovering = false
    @Environment(\.snapshotRendering) private var snapshot

    private var title: String {
        switch shortcut {
        case .files, .messages, .tray, .send, .browse, .transfers: shortcut.title
        default: item.title
        }
    }

    private var badgeDescription: String {
        if count == 0 { return "" }
        if shortcut == .messages { return String(format: L10n.text("sms.unreadCount", fallback: "%d unread"), count) }
        return String(format: L10n.text("panel.trayCount", fallback: "Tray · %d"), count)
    }

    var body: some View {
        let enabled = editMenu != nil || item.enabled
        Button {
            if let editMenu { PopUpMenuPresenter.show(editMenu(), from: anchor.view) }
            else if let submenu = item.submenu { PopUpMenuPresenter.show(submenu, from: anchor.view) }
            else { item.action() }
        } label: {
            if inline {
                HStack(spacing: 6) {
                    Image(systemName: item.symbol ?? shortcut.symbol)
                    Text(title)
                    if item.submenu != nil {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    badge
                }
                .padding(.horizontal, 7)
                .frame(height: 28)
                .contentShape(Rectangle())
            } else {
                verticalLabel
            }
        }
        .buttonStyle(ShortcutStyle(inline: inline, showsPointer: editMenu == nil, hovering: hovering && enabled))
        .onHover { hovering = $0 }
        .background {
            if !snapshot && (editMenu != nil || item.submenu != nil) { MenuAnchorView(anchor: anchor) }
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .help(editMenu == nil ? item.help ?? item.title : reorderHint)
        .accessibilityLabel(title)
        .accessibilityHint(editMenu == nil ? item.help ?? "" : reorderHint)
        .accessibilityValue(badgeDescription)
        .accessibilityAddTraits(item.checked ? .isSelected : [])
    }

    private var reorderHint: String {
        L10n.text("shortcuts.reorder", fallback: "Drag to reorder or click for options")
    }

    @ViewBuilder private var badge: some View {
        if count > 0 {
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 17, minHeight: 17)
                .background(.red, in: Capsule())
                .fixedSize()
        }
    }

    private var verticalLabel: some View {
        VStack(spacing: 6) {
            ShortcutIcon(symbol: item.symbol ?? shortcut.symbol, checked: item.checked)
                .overlay(alignment: .topTrailing) { badge.offset(x: 8, y: -3) }
            HStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if item.submenu != nil {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// The whole tile is clickable. Only its circle changes appearance, keeping the badge and caption stationary.
private struct ShortcutStyle: ButtonStyle {
    let inline: Bool
    let showsPointer: Bool
    let hovering: Bool

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if inline {
            MacActionStyle(showsPointer: showsPointer).makeBody(configuration: configuration)
        } else {
            configuration.label
                .environment(\.shortcutFeedback, configuration.isPressed ? .pressed : hovering ? .hovered : .idle)
                .macClickPointer(showsPointer)
        }
    }
}

enum ShortcutFeedback: EnvironmentKey {
    case idle, hovered, pressed
    static let defaultValue = Self.idle
}

extension EnvironmentValues {
    var shortcutFeedback: ShortcutFeedback {
        get { self[ShortcutFeedback.self] }
        set { self[ShortcutFeedback.self] = newValue }
    }
}

struct ShortcutIcon: View {
    let symbol: String
    let checked: Bool
    @Environment(\.shortcutFeedback) private var feedback
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.brand) private var c

    var body: some View {
        let active = feedback != .idle
        let pressed = feedback == .pressed
        let still = reduce || reduceMotion
        let highlight = checked ? Color.white : Color.primary
        let image = Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(highlight)
            .frame(width: 44, height: 44)
        Group {
            if #available(macOS 26, *), !snapshot, !opaque {
                image.glassEffect(.regular.tint(checked ? .accentColor : nil), in: Circle())
            } else {
                image.background(Circle().fill(checked ? Color.accentColor : c.s1))
                    .overlay(Circle().strokeBorder(c.olv, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
            }
        }
        .overlay {
            if active {
                Circle()
                    .fill(pressed ? Color.black.opacity(0.20) : highlight.opacity(0.13))
                    .overlay(Circle().strokeBorder(highlight.opacity(contrast == .increased ? 0.75 : 0.32), lineWidth: 1))
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(still ? 1 : pressed ? 0.94 : active ? 1.05 : 1)
        .animation(still || pressed ? nil : .easeOut(duration: 0.12), value: feedback)
    }
}

/// The editor is inside a scroll view in a non-activating panel. Track the press locally:
/// a click opens the menu, a drag moves the pin. No pasteboard or file drag session is involved.
@MainActor
final class ShortcutReorder: ObservableObject {
    struct Preview {
        let source: PanelShortcut
        let target: PanelShortcut?
        let offset: CGSize
    }
    @Published var preview: Preview?
    let cells = NSHashTable<ShortcutMouseView>.weakObjects()
}

final class ShortcutMouseView: NSView {
    var shortcut: PanelShortcut?
    weak var drag: ShortcutReorder?
    var click: ((NSView) -> Void)?
    var move: ((PanelShortcut) -> Void)?
    private var start: CGPoint?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        registerVisibleCursor(.openHand)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        drag?.preview = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let shortcut, let start else { return }
        let point = event.locationInWindow
        let local = convert(point, from: nil)
        let offset = CGSize(width: local.x - start.x, height: local.y - start.y)
        guard drag.preview != nil || hypot(offset.width, offset.height) >= 4 else { return }
        let target = destination(at: point)
        drag.preview = .init(source: shortcut, target: target, offset: offset)
        NSCursor.closedHand.set()
    }

    private func destination(at point: CGPoint) -> PanelShortcut? {
        drag?.cells.allObjects.first { cell in
            guard cell !== self, cell.window === window else { return false }
            // SwiftUI hosts can report the whole scroll viewport as each cell's visibleRect.
            let local = cell.convert(point, from: nil)
            return cell.visibleRect.contains(local) && cell.bounds.insetBy(dx: 0, dy: -5).contains(local)
        }?.shortcut
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        if drag?.preview != nil {
            drag?.preview = nil
            window?.invalidateCursorRects(for: self)
            if let target = destination(at: event.locationInWindow) { move?(target) }
        } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
            click?(self)
        }
    }
}

private struct ShortcutPointer: NSViewRepresentable {
    let shortcut: PanelShortcut
    let drag: ShortcutReorder
    let click: (NSView) -> Void
    let move: (PanelShortcut) -> Void

    func makeNSView(context: Context) -> ShortcutMouseView {
        let view = ShortcutMouseView()
        view.setAccessibilityElement(false)
        return view
    }

    static func dismantleNSView(_ view: ShortcutMouseView, coordinator: ()) {
        view.drag?.cells.remove(view)
    }

    func updateNSView(_ view: ShortcutMouseView, context: Context) {
        if view.drag !== drag {
            view.drag?.cells.remove(view)
            view.drag = drag
            drag.cells.add(view)
        }
        view.shortcut = shortcut
        view.click = click
        view.move = move
    }
}

private struct EditableShortcut: View {
    let shortcut: PanelShortcut
    let item: PopUpMenuItem
    let count: Int
    @Binding var shortcuts: PanelShortcuts
    @ObservedObject var drag: ShortcutReorder
    @Environment(\.snapshotRendering) private var snapshot

    private var unpin: String { String(format: L10n.text("shortcuts.unpin", fallback: "Unpin %@"), shortcut.title) }

    var body: some View {
        let moving = drag.preview?.source == shortcut
        let targeted = drag.preview?.target == shortcut
        ShortcutButton(shortcut: shortcut, item: item, count: count, editMenu: menu)
            .opacity(moving ? 0.65 : 1)
            .offset(moving ? drag.preview?.offset ?? .zero : .zero)
            .overlay {
                if !snapshot {
                    ShortcutPointer(shortcut: shortcut, drag: drag,
                                    click: { PopUpMenuPresenter.show(menu(), from: $0) },
                                    move: { _ = shortcuts.move(shortcut, to: $0) })
                }
            }
            .overlay(alignment: .top) {
                Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                    .frame(width: 44, height: 44)
                    .opacity(targeted ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                Button { shortcuts.toggle(shortcut) } label: {
                    Image(systemName: "minus.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                        .font(.system(size: 16))
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(MacActionStyle(radius: 100))
                .accessibilityLabel(unpin)
                .help(unpin)
                .offset(x: -18, y: -8)
                .opacity(moving ? 0 : 1)
            }
    }

    private func menu() -> [PopUpMenuItem] {
        [
            PopUpMenuItem(title: L10n.text("shortcuts.earlier", fallback: "Move Earlier"),
                          enabled: shortcuts.pinned.first != shortcut, symbol: "arrow.left") { shortcuts.move(shortcut, by: -1) },
            PopUpMenuItem(title: L10n.text("shortcuts.later", fallback: "Move Later"),
                          enabled: shortcuts.pinned.last != shortcut, symbol: "arrow.right") { shortcuts.move(shortcut, by: 1) },
            .separator,
            PopUpMenuItem(title: unpin, symbol: "minus.circle") { shortcuts.toggle(shortcut) },
        ]
    }
}

struct PanelShortcutEditor: View {
    let model: PanelModel
    @ObservedObject private var tray = TrayStore.shared
    @Binding var shortcuts: PanelShortcuts
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.text("shortcuts.edit.title", fallback: "Edit Quick Actions"))
                .font(.headline)
                .padding(.horizontal, 18)
                .frame(height: 44)
            Divider()
            BoundedScroll {
                VStack(alignment: .leading, spacing: 0) {
                    if !shortcuts.pinned.isEmpty {
                        HStack {
                            heading(L10n.text("shortcuts.pinned", fallback: "Pinned"))
                            Spacer()
                            if shortcuts.pinned.count > 1 {
                                Text(L10n.text("shortcuts.drag", fallback: "Drag to reorder"))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                                    .padding(.trailing, 8)
                            }
                        }
                        .padding(.top, 12)
                        .padding(.bottom, 7)
                        let commands = PanelCommands(model: model, actions: PanelActions(), trayCount: tray.items.count,
                                                     glance: nil, toggleGlance: { _ in })
                        ShortcutGrid(pinned: shortcuts.pinned, commands: commands, editing: $shortcuts)
                            .padding(.horizontal, 2)
                        Divider().padding(.top, 14)
                    }
                    section(L10n.text("shortcuts.more", fallback: "More Actions"),
                            PanelShortcut.groups.flatMap { $0 }.filter { !shortcuts.pinned.contains($0) })
                    section(L10n.text("shortcuts.fileActions", fallback: "Shortcuts from Files"),
                            PanelShortcut.fileActions.filter { !shortcuts.pinned.contains($0) })
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .frame(height: 399)
            Divider()
            HStack {
                Button(L10n.text("shortcuts.restore", fallback: "Restore Defaults")) { shortcuts = PanelShortcuts() }
                    .modifier(PanelDialogButton(prominent: false))
                    .disabled(shortcuts == PanelShortcuts())
                Spacer()
                Button(L10n.text("action.done", fallback: "Done"), action: done)
                    .modifier(PanelDialogButton(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.regular)
            .padding(.horizontal, 16)
            .frame(height: 48)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 8).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func section(_ title: String, _ choices: [PanelShortcut]) -> some View {
        if !choices.isEmpty {
            heading(title).padding(.top, 12).padding(.bottom, 5)
            ForEach(choices, id: \.self) { shortcut in
                let label = String(format: L10n.text("shortcuts.pin", fallback: "Pin %@"), shortcut.title)
                Button { shortcuts.toggle(shortcut) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14)).foregroundStyle(.green)
                        Image(systemName: shortcut.symbol).frame(width: 18)
                        Text(shortcut.title).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 30)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MacActionStyle())
                .accessibilityLabel(label)
                .help(label)
            }
            Divider().padding(.top, 6)
        }
    }
}

/// AppKit-backed push buttons cannot be captured by SwiftUI's ImageRenderer.
struct PanelDialogButton: ViewModifier {
    let prominent: Bool
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.isEnabled) private var enabled
    @Environment(\.brand) private var c

    func body(content: Content) -> some View {
        if snapshot {
            content.buttonStyle(.plain)
                .foregroundStyle(prominent && enabled ? Color.white : .primary)
                .padding(.horizontal, 14)
                .frame(height: 26)
                .background(prominent && enabled ? Color.accentColor : c.s3, in: Capsule())
                .opacity(enabled ? 1 : 0.5)
        } else if prominent {
            content.buttonStyle(.borderedProminent).macClickPointer()
        } else {
            content.buttonStyle(.bordered).macClickPointer()
        }
    }
}
