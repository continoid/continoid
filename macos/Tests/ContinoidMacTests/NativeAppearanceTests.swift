import AppKit
import SwiftUI
import XCTest
@testable import ContinoidMac

/// Exercise live native controls and navigation. ImageRenderer replaces AppKit
/// controls and can't catch changes to their sizing or switch state.
@MainActor
final class NativeAppearanceTests: XCTestCase {
    private func mount<V: View>(_ content: V, size: CGSize, dark: Bool, name: String, inspect: (NSView) throws -> Void) throws {
        _ = NSApplication.shared
        let host = NSHostingController(rootView: BrandRoot(reduceMotion: true) { content })
        host.sizingOptions = []
        let window = ContinoidWindows.makeWindow(SettingsWindow.self, content: host, title: "Continoid",
                                                size: size, styleMask: ContinoidWindows.splitWindowStyle)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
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
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor.alphaComponent, 0)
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
