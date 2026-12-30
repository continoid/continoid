import AppKit
import SwiftUI
import XCTest
@testable import ContinoidMac

/// Exercise live native controls and navigation. ImageRenderer replaces AppKit
/// controls and can't catch changes to their sizing or switch state.
@MainActor
final class NativeAppearanceTests: XCTestCase {
    private func mount<V: View>(_ content: V, size: CGSize, dark: Bool, name: String,
                                type: NSWindow.Type = SettingsWindow.self,
                                style: NSWindow.StyleMask? = nil,
                                unifiedToolbar: Bool = false,
                                configure: (NSWindow) -> Void = { _ in },
                                inspect: (NSView) throws -> Void) throws {
        _ = NSApplication.shared
        let host = NSHostingController(rootView: BrandRoot(reduceMotion: true) { content })
        host.sizingOptions = []
        let window = ContinoidWindows.makeWindow(type, content: host, title: "Continoid",
                                                 size: size, styleMask: style ?? ContinoidWindows.splitWindowStyle,
                                                 unifiedToolbar: unifiedToolbar)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        configure(window)
        // Capture from the view hierarchy, even when PNG export is enabled.
        // Never activate the test app or bring a visible window over the user's work.
        prepareInvisibleTestWindow(window)
        window.setFrameOrigin(testOffscreenVisibleFrame.origin)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.layoutIfNeeded()
        XCTAssertEqual(window.alphaValue, 0)
        try inspect(host.view)
        // Opt in to capturing only this test window, with system materials.
        try captureWindow(window, name: name, dark: dark)
    }

    private func captureWindow(_ window: NSWindow, name: String, dark: Bool) throws {
        let capture = ProcessInfo.processInfo.environment["CONTINOID_LIVE_APPEARANCE_DIR"]
        if let path = capture, !path.isEmpty {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let output = directory.appendingPathComponent("window-\(name)-\(dark ? "dark" : "light").png")
            let frame = try XCTUnwrap(window.contentView?.superview)
            let bitmap = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
            frame.effectiveAppearance.performAsCurrentDrawingAppearance {
                frame.cacheDisplay(in: frame.bounds, to: bitmap)
            }
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: output)
        }
    }

    private func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        view.subviews.flatMap { child in
            if let match = child as? T { return [match] }
            return descendants(type, in: child)
        }
    }

    private func checkBackdrop(_ view: NSView, material: NSVisualEffectView.Material) throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
        let window = try XCTUnwrap(view.window)
        if window.styleMask.contains(.fullSizeContentView) {
            XCTAssertFalse(window.isOpaque)
            XCTAssertEqual(window.backgroundColor.alphaComponent, 0)
        } else {
            XCTAssertGreaterThan(window.backgroundColor.alphaComponent, 0)
        }
        let backdrop = try XCTUnwrap(descendants(NSVisualEffectView.self, in: view).first {
            $0.material == material && $0.blendingMode == .behindWindow
        })
        XCTAssertEqual(backdrop.state, .active)
        XCTAssertGreaterThanOrEqual(backdrop.bounds.width, view.bounds.width - 1)
    }

    func testReducedTransparencyMakesCustomBackgroundsOpaque() throws {
        for dark in [false, true] {
            let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
            appearance.performAsCurrentDrawingAppearance {
                for contrast in [false, true] {
                    let c = BrandPalette(isDark: dark, reduceTransparency: true, increasedContrast: contrast)
                    for color in [c.bg, c.panel, c.s1, c.s2, c.s3, c.tp, c.tb, c.tg,
                                  c.warningBackground, c.selection, c.mediaOverlay] {
                        let resolved = NSColor(color).usingColorSpace(.sRGB)
                        XCTAssertEqual(resolved?.alphaComponent ?? 0, 1, accuracy: 0.001, "\(color)")
                    }
                }
            }
        }
    }

    func testCompactButtonsMatchSystemButtonSize() throws {
        let app = MenuAnchor(), system = MenuAnchor()
        let content = HStack {
            Button("Pair") {}.buttonStyle(PillButtonStyle(kind: .neutral, height: 24))
                .background(MenuAnchorView(anchor: app))
            Button("Pair") {}.buttonStyle(.bordered).controlSize(.small)
                .background(MenuAnchorView(anchor: system))
        }
        try mount(content, size: CGSize(width: 280, height: 120), dark: false, name: "compact") { _ in
            let size = try XCTUnwrap(app.view?.bounds.size)
            XCTAssertGreaterThan(size.height, 0)
            XCTAssertEqual(size, try XCTUnwrap(system.view?.bounds.size))
        }
    }

    func testAdvancedSetupUsesWindowMaterial() throws {
        let content = SetupWindowView(flow: .review(), model: SettingsModel(), actions: SettingsActions(),
                                      setup: SetupActions(), pickedBundles: ["clipboard"])
        try mount(content, size: SetupWindowView.size, dark: true, name: "setup-bundles") { view in
            try checkBackdrop(view, material: .underWindowBackground)
        }
    }

    func testPopoverWindowUsesBehindWindowMaterial() throws {
        let content = Text("Send").frame(maxWidth: .infinity, maxHeight: .infinity).macWindowBackdrop(.popover)
        try mount(content, size: CGSize(width: 420, height: 280), dark: false, name: "popover") { view in
            try checkBackdrop(view, material: .popover)
        }
    }

    func testCallsTabsRemainAvailableWithoutPhoneHistory() throws {
        _ = NSApplication.shared
        var model = CallsModel()
        model.availability = .ready
        model.phoneName = "Test phone"
        model.tab = .contacts
        model.macContactsOn = true
        model.macContactsAccess = .authorized
        let host = NSHostingController(rootView: BrandRoot(reduceMotion: true) {
            CallsView(model: model, actions: CallsActions())
        })
        host.sizingOptions = []
        let window = ContinoidWindows.makeWindow(NSWindow.self, content: host, title: "Calls",
                                                size: CallsModel.minimumSize, styleMask: ContinoidWindows.splitWindowStyle)
        window.isReleasedWhenClosed = false
        prepareInvisibleTestWindow(window)
        window.appearance = NSAppearance(named: .darkAqua)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.layoutIfNeeded()
        XCTAssertEqual(CallsTab.allCases, [.recent, .phone, .contacts])
        XCTAssertTrue(descendants(NSSegmentedControl.self, in: host.view).isEmpty)
        XCTAssertFalse(try XCTUnwrap(window.standardWindowButton(.closeButton)).isHidden)
        if #available(macOS 26, *) {
            XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
            XCTAssertFalse(descendants(NSSplitView.self, in: host.view).isEmpty)
        }
        try captureWindow(window, name: "calls-tabs", dark: true)
    }

    func testCallsSplitWindowWithDualSIM() throws {
        let model = CallsScreenshots().model
        for dark in [true, false] {
            try mount(CallsView(model: model, actions: CallsActions()), size: dark ? CallsModel.minimumSize : CallsModel.size,
                      dark: dark, name: "calls-sims") { view in
                let window = try XCTUnwrap(view.window)
                let search = try XCTUnwrap(descendants(NSSearchField.self, in: view).first)
                XCTAssertLessThan(search.convert(search.bounds, to: nil).maxY, window.contentLayoutRect.maxY)
                if #available(macOS 26, *) { XCTAssertNotNil(window.toolbar) }
            }
        }
    }

    private func checkFileWindowBackdrop(_ view: NSView) throws {
        if #available(macOS 26, *) {
            let window = try XCTUnwrap(view.window)
            XCTAssertFalse(window.isOpaque)
            XCTAssertEqual(window.backgroundColor.alphaComponent, 0)
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
            let glass = try XCTUnwrap(descendants(NSGlassEffectView.self, in: view).first {
                $0.bounds.width >= view.bounds.width - 1 && $0.bounds.height >= view.bounds.height - 1
            })
            XCTAssertEqual(glass.style, .regular)
            let bounds = glass.convert(glass.bounds, to: nil)
            let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
            XCTAssertTrue(bounds.contains(close.convert(close.bounds, to: nil)), "Glass should extend behind the title bar")
        } else {
            try checkBackdrop(view, material: .underWindowBackground)
        }
    }

    func testFileWindowsKeepNativeToolbarsAtMinimumSize() throws {
        func check(_ view: NSView, title: String) throws {
            let window = try XCTUnwrap(view.window)
            XCTAssertEqual(window.titleVisibility, .visible)
            try checkFileWindowBackdrop(view)
            if #available(macOS 26, *) {
                XCTAssertEqual(window.title, title)
                XCTAssertEqual(window.toolbarStyle, .unified)
                XCTAssertFalse(window.styleMask.contains(.utilityWindow))
                XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
                XCTAssertTrue(window.toolbar?.isVisible == true)
                let toolbar = try XCTUnwrap(window.toolbar)
                XCTAssertFalse(toolbar.items.isEmpty, title)
                XCTAssertEqual(toolbar.visibleItems?.count, toolbar.items.count, "\(title) has actions in overflow")
                let frame = try XCTUnwrap(window.contentView?.superview)
                let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
                let point = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: frame)
                let hit = frame.hitTest(point)
                XCTAssertTrue(hit === close || hit?.isDescendant(of: close) == true, "\(title) close hit intercepted by \(String(describing: hit))")
            }
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                let button = try XCTUnwrap(window.standardWindowButton(type))
                XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
                XCTAssertGreaterThanOrEqual(button.convert(button.bounds, to: nil).minY, window.contentLayoutRect.maxY)
            }
        }

        let phone = SendTarget(id: "phone", name: "Pixel", battery: RemoteBatteryStatus(level: 78, isCharging: false))
        let history = TransfersWindowState(connected: [TransferDevice(id: phone.id, name: phone.name)])
        let transfers = TransfersWindowView(state: history, live: TransfersLiveFeed(), filter: .constant(TransfersFilter()),
                                            selection: .constant(nil), pendingSend: .constant(nil))
        try mount(transfers, size: TransfersWindowView.minimumSize, dark: true, name: "transfers",
                  type: TransfersNSWindow.self, style: [.titled, .closable, .miniaturizable, .resizable],
                  unifiedToolbar: true) { view in
            try check(view, title: TransfersWindowView.windowTitle)
        }
        let fixture = TransfersWindowScreenshots()
        var single = fixture.state(live: false)
        single.devices = Array(single.devices.prefix(1))
        single.connected = single.devices
        single.items = single.items.filter { $0.deviceID == single.devices.first?.id }
        let historyView = TransfersWindowView(state: single, live: fixture.feed(false), filter: .constant(TransfersFilter()),
                                              selection: .constant(nil), pendingSend: .constant(nil))
        try mount(historyView, size: TransfersWindowView.size, dark: false, name: "history-one",
                  type: TransfersNSWindow.self, style: [.titled, .closable, .miniaturizable, .resizable],
                  unifiedToolbar: true) { view in
            try check(view, title: TransfersWindowView.windowTitle)
        }
        let sample = SendDesignScreenshots()
        for multiple in [false, true] {
            var files = sample.sheetState
            if !multiple {
                files.targets = [phone]
                files.targetID = phone.id
                files.clearSelection()
                files.optimization = .original
            }
            let send = SendSheetView(state: files, actions: SendSheetActions(), thumbnail: sample.thumbnail)
            try mount(send, size: CGSize(width: SendSheetView.width, height: 420), dark: !multiple, name: "send",
                      type: NSPanel.self, style: SendSheetView.windowStyle, unifiedToolbar: true) { view in
                try check(view, title: SendSheetView.windowTitle)
                if #available(macOS 26, *) {
                    let items = try XCTUnwrap(view.window?.toolbar?.items).filter { $0.itemIdentifier != .space }
                    XCTAssertEqual(items.count, 2, "The recipient must remain visible next to Browse even with one phone")
                    let window = try XCTUnwrap(view.window)
                    let grid = try XCTUnwrap(descendants(NSScrollView.self, in: view).first)
                    let clip = grid.contentView
                    let start = clip.bounds.origin
                    // The third thumbnail would scroll behind the clear space between
                    // the title and the toolbar actions if the grid weren't clipped.
                    @MainActor func titleBackground() throws -> NSColor {
                        let frame = try XCTUnwrap(window.contentView?.superview)
                        let point = NSPoint(x: window.contentLayoutRect.midX, y: window.contentLayoutRect.maxY + 24)
                        let sample = frame.convert(NSRect(origin: point, size: NSSize(width: 2, height: 2)), from: nil)
                        let bitmap = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: sample))
                        frame.effectiveAppearance.performAsCurrentDrawingAppearance {
                            frame.cacheDisplay(in: sample, to: bitmap)
                        }
                        return try XCTUnwrap(bitmap.colorAt(x: 0, y: 0))
                    }
                    let background = try titleBackground()
                    clip.scroll(to: NSPoint(x: start.x, y: start.y + 137))
                    grid.reflectScrolledClipView(clip)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                    XCTAssertGreaterThan(clip.bounds.minY, start.y)
                    XCTAssertEqual(try titleBackground(), background)
                    try captureWindow(window, name: "send-scrolled", dark: !multiple)
                    clip.scroll(to: start)
                    grid.reflectScrolledClipView(clip)
                }
            }
            var tray = TrayViewState(targets: files.targets, targetID: files.targetID, optimization: .default)
            if multiple {
                tray.items = [TrayItem(id: "1", kind: .folder, name: "Receipts", size: 64000, addedAt: Date())]
            }
            var actions = TrayActions()
            var addCount = 0
            var clearCount = 0
            actions.addFiles = { addCount += 1 }
            actions.clear = { clearCount += 1 }
            var trayToolbar: TrayToolbar?
            try mount(TrayView(state: tray, actions: actions), size: CGSize(width: TrayView.width, height: 300),
                      dark: !multiple, name: "tray", type: StatusPanel.self, style: TrayView.windowStyle,
                      unifiedToolbar: true, configure: { window in
                let toolbar = TrayToolbar(window: window, actions: actions)
                toolbar.update(tray)
                trayToolbar = toolbar
            }) { view in
                try check(view, title: TrayView.windowTitle)
                XCTAssertTrue(view.window?.styleMask.contains(.nonactivatingPanel) == true)
                let toolbar = try XCTUnwrap(view.window?.toolbar)
                XCTAssertEqual(toolbar.items.map(\.label), multiple ? [TrayView.clearTitle, TrayView.addFilesTitle] : [TrayView.addFilesTitle])
                let addFiles = try XCTUnwrap(toolbar.items.last)
                XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(addFiles.action), to: addFiles.target, from: addFiles))
                XCTAssertEqual(addCount, 1)
                if multiple {
                    let clear = try XCTUnwrap(toolbar.items.first)
                    let clearAction = try XCTUnwrap(clear.action)
                    XCTAssertTrue(NSApp.sendAction(clearAction, to: clear.target, from: clear))
                    XCTAssertEqual(clearCount, 1)

                    var pending = tray
                    pending.preparing = true
                    trayToolbar?.update(pending)
                    XCTAssertFalse(clear.isEnabled)
                    XCTAssertTrue(NSApp.sendAction(clearAction, to: clear.target, from: clear))
                    XCTAssertEqual(clearCount, 1)
                    trayToolbar?.update(TrayViewState())
                    XCTAssertEqual(toolbar.items.map(\.label), [TrayView.addFilesTitle])
                    trayToolbar?.update(tray)
                    XCTAssertEqual(toolbar.items.map(\.label), [TrayView.clearTitle, TrayView.addFilesTitle])
                }
            }
        }
    }

    func testFileWindowsShowTheSelectedPhoneInTheBrowserTitle() throws {
        @MainActor func checkBrowserActions(_ window: NSWindow, multiple: Bool) throws {
            guard #available(macOS 26, *) else { return }
            let toolbar = try XCTUnwrap(window.toolbar)
            XCTAssertTrue(toolbar.isVisible)
            // AppKit also tracks a hidden split-view separator and flexible space.
            let controls = toolbar.items.filter { $0.view != nil }
            XCTAssertGreaterThanOrEqual(controls.count, multiple ? 4 : 3)
            for control in controls {
                XCTAssertTrue(control.isVisible, "Toolbar action in overflow: \(control.itemIdentifier)")
            }
        }

        let pixel = BrowsablePhone(id: "pixel", name: "Pixel", browsable: true, route: .lan)
        let tablet = BrowsablePhone(id: "tablet", name: "Tablet", browsable: true, route: .relay)
        let service = UIFakePhoneFiles(phones: [pixel])
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PhoneFilesModel(service: service, cache: PhoneThumbnailCache(directory: nil), defaults: defaults,
                                    listingCache: PhoneListingCache(directory: nil))
        model.start(preferred: pixel.id)
        defer { model.stop() }
        let browser = PhoneFilesWindowView(model: model, promises: PhoneFilePromises(model: model))
        try mount(browser, size: PhoneFilesWindowView.size, dark: true, name: "browse-one",
                  type: PhoneFilesNSWindow.self, unifiedToolbar: true) { view in
            try checkFileWindowBackdrop(view)
            let window = try XCTUnwrap(view.window)
            XCTAssertEqual(window.title, "Pixel Files")
            try checkBrowserActions(window, multiple: false)
            service.phones.append(tablet)
            service.onPhonesChanged?()
            model.select(phone: tablet.id)
            window.setContentSize(NSSize(width: 760, height: 480))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(window.title, "Tablet Files")
            try checkFileWindowBackdrop(view)
            try checkBrowserActions(window, multiple: true)
            try captureWindow(window, name: "browse-multiple", dark: true)
            service.phones = [pixel]
            service.onPhonesChanged?()
            window.setContentSize(PhoneFilesWindowView.size)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(window.title, "Pixel Files")
        }
    }

    func testMessagesWindowKeepsItsTitleAboveTheConversation() throws {
        let sample = MessagesScreenshots().model
        let states: [(String, MessagesTarget?, MessagesAvailability)] = [
            ("thread", sample.target, .ready), ("empty", nil, .ready),
            ("compose", .compose, .ready), ("disconnected", nil, .noPhone)
        ]
        for (name, target, availability) in states {
            var model = sample
            model.target = target
            model.availability = availability
            let size = target == nil ? CGSize(width: 720, height: 460) : MessagesView.size
            try mount(MessagesView(model: model, actions: MessagesActions()), size: size,
                      dark: target != nil, name: "messages-\(name)") { view in
                let window = try XCTUnwrap(view.window)
                XCTAssertEqual(window.titleVisibility, .visible)
                if #available(macOS 26, *) {
                    XCTAssertEqual(window.title, L10n.text("sms.window", fallback: "Messages"))
                    if availability == .ready { XCTAssertTrue(window.toolbar?.isVisible == true) }
                }
                for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    let button = try XCTUnwrap(window.standardWindowButton(type))
                    XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
                    XCTAssertGreaterThanOrEqual(button.convert(button.bounds, to: nil).minY, window.contentLayoutRect.maxY)
                }
            }
        }
    }

    func testSettingsUsesNativeSwitchesAndSidebar() throws {
        for dark in [false, true] {
            let content = SettingsWindowView(model: SettingsSearchScreenshots().model, actions: SettingsActions(),
                                             group: .constant(.sharing))
            try mount(content, size: SettingsWindowView.size, dark: dark, name: "settings") { view in
                try checkBackdrop(view, material: .underWindowBackground)
                let field = try XCTUnwrap(descendants(NSSearchField.self, in: view).first)
                XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
                let window = try XCTUnwrap(view.window)
                if #available(macOS 26, *) {
                    XCTAssertEqual(window.title, SettingsGroup.sharing.title)
                }
                XCTAssertLessThanOrEqual(field.convert(field.bounds, to: nil).maxY, window.contentLayoutRect.maxY + 1)
                XCTAssertGreaterThan(field.bounds.width, 120)
                XCTAssertFalse(descendants(NSSwitch.self, in: view).isEmpty)
            }
        }
    }

    func testOpeningDevicesLeavesAddressUnfocused() throws {
        for width: CGFloat in [700, SettingsWindowView.size.width] {
            var model = SettingsSearchScreenshots().model
            model.tailscaleSetup = TailscaleSetupDisplay()
            func content(_ group: SettingsGroup) -> some View {
                BrandRoot(reduceMotion: false) {
                    SettingsWindowView(model: model, actions: SettingsActions(), group: .constant(group))
                }
            }
            let host = NSHostingController(rootView: content(.devices))
            host.sizingOptions = []
            let window = SettingsWindow.make(content: host, title: "Settings", frameAutosaveName: nil)
            defer { window.close() }
            prepareInvisibleTestWindow(window)
            window.setFrameOrigin(testOffscreenVisibleFrame.origin)
            window.appearance = NSAppearance(named: .darkAqua)
            window.setContentSize(NSSize(width: width, height: 600))
            func show() {
                window.makeKeyAndOrderFront(nil)
                XCTAssertEqual(window.alphaValue, 0)
            }
            func check(_ phase: String) throws -> NSTextField {
                RunLoop.main.run(until: Date().addingTimeInterval(0.32))
                let fields = descendants(NSTextField.self, in: host.view).filter { $0.isEditable && !($0 is NSSearchField) }
                XCTAssertEqual(fields.count, 1)
                let field = try XCTUnwrap(fields.first)
                XCTAssertNil(field.currentEditor(), "\(phase), width \(width)")
                return field
            }
            show()
            _ = try check("opened")
            model.tailscaleSetup.state = .notInstalled
            host.rootView = content(.devices)
            _ = try check("status loaded")
            host.rootView = content(.sharing)
            RunLoop.main.run(until: Date().addingTimeInterval(0.32))
            host.rootView = content(.devices)
            let address = try check("returned to Devices")
            XCTAssertTrue(window.makeFirstResponder(address))
            XCTAssertNotNil(address.currentEditor())
            show()
            XCTAssertNotNil(address.currentEditor(), "Raising Settings must preserve user focus")
            window.close()
            show()
            let reopened = try check("reopened")
            // Simulate AppKit restoring a field when the window is ordered before it becomes key.
            window.close()
            window.initialFirstResponder = reopened
            window.orderFront(nil)
            show()
            let restored = try check("ordered before activation")
            restored.scrollToVisible(restored.bounds)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            XCTAssertNil(restored.currentEditor(), "Scrolling to Tailscale should not begin editing")
            try captureWindow(window, name: "address-\(Int(width))", dark: true)
        }
    }

    func testPairingAndTailscaleCards() throws {
        let actions = SettingsActions()
        let model = SettingsModel()
        let cards = VStack(spacing: 16) {
            PairNewCard(model: model, actions: actions)
            TailscaleSetupCard(display: model.tailscaleSetup, actions: actions)
        }.padding(20).macWindowBackdrop()
        try mount(cards, size: CGSize(width: 640, height: 660), dark: true, name: "pairing") { view in
            XCTAssertEqual(descendants(NSTextField.self, in: view).filter { $0.isEditable }.count, 1)
        }
    }

    func testMacActionsPickerButtonsAndRowSpacing() throws {
        var model = SettingsModel()
        model.globalFeatures[.macActions] = true
        model.accessibilityTrusted = true
        model.availableShortcuts = ["Start work", "Reading time"]
        let card = MacActionsCards(model: model, actions: SettingsActions())
            .environment(\.settingsExpandAll, true)
            .padding(20).macWindowBackdrop()
        try mount(card, size: CGSize(width: 620, height: 580), dark: true, name: "actions") { view in
            let window = try XCTUnwrap(view.window)
            let rows = descendants(NSSwitch.self, in: view).sorted {
                $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
            }
            XCTAssertEqual(rows.count, 5)
            let sleep = try XCTUnwrap(rows.dropFirst(3).first)
            let frame = sleep.convert(sleep.bounds, to: nil)
            // Target only the fixture. Leave the desktop and pointer untouched.
            if ProcessInfo.processInfo.environment["CONTINOID_LIVE_APPEARANCE_DIR"] != nil {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
                    location: NSPoint(x: window.frame.width / 2, y: frame.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
                window.sendEvent(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            }
            XCTAssertTrue(rows.allSatisfy { $0.isEnabled })
        }
    }

    func testShortcutChooser() throws {
        let picker = ShortcutSelectionSheet(names: ["Start work", "Reading time"], add: { _ in })
        try mount(picker, size: CGSize(width: 400, height: 420), dark: true, name: "shortcuts") { view in
            let search = try XCTUnwrap(descendants(NSTextField.self, in: view).first { $0.isEditable })
            let table = try XCTUnwrap(descendants(NSTableView.self, in: view).first)
            XCTAssertEqual(table.numberOfRows, 2)
            XCTAssertTrue(view.window?.makeFirstResponder(search) == true)
            let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
            editor.insertText("Reading", replacementRange: NSRange(location: 0, length: 0))
            RunLoop.main.run(until: Date().addingTimeInterval(0.12))
            XCTAssertEqual(table.numberOfRows, 1)
            XCTAssertEqual(table.selectedRow, 0)
        }
    }

    func testQuickActionStates() throws {
        let layout = try XCTUnwrap(PanelShortcuts(rawValue: "lock,calls,files,messages,link,dnd,camera"))
        var model = PanelModel()
        model.state = .connected(deviceID: "phone", peerName: "Pixel")
        model.available = Set(ContinoidFeature.allCases)
        model.messagesUnread = 116
        model.cameraPhone = "Pixel"
        model.phoneQuietAvailability = ["phone": .ready]
        var calls = 0
        var actions = PanelActions()
        actions.lockAndroid = { calls += 1 }
        let anchor = MenuAnchor()
        let content = VStack(spacing: 16) {
            QuickActionBar(model: model, actions: actions, shortcuts: layout, glance: nil,
                           toggleGlance: { _ in }, edit: {})
                .background(MenuAnchorView(anchor: anchor))
            Divider()
            HStack(spacing: 30) {
                ForEach([ShortcutFeedback.idle, .hovered, .pressed], id: \.self) { state in
                    VStack {
                        ShortcutIcon(symbol: "lock.fill", checked: false).environment(\.shortcutFeedback, state)
                        Text(String(describing: state).capitalized).font(.caption)
                    }
                }
            }
        }.padding(12).macWindowBackdrop()
        for dark in [true, false] {
            // cacheDisplay omits compositor glass. Render the app's fallback circles in PNGs.
            let preview = ProcessInfo.processInfo.environment["CONTINOID_LIVE_APPEARANCE_DIR"] != nil
            try mount(content.environment(\.snapshotRendering, preview),
                      size: CGSize(width: StreamPanelView.width, height: 350), dark: dark, name: "quick") { view in
                XCTAssertEqual(view.bounds.width, StreamPanelView.width, accuracy: 1)
                let window = try XCTUnwrap(view.window)
                let bar = try XCTUnwrap(anchor.view)
                let bounds = bar.convert(bar.bounds, to: nil)
                // Press the first quick action on the symbol, then on the caption.
                for offset: CGFloat in [27, 61] {
                    let before = calls
                    let point = NSPoint(x: bounds.minX + bounds.width / 8, y: bounds.maxY - offset)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                        window.sendEvent(event)
                        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
                        if type == .leftMouseDown && offset == 61 {
                            try captureWindow(window, name: "quick-pressed", dark: dark)
                        }
                    }
                    XCTAssertEqual(calls, before + 1)
                }
            }
        }
    }

    func testAllowedPermissions() throws {
        var model = SettingsModel()
        model.setup.permissions = SetupPermission.allCases.map {
            PermissionStatus(permission: $0, system: .allowed, needed: true)
        }
        let pane = PermissionsPane(model: model, actions: SettingsActions()).padding(20).macWindowBackdrop()
        try mount(pane, size: CGSize(width: 620, height: 760), dark: true, name: "permissions") { view in
            XCTAssertTrue(descendants(NSSwitch.self, in: view).isEmpty)
        }
    }

    func testSingleDeviceSettings() throws {
        var model = SettingsSearchScreenshots().model
        let phone = try XCTUnwrap(model.trustedDevices.first)
        model.trustedDevices = [phone]
        model.globalFeatures[.macActions] = true
        model.deviceFeatures[phone.id, default: [:]][.macActions] = true
        let actions = SettingsActions()
        let content = VStack(alignment: .leading, spacing: 16) {
            DeviceIdentityView(name: phone.name, platform: "android", state: .connected,
                               detailStatus: "Same Wi-Fi", shortStatus: "Connected", battery: nil)
            MacScreenSettingsCard(model: model, actions: actions)
            MacActionsCards(model: model, actions: actions)
            AboutPane(model: model, actions: actions)
        }.padding(20).macWindowBackdrop()
        try mount(content, size: CGSize(width: 640, height: 870), dark: true, name: "single-device") { view in
            // Unattended access, Mac actions and every built-in action are visible by default.
            let switches = descendants(NSSwitch.self, in: view).filter { !$0.isHiddenOrHasHiddenAncestor }
            XCTAssertEqual(switches.count, 2 + MacActionSwitch.allCases.count)
            XCTAssertTrue(switches.contains { $0.state == .on })
        }
    }

    func testGeneralSettingsAreVisibleWithoutExpanding() throws {
        var model = SettingsSearchScreenshots().model
        model.trustedDevices = Array(model.trustedDevices.prefix(1))
        model.settingsSyncEnabled = true
        let actions = SettingsActions()
        let content = VStack(spacing: 16) {
            GeneralCard(model: model, actions: actions)
            SettingsSyncCard(model: model, actions: actions)
        }.padding(20).macWindowBackdrop()
        try mount(content, size: CGSize(width: 640, height: 540), dark: true, name: "general") { view in
            // Five General switches and the separate Sync settings switch.
            let switches = descendants(NSSwitch.self, in: view).filter { !$0.isHiddenOrHasHiddenAncestor }
            XCTAssertEqual(switches.count, 6)
        }
    }

    func testUpdateControlsRemainAvailable() throws {
        var model = SettingsSearchScreenshots().model
        model.autoUpdate.available = true
        model.updateAll.plan.entries = [
            UpdatePlanEntry(id: "phone", name: "Pixel", isLocal: false, app: "1.0.6",
                            build: 1, channel: .stable, kind: .upToDate)
        ]
        let content = UpdatesPane(model: model, actions: SettingsActions())
            .environment(\.settingsExpandAll, true)
            .padding(20).macWindowBackdrop()
        try mount(content, size: CGSize(width: 640, height: 590), dark: true, name: "updates") { view in
            let switches = descendants(NSSwitch.self, in: view).filter { !$0.isHiddenOrHasHiddenAncestor }
            XCTAssertEqual(switches.count, 3)
            XCTAssertTrue(switches.allSatisfy { $0.isEnabled })
        }
    }

    func testSwitchStates() throws {
        let controls = VStack(spacing: 0) {
            SettingsToggle(title: "On", isOn: true, set: { _ in })
            SettingsToggle(title: "Off", isOn: false, set: { _ in })
        }.padding()
        try mount(controls, size: CGSize(width: 320, height: 140), dark: false, name: "switches") { view in
            let switches = descendants(NSSwitch.self, in: view)
            XCTAssertEqual(switches.count, 2)
            XCTAssertEqual(switches.filter { $0.state == .on }.count, 1)
            XCTAssertEqual(switches.filter { $0.state == .off }.count, 1)
        }
    }
}
