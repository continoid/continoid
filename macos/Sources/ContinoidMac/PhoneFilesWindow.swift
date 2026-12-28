import AppKit
import SwiftUI

// Files 2.0: the Phone files window (Photos and Videos, Files, Folders, Recent from phone) and its entries
// in the panel and on the Devices page.

@MainActor
enum PhoneFilesWindowController {
    private static var window: PhoneFilesNSWindow?
    private static var model: PhoneFilesModel?
    private static var promises: PhoneFilePromises?
    private static var closeObserver: NSObjectProtocol?

    /// Opens (or brings forward) the Phone files window on a phone; nil picks the last or selected phone.
    static func show(pairing: PairingCoordinator, phoneID: String?, section: PhoneFilesSection? = nil, preview: PhoneFileEntry? = nil) {
        // Privacy > Unlock to reveal: photos and files are a phone-window reveal (RevealAuth.swift).
        RevealAuth.shared.require(L10n.text("revealAuth.reason.files", fallback: "Show your device’s photos and files")) { [weak pairing] in
            guard let pairing else { return }
            present(pairing: pairing, phoneID: phoneID, section: section, preview: preview)
        }
    }

    private static func present(pairing: PairingCoordinator, phoneID: String?, section: PhoneFilesSection?, preview: PhoneFileEntry?) {
        if let window, let model {
            if let phoneID { model.select(phone: phoneID) }
            if let section { model.section = section }
            if let preview { model.openPreview(preview) }
            ContinoidWindows.activateAndShow(window)
            return
        }
        let model = PhoneFilesModel(service: pairing.phoneFiles)
        if let section { model.section = section }
        let promises = PhoneFilePromises(model: model)
        let window = PhoneFilesNSWindow(contentRect: NSRect(origin: .zero, size: PhoneFilesWindowView.size),
                                        styleMask: ContinoidWindows.splitWindowStyle,
                                        backing: .buffered, defer: false)
        ContinoidWindows.configureFileWindow(window)
        let root = PhoneFilesLiveView(model: model, promises: promises,
                                      quickLook: { [weak window] entries in quickLook(entries, model: model, window: window) },
                                      showInFinder: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
                                      openDevices: { [weak pairing] in pairing?.openSettingsPane?(.devices) })
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 760, height: 480)
        window.setContentSize(PhoneFilesWindowView.size)
        window.setFrameAutosaveName("ContinoidPhoneFilesWindow")
        if window.frame.origin == .zero { window.center() }
        // Space shows the selection in the viewer at once (the preview image, no download), as Photos does;
        // Quick Look of the original is a button in the viewer, Command Y, and the item's menu.
        window.onSpace = { [weak window] in
            if window?.toggleQuickLook() == true { return }
            model.togglePreview()
        }
        window.onEscape = {
            if model.preview != nil { model.closePreview(); return true }
            return model.clearSelection()
        }
        window.onSelectionKey = { event in model.selectionKey(event) }
        window.previewActive = { model.preview != nil }
        window.onArrow = { step in
            guard model.preview != nil else { return false }
            model.showAdjacent(step)
            return true
        }
        window.onCopy = { other in model.copySelection(other ? model.preferredQuality.other : nil) }
        window.onQuickLook = { [weak window] in
            let entries = model.preview.map { [$0.entry] } ?? model.selectedEntries
            quickLook(entries.filter(PhoneFilesText.quickLookable), model: model, window: window)
        }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                PhoneFilesWindowController.model?.stop()
                if let observer = PhoneFilesWindowController.closeObserver { NotificationCenter.default.removeObserver(observer) }
                PhoneFilesWindowController.window = nil
                PhoneFilesWindowController.model = nil
                PhoneFilesWindowController.promises = nil
            }
        }
        self.window = window
        self.model = model
        self.promises = promises
        model.start(preferred: phoneID)
        window.title = PhoneFilesText.windowTitle(model.phone)
        if let preview { model.openPreview(preview) }
        ContinoidWindows.activateAndShow(window)
    }

    /// Downloads the originals into the private preview folder (once per cache key), then opens Quick Look on the
    /// ones that arrived. A failure shows in the status strip; pressing again while it downloads joins that download.
    private static func quickLook(_ entries: [PhoneFileEntry], model: PhoneFilesModel, window: PhoneFilesNSWindow?) {
        let entries = Array(entries.prefix(20))
        guard !entries.isEmpty else { return }
        var urls = [URL?](repeating: nil, count: entries.count)
        var remaining = entries.count
        for (index, entry) in entries.enumerated() {
            model.loadOriginal(entry) { (result: Result<URL, PhoneFilesError>) in
                if case let .success(url) = result { urls[index] = url }
                remaining -= 1
                guard remaining == 0, window?.isVisible == true else { return }
                window?.showQuickLook(urls.compactMap { $0 })
            }
        }
    }
}

private struct PhoneFilesLiveView: View {
    @ObservedObject var model: PhoneFilesModel
    let promises: PhoneFilePromises
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    let openDevices: () -> Void
    @AppStorage("settings.reduceMotion") private var reduceMotion = false

    var body: some View {
        BrandRoot(reduceMotion: reduceMotion) {
            PhoneFilesWindowView(model: model, promises: promises, quickLook: quickLook, showInFinder: showInFinder,
                                 openDevices: openDevices)
        }
    }
}

/// The Devices page's entry to Phone files, in each device card's header (connected phones only).
struct PhoneFilesDeviceEntry: View {
    let deviceID: String
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        if model.rings.first(where: { $0.deviceID == deviceID })?.state == .connected {
            Button(L10n.text("phonefiles.entry", fallback: "Android files")) { actions.openPhoneFiles(deviceID) }
                .buttonStyle(PillButtonStyle(kind: .tonal, height: 28))
                .help(L10n.text("phonefiles.entry.help", fallback: "Browse photos, documents and folders on the device"))
        }
    }
}
