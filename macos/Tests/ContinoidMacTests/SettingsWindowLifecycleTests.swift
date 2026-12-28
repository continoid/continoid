import AppKit
import SwiftUI
import XCTest
@testable import ContinoidMac

/// Fixture-owned windows and synthetic lifecycle notifications. This does not drive a real
/// Control Center menu or inspect any running user's Settings, preferences or screen contents.
@MainActor
final class SettingsWindowLifecycleTests: XCTestCase {
    private var window: SettingsWindow!
    private var events: [SettingsWindow.Lifecycle] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        events = []
        let content = NSHostingController(rootView: Text("Synthetic fixture"))
        window = SettingsWindow.make(content: content, title: "Private fixture title", frameAutosaveName: nil)
        prepareInvisibleTestWindow(window)
        window.onLifecycle = { [unowned self] in events.append($0) }
    }

    override func tearDown() {
        window.close()
        window = nil
        events = []
        super.tearDown()
    }

    func testProductionFactoryCreatesAnIndependentPersistentWindow() {
        let native: NSWindow = window
        XCTAssertFalse(native is NSPanel)
        XCTAssertFalse(window.hidesOnDeactivate)
        XCTAssertFalse(window.isReleasedWhenClosed)
        XCTAssertEqual(window.level, .normal)
        XCTAssertFalse(window.collectionBehavior.contains(.transient))
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertTrue(window.styleMask.contains(.miniaturizable))
        XCTAssertEqual(window.identifier, SettingsSearchKeys.windowID)
        XCTAssertNil(window.parent)
    }

    func testSyntheticDeactivationAndOcclusionDoNotHideSettings() {
        window.orderFrontRegardless()
        for name in [NSApplication.didResignActiveNotification, NSApplication.didHideNotification] {
            NotificationCenter.default.post(name: name, object: NSApp)
        }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(events.contains { $0.event == "close" || $0.event == "order_out" })
        XCTAssertTrue(events.contains { $0.event == "app_inactive" })
        XCTAssertTrue(events.contains { $0.event == "occlusion" })
        XCTAssertTrue(events.allSatisfy { !$0.line.contains("Private fixture title") })
    }

    func testMenuPanelDismissalCannotCloseTheIndependentSettingsWindow() {
        let panel = MenuBarStatusController(content: NSHostingController(rootView: AnyView(Text("Panel fixture"))))
        panel.reduceMotion = { true }
        panel.currentEvent = { nil }
        panel.screenVisibleFrame = { testOffscreenVisibleFrame }
        defer {
            panel.close(animated: false)
            NSStatusBar.system.removeStatusItem(panel.statusItem)
        }
        window.orderFrontRegardless()
        panel.open(byDrag: false)
        panel.dismissFromOutside()
        XCTAssertFalse(panel.isOpen)
        XCTAssertTrue(window.isVisible)
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        XCTAssertTrue(window.isVisible)
    }

    func testExplicitCloseStaysClosedAndReopeningKeepsTheContent() {
        let content = window.contentViewController
        window.orderFrontRegardless()
        window.close()
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(events.contains { $0.event == "close" })
        window.orderFrontRegardless()
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(window.contentViewController === content)
    }

    func testSystemWindowButtonsStayVisibleAndClickableAboveContent() throws {
        func assertTrafficLightsOnTop(_ testWindow: NSWindow, label: String) throws {
            testWindow.isReleasedWhenClosed = false
            prepareInvisibleTestWindow(testWindow)
            testWindow.orderFrontRegardless()
            testWindow.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            defer {
                testWindow.orderOut(nil)
                testWindow.close()
            }
            let close = try XCTUnwrap(testWindow.standardWindowButton(.closeButton), "\(label) missing close button")
            let mini = try XCTUnwrap(testWindow.standardWindowButton(.miniaturizeButton), "\(label) missing miniaturize button")
            XCTAssertFalse(close.isHidden, "\(label) close hidden")
            XCTAssertFalse(mini.isHidden, "\(label) mini hidden")
            XCTAssertEqual(close.alphaValue, 1, accuracy: 0.01, "\(label) close alpha")
            let theme = try XCTUnwrap(testWindow.contentView?.superview)
            let closeInWin = close.convert(close.bounds, to: nil)
            XCTAssertTrue(testWindow.titleVisibility == .visible)
            if !testWindow.styleMask.contains(.fullSizeContentView) {
                XCTAssertGreaterThan(testWindow.backgroundColor.alphaComponent, 0, "\(label) has a transparent title bar backing")
            }
            if #available(macOS 26, *), testWindow is SettingsWindow {
                XCTAssertTrue(testWindow.styleMask.contains(.fullSizeContentView))
                XCTAssertNotNil(testWindow.toolbar)
            }
            XCTAssertGreaterThanOrEqual(closeInWin.minY, testWindow.contentLayoutRect.maxY, label)
            XCTAssertTrue(testWindow.contentLayoutRect.width > 0, label)
            let hitPoint = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: theme)
            let hit = theme.hitTest(hitPoint)
            XCTAssertTrue(hit === close || hit?.isDescendant(of: close) == true, "\(label) close hit intercepted by \(String(describing: hit))")
        }

        let settingsHost = NSHostingController(rootView: BrandRoot(reduceMotion: false) {
            SettingsWindowView(model: SettingsModel(), actions: SettingsActions(), group: .constant(.devices))
        })
        settingsHost.sizingOptions = []
        let settingsWin = SettingsWindow.make(content: settingsHost, title: "Settings", frameAutosaveName: nil)
        try assertTrafficLightsOnTop(settingsWin, label: "Settings")

        let callsHost = NSHostingController(rootView: BrandRoot(reduceMotion: false) {
            CallsView(model: CallsModel(), actions: CallsActions())
        })
        callsHost.sizingOptions = []
        let callsWin = ContinoidWindows.makeWindow(NSWindow.self,
                                                 content: callsHost,
                                                 title: "Calls",
                                                 size: CallsModel.size,
                                                 styleMask: ContinoidWindows.splitWindowStyle)
        try assertTrafficLightsOnTop(callsWin, label: "Calls")

        let messagesHost = NSHostingController(rootView: BrandRoot(reduceMotion: false) {
            MessagesView(model: MessagesModel(), actions: MessagesActions())
        })
        messagesHost.sizingOptions = []
        let messagesWin = ContinoidWindows.makeWindow(NSWindow.self,
                                                    content: messagesHost,
                                                    title: "Messages",
                                                    size: MessagesView.size,
                                                    styleMask: ContinoidWindows.splitWindowStyle)
        try assertTrafficLightsOnTop(messagesWin, label: "Messages")

        let setupHost = NSHostingController(rootView: BrandRoot(reduceMotion: false) {
            SetupWindowView(flow: SetupFlow(), model: SettingsModel(), actions: SettingsActions(), setup: SetupActions())
        })
        setupHost.sizingOptions = []
        let setupWin = ContinoidWindows.makeWindow(NSWindow.self,
                                                 content: setupHost,
                                                 title: "Setup",
                                                 size: SetupWindowView.size,
                                                 styleMask: [.titled, .closable, .miniaturizable])
        try assertTrafficLightsOnTop(setupWin, label: "Setup")
    }
}
