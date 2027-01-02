import AppKit
import Combine
import SwiftUI

struct ContinoidApp: App {
    @NSApplicationDelegateAdaptor(ContinoidAppDelegate.self) private var appDelegate
    @StateObject private var discovery: BonjourDiscovery
    @StateObject private var pairing: PairingCoordinator
    @StateObject private var settings: ContinoidSettings
    private let settingsWindow: SettingsWindowController
    private let serviceProvider: ContinoidServiceProvider
    private let updater: AppUpdater

    init() {
        // Popovers close on clicks in other apps; closed windows that stay on screen are taken off.
        WindowWatchdog.shared.start()
        // Wake and lock marks, for Privacy > Unlock to reveal (RevealAuth.swift).
        RevealAuth.shared.start()
        // The searchable clipboard history, kept only while its switch is on (ClipboardHistory.swift).
        ClipboardHistory.shared.start()
        // Before ContinoidSettings writes anything: a pending reset, then setup or the review banner.
        SetupCenter.shared.prepareLaunch()
        let settings = ContinoidSettings()
        _settings = StateObject(wrappedValue: settings)
        let discovery = BonjourDiscovery(deviceName: settings.deviceName)
        _discovery = StateObject(wrappedValue: discovery)
        let pairing = PairingCoordinator(deviceID: discovery.localDeviceID, deviceName: discovery.localDeviceName, settings: settings)
        pairing.observe(discovery)
        IntentHost.pairing = pairing
        ContinoidShortcuts.updateAppShortcutParameters()
        SpeedTest.shared.host = pairing
        _pairing = StateObject(wrappedValue: pairing)
        let callServiceProvider = CallServiceProvider { [weak pairing] number in pairing?.sendCallWhenConnected(number, source: .service) }
        // Services: Call with Continoid and Send to Phone with Continoid (ShareAndServices.swift).
        let serviceProvider = ContinoidServiceProvider(calls: callServiceProvider) { payloads in
            QuickSendController.shared.present(payloads)
        }
        self.serviceProvider = serviceProvider
        NSApplication.shared.servicesProvider = serviceProvider
        QuickSendController.shared.attach(pairing: pairing)
        let updater = AppUpdater()
        self.updater = updater
        // Update all: this Mac's version and update state for phones, their requests, and runs from here.
        // Update all devices automatically goes first, so the run restored at launch can say how it ended.
        AutoUpdateCoordinator.shared.configure(pairing: pairing, updater: updater, updateAll: UpdateAllCoordinator.shared,
                                               localDeviceID: discovery.localDeviceID)
        UpdateAllCoordinator.shared.configure(pairing: pairing, updater: updater)
        AutoUpdateCoordinator.shared.start()
        // Let Continoid handle copy and paste: Handoff follows the choice (or comes back after a reset), and
        // `ContinoidMac --handoff` is served from here.
        HandoffTakeover.shared.start()
        pairing.localAgentCodes.start()
        pairing.browserSupport.start()
        let settingsWindow = SettingsWindowController(discovery: discovery, pairing: pairing, settings: settings, updater: updater)
        self.settingsWindow = settingsWindow
        pairing.openSettingsPane = { [weak settingsWindow] pane in settingsWindow?.show(pane: pane) }
        #if DEBUG
        SettingsTestHooks.shared.start { [weak settingsWindow] pane in
            if let pane { settingsWindow?.show(pane: pane) } else { settingsWindow?.show() }
        }
        #endif
        appDelegate.configure { [weak pairing] number in pairing?.sendCallWhenConnected(number, source: .link) }
        appDelegate.configure(
            onContactCall: { [weak pairing] number, contactName in
                pairing?.sendCallWhenConnected(number, source: .link, contactName: contactName)
            },
            onOpenCallsWindow: { [weak pairing] query in
                guard let pairing else { return }
                CallsWindowController.selection.query = query
                CallsWindowController.show(pairing: pairing)
            }
        )
        // The Share extension's hand-off: what it put on the private pasteboard goes to the chooser.
        appDelegate.configure(onShareURL: { QuickSendController.shared.present(ShareHandoff.take(for: $0)) })
        // Send screenshots automatically: new screenshots on this Mac go to the selected phone (ScreenshotAutoSync.swift).
        ScreenshotAutoSync.shared.start { [weak pairing] url in
            pairing?.sendAutomaticScreenshot(url)
        }
        MenuBarHost.start(discovery: discovery, pairing: pairing, settings: settings, updater: updater, openSettings: settingsWindow.show)
        // With the icon hidden (Settings > General), Continoid stays out of the Dock; reopening the app from
        // Finder or Spotlight opens Settings.
        appDelegate.configure(onDidFinishLaunching: { MenuBarHost.setIconHidden(settings.menuBarIconHidden) },
                              onReopen: { settingsWindow.show() })
        SetupCenter.shared.configure(discovery: discovery, pairing: pairing, settings: settings, updater: updater,
                                     openSettings: settingsWindow.show)
    }

    var body: some Scene {
        // The menu-bar icon and panel are AppKit (MenuBarStatus.swift): they open from code and take drops.
        // An App needs a scene; an uninserted MenuBarExtra shows nothing. A lone Settings scene is opened by
        // SwiftUI at launch as an empty "Continoid Settings" window (seen in the 0.8 launch smoke).
        MenuBarExtra("Continoid", systemImage: "link.circle", isInserted: .constant(false)) { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(L10n.text("panel.settings", fallback: "Settings")) {
                        settingsWindow.show()
                    }
                    .keyboardShortcut(",", modifiers: .command)
                }
                CommandGroup(after: .appInfo) {
                    Button(L10n.text("settings.search.checkUpdates", fallback: "Check for updates")) {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.isAvailable)
                }
                CommandGroup(replacing: .newItem) {
                    Button(L10n.text("panel.sendFiles", fallback: "Send files") + "…") {
                        TrayController.show(pairing: pairing, chooseFiles: true)
                    }
                    .keyboardShortcut("o", modifiers: .command)
                    Divider()
                    Button(L10n.text("action.closeWindow", fallback: "Close Window")) {
                        ContinoidWindows.closeKeyWindow()
                    }
                    .keyboardShortcut("w", modifiers: .command)
                }
                CommandGroup(after: .windowList) {
                    Divider()
                    Button(L10n.text("sms.window", fallback: "Messages")) {
                        MessagesWindowController.show(pairing: pairing)
                    }
                    Button(L10n.text("calls.window", fallback: "Calls")) {
                        CallsWindowController.show(pairing: pairing)
                    }
                    Button(L10n.text("transfers.window.title", fallback: "Transfers")) {
                        pairing.showFileTransferWindow()
                    }
                    Button(L10n.text("phonefiles.window", fallback: "Android files")) {
                        PhoneFilesWindowController.show(pairing: pairing, phoneID: nil)
                    }
                    Button(L10n.text("clipboardHistory.title", fallback: "Clipboard history")) {
                        ClipboardHistoryWindowController.show(pairing: pairing)
                    }
                    Button(L10n.text("tray.title", fallback: "Tray")) {
                        TrayController.show(pairing: pairing)
                    }
                }
                CommandGroup(replacing: .help) {
                    Button(L10n.text("about.guides.open", fallback: "Continoid User Guide")) {
                        NSWorkspace.shared.open(Edition.userGuideURL)
                    }
                    Button(L10n.text("about.guides.trouble", fallback: "Troubleshooting")) {
                        NSWorkspace.shared.open(Edition.troubleshootingURL)
                    }
                    Divider()
                    Button(L10n.text("updates.releaseNotes", fallback: "Release Notes")) {
                        NSWorkspace.shared.open(SettingsLinks.releases)
                    }
                }
            }
    }
}

/// Owns the menu-bar icon, its panel and drops on the icon for the life of the app.
@MainActor
enum MenuBarHost {
    private static var status: MenuBarStatusController?
    private static var subscriptions: [AnyCancellable] = []

    static func closePanel() { status?.close() }

    static func openPanelAfterSetup() {
        status?.open(byDrag: false)
    }

    /// Settings > General > Show icon in the menu bar. Continoid never moves to the Dock; reopening the app
    /// from Finder or Spotlight opens Settings (ContinoidAppDelegate).
    static func setIconHidden(_ hidden: Bool) {
        status?.isIconHidden = hidden
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    static func start(discovery: BonjourDiscovery, pairing: PairingCoordinator, settings: ContinoidSettings, updater: AppUpdater,
                      openSettings: @escaping () -> Void) {
        guard status == nil else { return }
        let hosting = NSHostingController(rootView: AnyView(EmptyView()))
        let controller = MenuBarStatusController(content: hosting)
        hosting.rootView = AnyView(ContinoidPanel(discovery: discovery, pairing: pairing, settings: settings, updater: updater,
                                               presentation: controller.presentation, onOpenSettings: {
            controller.close()
            openSettings()
        }))
        Task { @MainActor [weak controller] in controller?.prepareContent() }
        controller.reduceMotion = { settings.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        controller.panelMotion = { settings.panelMotion }
        controller.onWillOpen = { pairing.activity.prune() }
        controller.onDidOpen = { [weak controller] in
            pairing.refreshNotificationAuthorization()
            pairing.checkSelectedLANConnection()
            controller?.presentation.refreshClipboard()
        }
        controller.isIconHidden = settings.menuBarIconHidden
        status = controller
        MenuBarDropController.shared.attach(pairing: pairing, status: controller)
        Publishers.CombineLatest3(pairing.$state, pairing.remoteInput.$active, pairing.macScreen.$active)
            .receive(on: DispatchQueue.main)
            .sink { state, active, screen in
                if active != nil || screen?.controlling == true {
                    controller.setSymbol("cursorarrow.rays")
                } else if screen != nil {
                    controller.setSymbol("rectangle.on.rectangle")
                } else {
                    var connected = false
                    if case .connected = state { connected = true }
                    controller.setMark(connected: connected)
                }
            }
            .store(in: &subscriptions)
    }
}
