import AppKit
import Combine
import SwiftUI

// The Tray window (Files 2.0): a small floating shelf. Drop files, folders, images, text and links on it,
// see them with thumbnails and a total size, remove what you do not want, pick the device and the
// optimisation chip, then Send. Only accepted items leave the Tray.

struct TrayViewState {
    var items: [TrayItem] = []
    var targets: [SendTarget] = []
    var targetID: String?
    var optimization: SendOptimization?
    var defaults = SendOptimization.default
    var saving: Double?
    var banner: String?
    var bannerAction: String?
    var preparing = false
    var dropTargeted = false
    var status: String?
    var freeSpace: FreeSpaceGate = .send

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    var canSend: Bool { targets.contains { $0.id == targetID } && !items.isEmpty && !freeSpace.refuses && !preparing }
    /// Bytes that land as files on the phone (text and links go to the clipboard), optimised when known.
    var neededBytes: Int64 {
        SendSizing.needed(original: items.filter { $0.kind != .text && $0.kind != .link }.reduce(0) { $0 + $1.size },
                          saving: optimization?.isOriginal == true ? nil : saving)
    }
}

struct TrayActions {
    var remove: (String) -> Void = { _ in }
    var selectTarget: (String) -> Void = { _ in }
    var send: () -> Void = {}
    var undo: () -> Void = {}
    var clear: () -> Void = {}
    var addFiles: () -> Void = {}
    var changeOptimization: (SendOptimization) -> Void = { _ in }
}

struct TrayView: View {
    let state: TrayViewState
    let actions: TrayActions
    var thumbnail: ((TrayItem) -> NSImage?)?
    var url: ((TrayItem) -> URL?)?
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.snapshotRendering) private var snapshot

    static let windowTitle = L10n.text("tray.title", fallback: "Tray")
    static let windowStyle: NSWindow.StyleMask = [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel]
    static let width: CGFloat = 340
    static let addFilesTitle = L10n.text("tray.addFiles", fallback: "Add files…")
    static let clearTitle = L10n.text("tray.clear", fallback: "Clear")

    var body: some View {
        VStack(spacing: 0) {
            if snapshot {
                HStack {
                    Text(Self.windowTitle).font(.headline)
                    Spacer()
                    if !state.items.isEmpty { clear }
                    addFiles
                }
                .padding(12)
            }
            if state.items.isEmpty {
                empty
            } else {
                BoundedScroll {
                    VStack(spacing: 4) {
                        ForEach(state.items) { item in
                            TrayRow(item: item, thumbnail: thumbnail?(item), url: url?(item)) { actions.remove(item.id) }
                                .disabled(state.preparing)
                        }
                    }
                    .padding(8)
                }
                .clipped()
            }
            if let banner = state.banner {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(c.tgi)
                    Text(banner)
                        .font(BrandFont.body(12, .medium))
                        .foregroundStyle(c.on)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let action = state.bannerAction {
                        Button(action, action: actions.undo)
                            .buttonStyle(PillButtonStyle(kind: .tonal, height: 24))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(c.tg.opacity(0.6))
                .transition(.opacity)
            }
            footer
        }
        .frame(minWidth: Self.width, maxWidth: .infinity)
        .frame(maxHeight: .infinity)
        .fileWindowAppearance()
        .navigationTitle(Self.windowTitle)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(c.pri, lineWidth: 2)
                .opacity(state.dropTargeted ? 1 : 0)
                .padding(3)
                .allowsHitTesting(false)
        )
        .animation(BrandMotion.animation(BrandMotion.fade, reduce: reduce), value: state.banner)
    }

    private var addFiles: some View {
        Button(action: actions.addFiles) {
            Label(Self.addFilesTitle, systemImage: "plus")
                .labelStyle(.iconOnly)
        }
        .help(Self.addFilesTitle)
    }

    private var clear: some View {
        Button(action: actions.clear) {
            Label(Self.clearTitle, systemImage: "trash")
        }
        .disabled(state.preparing)
        .help(Self.clearTitle)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(L10n.text("tray.empty", fallback: "Drop files, folders, images, text or links here."))
                .font(BrandFont.body(12))
                .foregroundStyle(c.on2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if !state.targets.isEmpty || !state.items.isEmpty {
                HStack(spacing: 6) {
                    if !state.targets.isEmpty {
                        SendDestination(targets: state.targets, selectedID: state.targetID, select: actions.selectTarget)
                            .menuStyle(.borderlessButton)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .macGlassCapsule(material: .thinMaterial)
                        Spacer(minLength: 0)
                    }
                    if !state.items.isEmpty {
                        Text(sendItemSummary(count: state.items.count, bytes: state.totalBytes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            if let status = state.status ?? state.freeSpace.message {
                Text(status).font(.callout).foregroundStyle(c.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let options = state.optimization {
                    OptimizationChipButton(options: options, defaults: state.defaults, saving: state.saving, change: actions.changeOptimization)
                }
                Spacer(minLength: 0)
                Button(action: actions.send) {
                    Label(L10n.text("sendsheet.send", fallback: "Send"), systemImage: "paperplane.fill")
                    .foregroundStyle(state.canSend ? c.onpri : c.on2)
                }
                .buttonStyle(PillButtonStyle(kind: .gradient, height: 34))
                .disabled(!state.canSend)
            }
        }
        .padding(14)
    }
}

private struct TrayRow: View {
    let item: TrayItem
    let thumbnail: NSImage?
    let url: URL?
    let remove: () -> Void
    @State private var loaded: NSImage?
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        HStack(spacing: 10) {
            preview
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(BrandFont.body(12, .medium))
                    .foregroundStyle(c.on)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(BrandFont.body(10))
                    .foregroundStyle(c.on2)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(c.on2)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(c.s3))
            }
            .buttonStyle(MacActionStyle(radius: 100))
            .help(L10n.text("tray.remove", fallback: "Remove from the Tray"))
            .accessibilityLabel(L10n.text("tray.remove", fallback: "Remove from the Tray"))
        }
        .padding(.horizontal, 8)
        .frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(c.s2))
        .task(id: url) {
            guard !snapshot, thumbnail == nil, let url else { return }
            loaded = await SendThumbnails.shared.image(for: url, size: 72)
        }
    }

    @ViewBuilder private var preview: some View {
        if let picture = thumbnail ?? loaded {
            Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
        } else {
            IconTile(symbol: symbol, tint: item.kind == .link ? .blue : (item.kind == .text ? .green : .neutral), size: 36, corner: 8)
        }
    }

    private var symbol: String {
        switch item.kind {
        case .file, .data: "doc"
        case .folder: "folder.fill"
        case .text: "text.alignleft"
        case .link: "link"
        }
    }

    private var detail: String {
        switch item.kind {
        case .file, .data: ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
        case .folder: String(format: L10n.text("tray.folder", fallback: "Folder, %@"), ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
        case .text: L10n.text("tray.text", fallback: "Text, sent to the clipboard")
        case .link: item.text ?? ""
        }
    }
}

// MARK: - Live model and window

@MainActor
final class TrayModel: ObservableObject {
    @Published var state = TrayViewState()
    let store: TrayStore
    private let pairing: PairingCoordinator
    private let preferences = SendPreferences.shared
    private var subscriptions: [AnyCancellable] = []
    private var undoItems: [TrayItem] = []
    private var queuedSends: [String: SendHandle] = [:]
    private let estimator = SendEstimator()
    private var override: SendOptimization?
    private var bannerWork: DispatchWorkItem?

    init(pairing: PairingCoordinator, store: TrayStore? = nil) {
        self.pairing = pairing
        let store = store ?? .shared
        self.store = store
        store.$items.sink { [weak self] items in
            self?.state.items = items
            DispatchQueue.main.async { self?.refreshOptimization() }
        }.store(in: &subscriptions)
        estimator.$saving.sink { [weak self] value in
            self?.state.saving = value
            DispatchQueue.main.async { self?.refreshFreeSpace() }
        }.store(in: &subscriptions)
        preferences.$optimization.sink { [weak self] _ in DispatchQueue.main.async { self?.refreshOptimization() } }.store(in: &subscriptions)
        pairing.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshTargets() }
        }.store(in: &subscriptions)
        refreshTargets()
    }

    private func refreshOptimization() {
        state.defaults = preferences.optimization
        let options = override ?? preferences.optimization
        state.optimization = options
        estimator.update(urls: store.items.filter { $0.kind != .text && $0.kind != .link }.compactMap { store.url(for: $0) }, options: options)
        refreshFreeSpace()
    }

    private func refreshFreeSpace() {
        guard let target = state.targetID, state.targets.contains(where: { $0.id == target }) else {
            state.freeSpace = .send
            return
        }
        let gate = pairing.freeSpaceGate(needed: state.neededBytes, deviceID: target)
        if gate != state.freeSpace { state.freeSpace = gate }
    }

    /// The window opened: ask the phone for fresh numbers.
    func opened() {
        if let target = state.targetID { pairing.refreshPhoneFreeSpace(target) }
        refreshFreeSpace()
    }

    private func refreshTargets() {
        let targets = sendTargets(pairing)
        state.targets = targets
        if state.targetID == nil {
            state.targetID = preferences.defaultDevice(connected: targets.map(\.id), selected: pairing.selectedDeviceID)
            if let target = state.targetID { pairing.refreshPhoneFreeSpace(target) }
        }
        refreshFreeSpace()
    }

    var actions: TrayActions {
        var actions = TrayActions()
        actions.remove = { [weak self] id in self?.store.remove(id) }
        actions.selectTarget = { [weak self] id in
            guard let self else { return }
            state.targetID = id
            pairing.refreshPhoneFreeSpace(id)
            refreshFreeSpace()
        }
        actions.send = { [weak self] in self?.send() }
        actions.undo = { [weak self] in self?.undo() }
        actions.changeOptimization = { [weak self] options in
            self?.override = options
            self?.refreshOptimization()
        }
        actions.addFiles = { [weak self] in self?.addFiles() }
        actions.clear = { [weak self] in
            guard let self, !self.state.preparing else { return }
            self.showBanner(L10n.text("tray.cleared", fallback: "Tray cleared"), removed: self.store.clear())
        }
        return actions
    }

    func drop(_ payloads: [DropPayload]) {
        store.add(payloads)
        state.status = nil
    }

    func addFiles() {
        let panel = NSOpenPanel()
        panel.title = L10n.text("files.panel.title", fallback: "Send Files or Folders")
        panel.prompt = L10n.text("sendsheet.add", fallback: "Add")
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        drop([.files(panel.urls)])
    }

    private func send() {
        guard state.canSend, let target = state.targetID else { return }
        let items = store.items
        let name = state.targets.first { $0.id == target }?.name ?? ""
        let options = state.optimization
        state.preparing = true
        state.status = L10n.text("tray.preparing", fallback: "Preparing items…")
        Task {
            var accepted: [String: SendHandle] = [:]
            for item in items {
                guard let payload = store.sendable(item, forSending: true),
                      let handle = SendDispatcher.send([payload], to: target, pairing: pairing, optimization: options) else { continue }
                let queued = await withCheckedContinuation { continuation in
                    handle.whenQueued { continuation.resume(returning: $0) }
                }
                if queued { accepted[item.id] = handle }
            }
            finishSend(accepted, total: items.count, target: target, name: name)
        }
    }

    private func finishSend(_ accepted: [String: SendHandle], total: Int, target: String, name: String) {
        state.preparing = false
        if accepted.count < total {
            state.status = L10n.text("tray.itemsKept", fallback: "Some items could not be queued and are still in the Tray.")
        } else {
            state.status = nil
        }
        guard !accepted.isEmpty else { return }
        preferences.rememberDevice(target)
        let removed = store.take(Set(accepted.keys))
        override = nil
        showBanner(L10n.plural("tray.queued", fallback: "%1$d items queued for %2$@", accepted.count, name), removed: removed,
                   sends: accepted.filter { $0.value.canCancelFiles })
    }

    private func showBanner(_ text: String, removed: [TrayItem], sends: [String: SendHandle]? = nil) {
        undoItems = removed
        queuedSends = sends ?? [:]
        state.banner = text
        state.bannerAction = sends == nil
            ? L10n.text("drop.toast.undo", fallback: "Undo")
            : (queuedSends.isEmpty ? nil : L10n.text("tray.cancelQueued", fallback: "Cancel queued files"))
        bannerWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismissBanner() }
        bannerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func dismissBanner() {
        state.banner = nil
        state.bannerAction = nil
        undoItems = []
        queuedSends = [:]
        store.purge()
    }

    private func undo() {
        bannerWork?.cancel()
        let restored = undoItems.filter { item in
            if let send = queuedSends[item.id] { return send.cancel(in: pairing) }
            return queuedSends.isEmpty
        }
        store.restore(restored)
        if restored.isEmpty, !queuedSends.isEmpty {
            state.status = L10n.text("tray.cancelTooLate", fallback: "These files are no longer queued or sending.")
        }
        dismissBanner()
    }

}

@MainActor
enum TrayController {
    private static var window: TrayWindowController?

    static func show(pairing: PairingCoordinator, chooseFiles: Bool = false) {
        let controller = window ?? TrayWindowController(pairing: pairing)
        window = controller
        controller.show()
        if chooseFiles { DispatchQueue.main.async { controller.addFiles() } }
    }
}

@MainActor
final class TrayToolbar: NSObject, NSToolbarDelegate {
    private static let addFilesID = NSToolbarItem.Identifier("TrayAddFiles")
    private static let clearID = NSToolbarItem.Identifier("TrayClear")
    private let toolbar = NSToolbar(identifier: "ContinoidTray")
    private let actions: TrayActions
    private var hasItems = false
    private var isPreparing = false

    init(window: NSWindow, actions: TrayActions) {
        self.actions = actions
        super.init()
        // At the Tray's minimum width macOS 26 can overflow both SwiftUI primary
        // actions together. Use the system's compact image items in the native toolbar.
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        window.toolbar = toolbar
    }

    func update(_ state: TrayViewState) {
        hasItems = !state.items.isEmpty
        isPreparing = state.preparing
        let clearIndex = toolbar.items.firstIndex { $0.itemIdentifier == Self.clearID }
        if hasItems, clearIndex == nil {
            toolbar.insertItem(withItemIdentifier: Self.clearID, at: 0)
        } else if !hasItems, let clearIndex {
            toolbar.removeItem(at: clearIndex)
        }
        toolbar.items.first { $0.itemIdentifier == Self.clearID }?.isEnabled = !isPreparing
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.addFilesID] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.clearID, Self.addFilesID] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        guard id == Self.clearID || id == Self.addFilesID else { return nil }
        let isClear = id == Self.clearID
        let title = isClear ? TrayView.clearTitle : TrayView.addFilesTitle
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = title
        item.toolTip = title
        item.image = NSImage(systemSymbolName: isClear ? "trash" : "plus", accessibilityDescription: title)
        item.target = self
        item.action = isClear ? #selector(clear) : #selector(addFiles)
        item.autovalidates = false
        item.isEnabled = !isClear || !isPreparing
        return item
    }

    @objc private func addFiles() { actions.addFiles() }
    @objc private func clear() {
        guard hasItems, !isPreparing else { return }
        actions.clear()
    }
}

@MainActor
final class TrayWindowController: NSWindowController {
    private let model: TrayModel
    private let trayToolbar: TrayToolbar
    private var toolbarState: AnyCancellable?

    func addFiles() { model.addFiles() }

    init(pairing: PairingCoordinator) {
        model = TrayModel(pairing: pairing)
        let hosting = NSHostingController(rootView: TrayRoot(model: model))
        let panel = ContinoidWindows.makeWindow(StatusPanel.self, content: hosting, title: TrayView.windowTitle,
                                                 size: NSSize(width: TrayView.width, height: 420),
                                                 styleMask: TrayView.windowStyle, unifiedToolbar: true)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior.insert(.canJoinAllSpaces)
        // Ordered in and out at once, as the other Continoid panels: no AppKit ordering animation to wait on.
        panel.animationBehavior = .none
        panel.contentMinSize = NSSize(width: TrayView.width, height: 300)
        panel.setFrameAutosaveName("ContinoidTray")
        let toolbar = TrayToolbar(window: panel, actions: model.actions)
        trayToolbar = toolbar
        super.init(window: panel)
        toolbarState = model.$state.sink { [weak toolbar] state in toolbar?.update(state) }
        if panel.frame.origin == .zero, let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - TrayView.width - 24, y: screen.visibleFrame.maxY - 460))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        model.opened()
        showWindow(nil)
        window?.orderFrontRegardless()
        window?.makeKey()
    }
}

private struct TrayRoot: View {
    @ObservedObject var model: TrayModel

    var body: some View {
        BrandRoot(reduceMotion: UserDefaults.standard.bool(forKey: "settings.reduceMotion")) {
            TrayView(state: model.state, actions: model.actions, url: { model.store.url(for: $0) })
                .onDrop(of: [.fileURL, .url, .image, .utf8PlainText],
                        isTargeted: Binding(get: { model.state.dropTargeted }, set: { model.state.dropTargeted = $0 })) { providers in
                    DropPayload.load(providers) { payloads in model.drop(payloads) }
                    return true
                }
        }
    }
}
