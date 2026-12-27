import AppKit
import Combine
import Contacts
import SwiftUI

// Share and Services (Files 2.0 quick win): three ways to send to the phone from other apps, all ending in
// the same small "Send to" chooser (device tiles, Tray, optimisation chip, free space), then the usual
// send path (SendDispatcher):
// - the Share extension (ShareExtension/, built and signed by build-app.sh) puts what was shared on the
//   private pasteboard `ShareHandoff.pasteboardName` and opens `ShareHandoff.scheme://share`;
// - the Services menu item "Send to device with Continoid" (Info.plist NSServices, `sendToPhoneWithContinoid`);
// - an NSSharingService named Continoid for share pickers this app shows (`ContinoidSharing`).

enum ShareHandoff {
    /// Must match ShareExtension/ShareViewController.swift.
    static let pasteboardName = NSPasteboard.Name("com.continoid.app.share")
    static let scheme = "com.continoid.app.send"

    static func isHandoff(_ url: URL) -> Bool { url.scheme?.lowercased() == scheme && url.host == "share" }

    enum CallLinkAction: Equatable {
        case dial(number: String, contactName: String?)
        case lookup(query: String)
    }

    static func callAction(from url: URL) -> CallLinkAction? {
        guard url.scheme?.lowercased() == scheme, url.host == "call",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if let raw = components.queryItems?.first(where: { $0.name == "number" || $0.name == "phone" })?.value {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let number = normalizedPhoneNumber(trimmed) {
                return .dial(number: number, contactName: nil)
            }
            if !trimmed.isEmpty {
                return .lookup(query: trimmed)
            }
        }
        if let query = components.queryItems?.first(where: { $0.name == "name" || $0.name == "query" })?.value {
            let clean = cleanContinoidCallQuery(query)
            if !clean.isEmpty {
                if let number = normalizedPhoneNumber(clean) {
                    return .dial(number: number, contactName: nil)
                }
                return .lookup(query: clean)
            }
        }
        return .lookup(query: "")
    }

    static func cleanContinoidCallQuery(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"'`()[]"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = text.lowercased()
        for prefix in ["call ", "dial ", "phone "] where lowered.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return text
    }

    static func resolvedContact(in contacts: [MacContact], query: String) -> MacContact? {
        let clean = cleanContinoidCallQuery(query)
        guard !clean.isEmpty else { return nil }
        let matches = MacContactsStore.matching(contacts, query: clean, limit: 10)
        if matches.count == 1 { return matches[0] }
        let exact = matches.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(clean) == .orderedSame
        }
        if exact.count == 1 { return exact[0] }
        return nil
    }

    /// Resolves the per-share pasteboard carried in `url`, falling back to the legacy shared board.
    static func pasteboard(for url: URL) -> NSPasteboard {
        let prefix = "\(pasteboardName.rawValue)."
        if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "board" })?.value,
           value.hasPrefix(prefix) {
            let suffix = value.dropFirst(prefix.count)
            if !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) {
                return NSPasteboard(name: NSPasteboard.Name(value))
            }
        }
        return NSPasteboard(name: pasteboardName)
    }

    /// Reads and clears what the extension left. Empty when nothing is waiting.
    static func take(from pasteboard: NSPasteboard = NSPasteboard(name: pasteboardName)) -> [DropPayload] {
        let payloads = DropPayload.from(pasteboard: pasteboard)
        pasteboard.clearContents()
        return payloads
    }

    /// Reads, clears and releases a per-share pasteboard identified by `url`.
    static func take(for url: URL) -> [DropPayload] {
        let board = pasteboard(for: url)
        let payloads = take(from: board)
        if board.name != pasteboardName { board.releaseGlobally() }
        return payloads
    }
}

/// The app delegate: tel: links go to the call router as before, the Share extension's hand-off to the
/// chooser. Wraps PhoneURLHandler so that file stays as it is.
@MainActor
final class ContinoidAppDelegate: NSObject, NSApplicationDelegate {
    private let phone = PhoneURLHandler()
    private var pendingShareURLs: [URL] = []
    private var onShareURL: ((URL) -> Void)?
    private var onContactCall: ((String, String?) -> Void)?
    private var onOpenCallsWindow: ((String) -> Void)?
    private var onDidFinishLaunching: (() -> Void)?
    private var onReopen: (() -> Void)?

    func configure(onCall: @escaping (String) -> Void) { phone.configure(onCall: onCall) }

    func configure(
        onContactCall: @escaping (String, String?) -> Void,
        onOpenCallsWindow: @escaping (String) -> Void
    ) {
        self.onContactCall = onContactCall
        self.onOpenCallsWindow = onOpenCallsWindow
    }

    /// Shares that arrived before the menu bar was ready are delivered once it is.
    func configure(onShare: @escaping () -> Void) {
        configure(onShareURL: { _ in onShare() })
    }

    func configure(onShareURL: @escaping (URL) -> Void) {
        self.onShareURL = onShareURL
        let queued = pendingShareURLs
        pendingShareURLs.removeAll()
        for url in queued { onShareURL(url) }
    }

    /// After launch (applying the menu-bar icon visibility), and reopening Continoid from Finder or Spotlight
    /// with no window visible.
    func configure(onDidFinishLaunching: @escaping () -> Void, onReopen: @escaping () -> Void) {
        self.onDidFinishLaunching = onDidFinishLaunching
        self.onReopen = onReopen
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let shares = urls.filter(ShareHandoff.isHandoff)
        let continoidCalls = urls.compactMap(ShareHandoff.callAction(from:))
        let others = urls.filter { !ShareHandoff.isHandoff($0) && ShareHandoff.callAction(from: $0) == nil }
        if !others.isEmpty { phone.application(application, open: others) }
        for action in continoidCalls { handleContinoidCall(action) }
        guard !shares.isEmpty else { return }
        if let onShareURL {
            for url in shares { onShareURL(url) }
        } else {
            pendingShareURLs.append(contentsOf: shares)
        }
    }

    private func handleContinoidCall(_ action: ShareHandoff.CallLinkAction) {
        switch action {
        case let .dial(number, contactName):
            onContactCall?(number, contactName)
        case let .lookup(query):
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                onOpenCallsWindow?("")
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let status = CNContactStore.authorizationStatus(for: .contacts)
                let allowed: Bool
                if status == .authorized {
                    allowed = true
                } else if status == .notDetermined {
                    allowed = await withCheckedContinuation { continuation in
                        CNContactStore().requestAccess(for: .contacts) { ok, _ in
                            continuation.resume(returning: ok)
                        }
                    }
                } else {
                    allowed = false
                }
                guard allowed else {
                    self.onOpenCallsWindow?(trimmed)
                    return
                }
                let contacts = await Task.detached(priority: .userInitiated) { MacContactsStore.readContacts() }.value
                if let contact = ShareHandoff.resolvedContact(in: contacts, query: trimmed) {
                    if contact.numbers.count == 1, let only = contact.numbers.first {
                        self.onContactCall?(only.address, contact.name)
                    } else if let chosen = self.chooseNumberToCall(for: contact) {
                        self.onContactCall?(chosen.address, contact.name)
                    }
                } else {
                    self.onOpenCallsWindow?(trimmed)
                }
            }
        }
    }

    static let maxAlertButtons = 4

    static func makeNumberChoiceAlert(for contact: MacContact) -> (alert: NSAlert, popup: NSPopUpButton?) {
        let numbers = contact.numbers
        let alert = NSAlert()
        alert.messageText = String(format: L10n.text("call.chooseNumber.title", fallback: "Which number for %@?"), contact.name)
        alert.informativeText = L10n.text("call.chooseNumber.detail", fallback: "Choose the number you want Continoid to call.")
        let titles = numbers.map { entry in
            [entry.label, entry.address].compactMap { $0 }.joined(separator: " \u{00B7} ")
        }
        let popup: NSPopUpButton?
        if numbers.count > maxAlertButtons {
            let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26), pullsDown: false)
            for title in titles {
                picker.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
            }
            picker.selectItem(at: 0)
            alert.accessoryView = picker
            alert.addButton(withTitle: L10n.text("calls.call", fallback: "Call"))
            popup = picker
        } else {
            for title in titles {
                alert.addButton(withTitle: title)
            }
            popup = nil
        }
        alert.addButton(withTitle: L10n.text("action.cancel", fallback: "Cancel"))
        return (alert, popup)
    }

    private func chooseNumberToCall(for contact: MacContact) -> MacContactNumber? {
        let numbers = contact.numbers
        guard numbers.count > 1 else { return numbers.first }
        let (alert, popup) = Self.makeNumberChoiceAlert(for: contact)
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if let popup {
            guard response == .alertFirstButtonReturn else { return nil }
            let index = popup.indexOfSelectedItem
            guard numbers.indices.contains(index) else { return nil }
            return numbers[index]
        }
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard numbers.indices.contains(index) else { return nil }
        return numbers[index]
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // New or changed Services entries show without logging out.
        NSUpdateDynamicServices()
        onDidFinishLaunching?()
    }

    /// Reopening the app (for example from Finder or Spotlight when the menu-bar icon is hidden) opens Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { onReopen?() }
        return true
    }
}

/// NSApp.servicesProvider: the existing "Call with Continoid" and the new "Send to device with Continoid".
/// AppKit calls services on the main thread.
@MainActor
final class ContinoidServiceProvider: NSObject {
    private let calls: CallServiceProvider
    private let onSend: ([DropPayload]) -> Void

    init(calls: CallServiceProvider, onSend: @escaping ([DropPayload]) -> Void) {
        self.calls = calls
        self.onSend = onSend
    }

    @objc func callWithContinoid(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        calls.callWithContinoid(pasteboard, userData: userData, error: error)
    }

    @objc func sendToPhoneWithContinoid(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let payloads = DropPayload.from(pasteboard: pasteboard)
        guard !payloads.isEmpty else {
            error.pointee = L10n.text("share.nothing", fallback: "There is nothing here Continoid can send.") as NSString
            return
        }
        DispatchQueue.main.async { self.onSend(payloads) }
    }
}

/// A share picker entry for this app's own pickers (none yet; the Phone files and History windows can
/// add it through `ContinoidSharing.pickerDelegate`).
@MainActor
enum ContinoidSharing {
    /// Adds Continoid first in a picker's list; `items` are the picker's items.
    final class PickerDelegate: NSObject, NSSharingServicePickerDelegate {
        private let items: [Any]
        private let present: ([DropPayload]) -> Void

        init(items: [Any], present: @escaping ([DropPayload]) -> Void) {
            self.items = items
            self.present = present
        }

        func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                                  proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
            let payloads = ContinoidSharing.payloads(self.items)
            guard !payloads.isEmpty else { return proposed }
            let image = NSImage(systemSymbolName: "iphone.and.arrow.forward", accessibilityDescription: nil) ?? NSImage()
            let continoid = NSSharingService(title: L10n.text("share.service", fallback: "Continoid"), image: image, alternateImage: nil) { [present] in
                present(payloads)
            }
            return [continoid] + proposed
        }
    }

    /// File URLs, web links, strings and images as drop payloads.
    nonisolated static func payloads(_ items: [Any]) -> [DropPayload] {
        var files: [URL] = []
        var rest: [DropPayload] = []
        for item in items {
            if let url = item as? URL {
                if url.isFileURL { files.append(url) } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") { rest.append(.link(url)) }
            } else if let text = item as? String, !text.isEmpty {
                rest.append(.text(text))
            } else if let attributed = item as? NSAttributedString, !attributed.string.isEmpty {
                rest.append(.text(attributed.string))
            } else if let image = item as? NSImage, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                rest.append(.image(png, ext: "png"))
            }
        }
        return (files.isEmpty ? [] : [.files(files)]) + rest
    }
}

// MARK: - The chooser

struct QuickSendState {
    var payloads: [DropPayload] = []
    var devices: [DropTileDevice] = []
    var trayCount = 0
    var optimization: SendOptimization = .default
    var defaults: SendOptimization = .default
    var saving: Double?
    var bytes: Int64 = 0

    var itemCount: Int { payloads.reduce(0) { $0 + $1.itemCount } }
}

struct QuickSendActions {
    var pick: (DropTarget) -> Void = { _ in }
    var cancel: () -> Void = {}
    var changeOptimization: (SendOptimization) -> Void = { _ in }
}

struct QuickSendView: View {
    let state: QuickSendState
    let actions: QuickSendActions
    @Environment(\.brand) private var c

    var body: some View {
        VStack(spacing: 0) {
            DropTilesView(devices: state.devices, trayCount: state.trayCount,
                          title: title, onPick: actions.pick)
                .frame(height: tilesHeight)
            HStack(spacing: 8) {
                OptimizationChipButton(options: state.optimization, defaults: state.defaults, saving: state.saving,
                                       change: actions.changeOptimization)
                Spacer(minLength: 0)
                if state.devices.isEmpty {
                    Text(L10n.text("share.noDevice", fallback: "No device connected"))
                        .font(BrandFont.body(12))
                        .foregroundStyle(c.on2)
                }
                Button(L10n.text("action.cancel", fallback: "Cancel"), action: actions.cancel)
                    .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .frame(width: 340)
        .macWindowBackdrop(.popover)
    }

    private var title: String {
        let size = state.bytes > 0 ? ", " + ByteCountFormatter.string(fromByteCount: state.bytes, countStyle: .file) : ""
        return state.itemCount == 1
            ? String(format: L10n.text("share.title.one", fallback: "Send 1 item%@ to"), size)
            : String(format: L10n.text("share.title", fallback: "Send %d items%@ to"), state.itemCount, size)
    }

    private var tilesHeight: CGFloat {
        let rows = (state.devices.count + 2) / 2
        return CGFloat(64 + rows * 130)
    }
}

/// Keep each Share/Services request separate until its chooser is accepted or dismissed.
struct QuickSendQueue {
    struct Request {
        let id = UUID()
        let payloads: [DropPayload]
    }

    private(set) var current: Request?
    private var pending: [Request] = []

    mutating func enqueue(_ payloads: [DropPayload]) {
        guard !payloads.isEmpty else { return }
        pending.append(Request(payloads: payloads))
    }

    mutating func next() -> Request? {
        guard current == nil, !pending.isEmpty else { return nil }
        current = pending.removeFirst()
        return current
    }

    mutating func finish() { current = nil }
}

/// Shows the chooser for what came in through Share, Services or a share picker.
@MainActor
final class QuickSendController: NSObject, NSWindowDelegate {
    static let shared = QuickSendController()

    private var panel: NSPanel?
    private var pairing: PairingCoordinator?
    private var state = QuickSendState()
    private var host: NSHostingView<AnyView>?
    private var override: SendOptimization?
    private let estimator = SendEstimator()
    private var savingObservation: AnyCancellable?
    private var requests = QuickSendQueue()

    func attach(pairing: PairingCoordinator) {
        self.pairing = pairing
        presentNext()
    }

    func present(_ payloads: [DropPayload]) {
        requests.enqueue(payloads)
        presentNext()
    }

    private func presentNext() {
        guard let pairing, let request = requests.next() else { return }
        let payloads = request.payloads
        let requestID = request.id
        let preferences = SendPreferences.shared
        override = nil
        state = QuickSendState()
        state.payloads = payloads
        state.trayCount = TrayStore.shared.items.count
        state.defaults = preferences.optimization
        state.optimization = preferences.optimization
        sendTargets(pairing).forEach { pairing.refreshPhoneFreeSpace($0.id) }
        let urls = payloads.flatMap { payload -> [URL] in if case let .files(list) = payload { return list } else { return [] } }
        estimator.update(urls: urls, options: state.optimization)
        savingObservation = estimator.$saving.sink { [weak self] value in
            guard let self, self.requests.current?.id == requestID else { return }
            self.state.saving = value
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requests.current?.id == requestID else { return }
                self.render()
            }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let bytes = SendSizing.bytes(payloads)
            await MainActor.run { [weak self] in
                guard let self, self.requests.current?.id == requestID else { return }
                self.state.bytes = bytes
                self.render()
            }
        }
        render()
        show()
    }

    private func needed() -> Int64 {
        SendSizing.needed(original: state.bytes, saving: state.optimization.isOriginal ? nil : state.saving)
    }

    private func render() {
        guard let pairing, let requestID = requests.current?.id else { return }
        state.devices = sendTargets(pairing).map { target in
            DropTileDevice(id: target.id, name: target.name, battery: target.battery,
                           freeSpace: pairing.freeSpaceGate(needed: needed(), deviceID: target.id))
        }
        var actions = QuickSendActions()
        actions.pick = { [weak self] target in
            guard let self, self.requests.current?.id == requestID else { return }
            self.pick(target)
        }
        actions.cancel = { [weak self] in
            guard let self, self.requests.current?.id == requestID else { return }
            self.close()
        }
        actions.changeOptimization = { [weak self] options in
            guard let self, self.requests.current?.id == requestID else { return }
            override = options
            state.optimization = options
            let urls = state.payloads.flatMap { payload -> [URL] in if case let .files(list) = payload { return list } else { return [] } }
            estimator.update(urls: urls, options: options)
            render()
        }
        let reduce = UserDefaults.standard.bool(forKey: "settings.reduceMotion")
        let view = AnyView(BrandRoot(reduceMotion: reduce) { QuickSendView(state: self.state, actions: actions) })
        if let host { host.rootView = view } else { host = NSHostingView(rootView: view) }
        if let panel, let host { panel.setContentSize(host.fittingSize) }
    }

    private func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if panel.contentView !== host, let host { panel.contentView = host }
        if let host { panel.setContentSize(host.fittingSize) }
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.maxX - size.width - 16, y: frame.maxY - size.height - 8))
        }
        ContinoidWindows.activateAndShow(panel)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300), styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.title = L10n.text("share.window", fallback: "Send to device")
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior.insert(.canJoinAllSpaces)
        panel.delegate = self
        return panel
    }

    private func pick(_ target: DropTarget) {
        guard let pairing else { return }
        let payloads = state.payloads
        switch target {
        case .tray, .icon:
            TrayStore.shared.add(payloads)
            close()
            TrayController.show(pairing: pairing)
        case let .device(id):
            guard !pairing.freeSpaceGate(needed: needed(), deviceID: id).refuses else { return }
            let options = override ?? SendPreferences.shared.optimization
            guard let handle = SendDispatcher.send(payloads, to: id, pairing: pairing, optimization: options) else { return }
            SendPreferences.shared.rememberDevice(id)
            close()
            MenuBarDropController.shared.showSentToast(handle, warning: pairing.freeSpaceGate(needed: needed(), deviceID: id).message)
        }
    }

    func close() {
        ContinoidWindows.orderOut(panel)
        finishRequest()
    }

    func windowWillClose(_ notification: Notification) { finishRequest() }

    private func finishRequest() {
        guard requests.current != nil else { return }
        requests.finish()
        savingObservation = nil
        estimator.update(urls: [], options: state.optimization)
        // Reopen only after AppKit has finished closing or ordering out the previous chooser.
        DispatchQueue.main.async { [weak self] in self?.presentNext() }
    }
}
