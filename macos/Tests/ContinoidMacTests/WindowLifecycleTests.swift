import AppKit
import XCTest
@testable import ContinoidMac

/// "Windows get stuck while trying to close" (beta 8, 2026-10-28): the Tray's send-options popover
/// stayed open over the Tray, covering its close button, because Continoid is not the active app and
/// never saw the clicks outside it; and a call card stayed on screen after its hide. These drive the
/// shared close path and the watchdog with real windows and popovers.
@MainActor
final class WindowLifecycleTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var repairs: [String] = []
    private var pendingFades: [() -> Void] = []
    private var savedAnimate = ContinoidWindows.animateAlpha
    private var savedServer = ContinoidWindows.onScreenWindowNumbers
    private var savedUnavailable = ContinoidWindows.screenUnavailable
    private var savedDeadline = ContinoidWindows.fadeDeadline
    private var clock = Date()
    private var savedRepair: (String, String) -> Void = { _, _ in }
    private var savedInterval: TimeInterval = 2

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        let watchdog = WindowWatchdog.shared
        savedRepair = watchdog.onRepair
        savedInterval = watchdog.sweepInterval
        watchdog.sweepInterval = 1_000
        watchdog.start()
        repairs = []
        pendingFades = []
        clock = Date()
        watchdog.now = { [unowned self] in clock }
        watchdog.onRepair = { [unowned self] _, reason in repairs.append(reason) }
        savedAnimate = ContinoidWindows.animateAlpha
        savedServer = ContinoidWindows.onScreenWindowNumbers
        savedUnavailable = ContinoidWindows.screenUnavailable
        savedDeadline = ContinoidWindows.fadeDeadline
        ContinoidWindows.screenUnavailable = { false }
        ContinoidWindows.onScreenWindowNumbers = { [] }
    }

    override func tearDown() {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows = []
        ContinoidWindows.animateAlpha = savedAnimate
        ContinoidWindows.onScreenWindowNumbers = savedServer
        ContinoidWindows.screenUnavailable = savedUnavailable
        ContinoidWindows.fadeDeadline = savedDeadline
        WindowWatchdog.shared.now = Date.init
        WindowWatchdog.shared.onRepair = savedRepair
        WindowWatchdog.shared.sweepInterval = savedInterval
        super.tearDown()
    }

    /// Waits on the main queue, not on run-loop sources: `RunLoop.run(until:)` returns at once when no
    /// source happens to be attached, so a fade deadline queued with `asyncAfter` could be skipped.
    private func spin(_ seconds: TimeInterval) {
        let waited = expectation(description: "spin")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
        wait(for: [waited], timeout: seconds + 5)
    }

    /// A Tray-like panel: non-activating, with a button to anchor a popover. Kept off-screen unless
    /// a test needs the titled close button (`performClose`), in which case it is rendered invisible.
    private func makePanel(titled: Bool = false) -> (StatusPanel, NSButton) {
        let style: NSWindow.StyleMask = titled
            ? [.titled, .closable, .fullSizeContentView, .resizable, .utilityWindow, .nonactivatingPanel]
            : [.borderless, .closable, .nonactivatingPanel]
        let panel = StatusPanel(contentRect: NSRect(x: -10_000, y: -10_000, width: 340, height: 320),
                                styleMask: style,
                                backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        if titled {
            prepareInvisibleTestWindow(panel)
        } else {
            panel.animationBehavior = .none
            panel.hasShadow = false
        }
        let button = NSButton(title: "Original, no location", target: nil, action: nil)
        button.frame = NSRect(x: 20, y: 20, width: 200, height: 28)
        panel.contentView?.addSubview(button)
        panel.orderFrontRegardless()
        windows.append(panel)
        return (panel, button)
    }

    private func showPopover(from button: NSButton) -> NSPopover {
        let popover = NSPopover()
        // Test Continoid's explicit close/watchdog paths, without AppKit dismissing the
        // fixture because another app on the shared runner gained focus during a fade.
        popover.behavior = .applicationDefined
        popover.animates = false
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 326, height: 300))
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        if button.window?.alphaValue == 0, let popoverWindow = controller.view.window {
            prepareInvisibleTestWindow(popoverWindow)
        }
        XCTAssertTrue(popover.isShown, "the popover did not open")
        return popover
    }

    private func visiblePopoverWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.className.contains("Popover") }
    }

    private func assertNothingLeft(_ popover: NSPopover, _ panel: NSWindow, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(popover.isShown, "the popover is still shown", file: file, line: line)
        XCTAssertEqual(visiblePopoverWindows().count, 0, "a popover window is still visible", file: file, line: line)
        XCTAssertFalse(panel.isVisible, "the panel is still visible", file: file, line: line)
    }

    func testClosingAPanelClosesItsPopoverFirst() {
        let (panel, button) = makePanel()
        let popover = showPopover(from: button)
        ContinoidWindows.close(panel)
        spin(0.3)
        assertNothingLeft(popover, panel)
    }

    /// The close button and Command-W go through AppKit, not ContinoidWindows.
    func testCloseButtonAlsoTakesThePopover() {
        let (panel, button) = makePanel(titled: true)
        let popover = showPopover(from: button)
        panel.performClose(nil)
        spin(0.3)
        assertNothingLeft(popover, panel)
    }

    func testEscapeOnTheTrayPanelTakesThePopover() {
        let (panel, button) = makePanel()
        let popover = showPopover(from: button)
        panel.cancelOperation(nil)
        spin(0.3)
        assertNothingLeft(popover, panel)
    }

    /// Continoid is not the active app: AppKit never sees a click in another app, the watchdog does.
    func testClickInAnotherAppClosesThePopover() {
        let (panel, button) = makePanel()
        let popover = showPopover(from: button)
        WindowWatchdog.shared.outsideClick()
        spin(0.5)
        XCTAssertFalse(popover.isShown)
        XCTAssertEqual(visiblePopoverWindows().count, 0)
        XCTAssertTrue(panel.isVisible, "an outside click closes the popover, not the panel")
    }

    func testSwitchingToAnotherAppClosesThePopover() throws {
        let (panel, button) = makePanel()
        let popover = showPopover(from: button)
        // Continoid itself becoming active keeps it.
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                   userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        spin(0.2)
        XCTAssertTrue(popover.isShown)
        let other = try XCTUnwrap(NSWorkspace.shared.runningApplications.first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                   userInfo: [NSWorkspace.applicationUserInfoKey: other])
        spin(0.3)
        XCTAssertFalse(popover.isShown)
        XCTAssertEqual(visiblePopoverWindows().count, 0)
        XCTAssertTrue(panel.isVisible)
    }

    func testPopoverWhoseWindowWentAwayIsClosed() {
        let (panel, button) = makePanel()
        let popover = showPopover(from: button)
        // The window went without telling anyone (as AppKit does when an app hides).
        if let popoverWindow = popover.contentViewController?.view.window { panel.removeChildWindow(popoverWindow) }
        panel.orderOut(nil)
        WindowWatchdog.shared.sweep()
        spin(0.3)
        XCTAssertFalse(popover.isShown)
        XCTAssertEqual(visiblePopoverWindows().count, 0)
    }

    func testSheetEndsBeforeItsWindowCloses() {
        let parent = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 500, height: 400), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        prepareInvisibleTestWindow(parent)
        parent.orderFrontRegardless()
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        prepareInvisibleTestWindow(sheet)
        windows += [parent, sheet]
        parent.beginSheet(sheet)
        spin(0.4)
        ContinoidWindows.close(parent)
        spin(0.4)
        XCTAssertNil(parent.attachedSheet)
        XCTAssertFalse(sheet.isVisible)
        XCTAssertFalse(parent.isVisible)
    }

    func testFadeOutThatNeverFinishesStillOrdersOut() {
        ContinoidWindows.animateAlpha = { _, _, _, _, _ in }
        ContinoidWindows.fadeDeadline = 0.05
        let (panel, _) = makePanel()
        ContinoidWindows.fadeOut(panel)
        XCTAssertTrue(panel.isVisible, "fading")
        spin(0.2)
        XCTAssertFalse(panel.isVisible, "the deadline ordered it out")
    }

    func testLockedScreenHidesAtOnce() {
        ContinoidWindows.animateAlpha = { _, _, _, _, _ in XCTFail("no fade on a locked screen") }
        ContinoidWindows.screenUnavailable = { true }
        let (panel, _) = makePanel()
        ContinoidWindows.fadeOut(panel)
        XCTAssertFalse(panel.isVisible)
    }

    /// The toast race: a toast fading out when the next toast arrives.
    func testShowDuringFadeOutWins() {
        ContinoidWindows.animateAlpha = { [unowned self] window, alpha, _, _, completion in
            pendingFades.append {
                window.alphaValue = alpha
                completion()
            }
        }
        ContinoidWindows.fadeDeadline = 0.1
        let (panel, _) = makePanel()
        ContinoidWindows.fadeOut(panel)
        let staleFadeOut = pendingFades.removeFirst()
        // The next show.
        ContinoidWindows.cancelFade(panel)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        staleFadeOut()
        spin(0.3)
        XCTAssertTrue(panel.isVisible, "an old fade-out hid the new window")
    }

    func testDropToastRapidShowAndHide() {
        ContinoidWindows.animateAlpha = { [unowned self] window, alpha, _, _, completion in
            pendingFades.append {
                window.alphaValue = alpha
                completion()
            }
        }
        ContinoidWindows.fadeDeadline = 0.05
        let toast = DropToastController()
        // Pinned: the machine's own Reduce Motion setting would otherwise pick the path under test.
        toast.reduceMotion = { false }
        toast.screenVisibleFrame = { testOffscreenVisibleFrame }
        for round in 0..<20 {
            toast.show(DropToastModel(text: "Sent \(round)", actions: []), near: nil, seconds: 60)
            if round.isMultiple(of: 3) { pendingFades.forEach { $0() }; pendingFades = [] }
            toast.hide()
            if round.isMultiple(of: 2) { pendingFades.reversed().forEach { $0() }; pendingFades = [] }
        }
        toast.show(DropToastModel(text: "Last", actions: []), near: nil, seconds: 60)
        let pending = pendingFades
        pendingFades = []
        pending.forEach { $0() }
        spin(0.2)
        XCTAssertTrue(toast.panel?.isVisible ?? false, "the last toast was hidden by an older fade")
        XCTAssertEqual(toast.panel?.alphaValue, 1)
        toast.hide()
        spin(0.2)
        XCTAssertFalse(toast.panel?.isVisible ?? true, "the toast stayed after its hide")
        if let panel = toast.panel { windows.append(panel) }
    }

    func testDropToastRapidShowAndHideWithReduceMotion() {
        ContinoidWindows.animateAlpha = { [unowned self] window, alpha, _, _, completion in
            pendingFades.append {
                window.alphaValue = alpha
                completion()
            }
        }
        ContinoidWindows.fadeDeadline = 0.05
        let toast = DropToastController()
        toast.reduceMotion = { true }
        toast.screenVisibleFrame = { testOffscreenVisibleFrame }
        for round in 0..<20 {
            toast.show(DropToastModel(text: "Sent \(round)", actions: []), near: nil, seconds: 60)
            toast.hide()
        }
        toast.show(DropToastModel(text: "Last", actions: []), near: nil, seconds: 60)
        XCTAssertTrue(pendingFades.isEmpty, "Reduce Motion: no fades")
        pendingFades.forEach { $0() }
        spin(0.2)
        XCTAssertTrue(toast.panel?.isVisible ?? false)
        XCTAssertEqual(toast.panel?.alphaValue, 1, "an older hide left the new toast transparent")
        toast.hide()
        XCTAssertFalse(toast.panel?.isVisible ?? true, "the toast stayed after its hide")
        if let panel = toast.panel { windows.append(panel) }
    }

    func testWatchdogOrdersOutAWindowLeftOnScreen() {
        let (panel, _) = makePanel()
        let number = panel.windowNumber
        panel.orderOut(nil)
        WindowWatchdog.shared.windowHidden(panel)
        // The window server keeps drawing it.
        ContinoidWindows.onScreenWindowNumbers = { [number] }
        let watchdog = WindowWatchdog.shared
        watchdog.sweep()
        XCTAssertEqual(repairs, [], "a window just ordered out may still be animating")
        clock = clock.addingTimeInterval(2)
        watchdog.sweep()
        XCTAssertEqual(repairs, ["still_on_screen"])
        XCTAssertEqual(panel.alphaValue, 0, "a stuck window is made transparent")
        clock = clock.addingTimeInterval(2)
        watchdog.sweep()
        XCTAssertEqual(repairs, ["still_on_screen", "resynced"])
        XCTAssertFalse(panel.isVisible)
        ContinoidWindows.onScreenWindowNumbers = { [] }
        clock = clock.addingTimeInterval(2)
        watchdog.sweep()
        XCTAssertEqual(repairs.count, 2, "a window that left the screen is not touched again")
        watchdog.sweep()
        XCTAssertFalse(watchdog.isSweeping, "the watchdog sleeps when nothing is left to check")
    }

    func testWatchdogLeavesWindowsMidAnimationAlone() {
        let (panel, _) = makePanel()
        let number = panel.windowNumber
        panel.orderOut(nil)
        WindowWatchdog.shared.windowHidden(panel)
        ContinoidWindows.onScreenWindowNumbers = { [number] }
        WindowWatchdog.shared.sweep()
        clock = clock.addingTimeInterval(1)
        ContinoidWindows.onScreenWindowNumbers = { [] }
        WindowWatchdog.shared.sweep()
        clock = clock.addingTimeInterval(2)
        WindowWatchdog.shared.sweep()
        XCTAssertEqual(repairs, [])
        XCTAssertEqual(panel.alphaValue, 1)
    }

    func testRapidCloseAndReopenEndsWhereTheLastCallSaid() {
        ContinoidWindows.animateAlpha = { [unowned self] window, alpha, _, _, completion in
            pendingFades.append {
                window.alphaValue = alpha
                completion()
            }
        }
        ContinoidWindows.fadeDeadline = 0.05
        let (panel, button) = makePanel()
        for round in 0..<30 {
            ContinoidWindows.fadeOut(panel)
            if round.isMultiple(of: 4) { pendingFades.forEach { $0() }; pendingFades = [] }
            ContinoidWindows.cancelFade(panel)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        let popover = showPopover(from: button)
        ContinoidWindows.fadeOut(panel)
        XCTAssertFalse(popover.isShown, "the popover goes before the fade")
        spin(0.2)
        pendingFades.forEach { $0() }
        assertNothingLeft(popover, panel)
    }
}
