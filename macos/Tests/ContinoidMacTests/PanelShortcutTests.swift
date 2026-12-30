import AppKit
import SwiftUI
import XCTest
@testable import ContinoidMac

final class PanelShortcutTests: XCTestCase {
    private var phone: PanelModel {
        var model = PanelModel()
        model.state = .connected(deviceID: "phone", peerName: "Phone")
        model.available = Set(ContinoidFeature.allCases)
        model.messagesUnread = 116
        model.phoneNotificationsAvailability = ["phone"]
        model.callMediaEnabled = true
        model.screenPhone = "Phone"
        model.cameraPhone = "Phone"
        return model
    }

    func testOrderRoundTripsIncludingEmptyAndUnknownValues() throws {
        var layout = PanelShortcuts()
        XCTAssertEqual(layout.pinned, [.files, .messages, .screen, .find])
        layout.toggle(.screen)
        layout.toggle(.dnd)
        layout.move(.dnd, by: -1)
        layout.move(.files, by: -1)
        XCTAssertEqual(layout.pinned, [.files, .messages, .dnd, .find])
        XCTAssertEqual(PanelShortcuts(rawValue: layout.rawValue), layout)
        XCTAssertEqual(PanelShortcuts(rawValue: "files,unknown,files,dnd")?.pinned, [.files, .dnd])
        XCTAssertNil(PanelShortcuts(rawValue: "unknown"))
        for shortcut in layout.pinned { layout.toggle(shortcut) }
        XCTAssertEqual(try XCTUnwrap(PanelShortcuts(rawValue: layout.rawValue)).pinned, [])
        XCTAssertEqual(layout.moreGroups(in: phone), PanelShortcut.groups)
    }

    func testReorderAcrossBubbleRowsPreservesOtherPins() throws {
        var layout = try XCTUnwrap(PanelShortcuts(rawValue: "files,messages,lock,calls,link"))
        XCTAssertTrue(layout.move(.link, to: .messages))
        XCTAssertEqual(layout.pinned, [.files, .link, .messages, .lock, .calls])
        XCTAssertTrue(layout.move(.link, to: .calls))
        XCTAssertEqual(layout.pinned, [.files, .messages, .lock, .calls, .link])
        XCTAssertFalse(layout.move(.link, to: .link))
        XCTAssertFalse(layout.move(.screen, to: .calls))
        XCTAssertFalse(layout.move(.link, to: .tray))
        XCTAssertEqual(PanelShortcuts(rawValue: layout.rawValue), layout)
    }

    func testMoreAndFilesCoverAllUnpinnedActions() {
        var layout = PanelShortcuts()
        layout.toggle(.files)
        layout.toggle(.lock)
        layout.toggle(.tray)
        let more = layout.moreGroups(in: phone).flatMap { $0 }
        XCTAssertTrue(more.contains(.files))
        XCTAssertTrue(Set(layout.pinned).isDisjoint(with: more))
        XCTAssertEqual(Set(layout.pinned + more + PanelShortcut.fileActions), Set(PanelShortcut.allCases))
        XCTAssertEqual(more.count, Set(more).count)
        XCTAssertEqual(layout.moreGroups(in: PanelModel()), [[.files]])
        XCTAssertEqual(layout.pinned.filter { $0.isVisible(in: PanelModel()) }, [.tray])
        XCTAssertTrue(layout.pinned.contains(.messages))
    }

    @MainActor func testFilesMenuUsesSelectedPhoneAndOfflineDestinations() throws {
        var model = phone
        model.targetDeviceID = "second"
        var actions = PanelActions()
        var calls: [String] = []
        actions.chooseFile = { calls.append("send") }
        actions.openPhoneFiles = { calls.append($0 ?? "nil") }
        actions.openTray = { calls.append("tray") }
        actions.openTransferHistory = { calls.append("history") }
        func files() throws -> [PopUpMenuItem] {
            let commands = PanelCommands(model: model, actions: actions, trayCount: 7, glance: nil,
                                         toggleGlance: { calls.append($0.rawValue) })
            return try XCTUnwrap(commands.item(.files).submenu).filter { !$0.isSeparator }
        }
        let menu = try files()
        XCTAssertTrue(menu.allSatisfy(\.enabled))
        XCTAssertTrue(menu.contains { $0.title.contains("7") })
        for item in menu { item.action() }
        XCTAssertEqual(calls, ["send", "second", "photos", "tray", "history"])
        model.available.remove(.files)
        XCTAssertEqual(try files().map(\.enabled), [false, false, true, true])
        model = PanelModel()
        calls.removeAll()
        let offline = try files()
        for item in offline { item.action() }
        XCTAssertEqual(calls, ["tray", "history"])
        model.canQueueOfflineFiles = true
        calls.removeAll()
        for item in try files() where item.enabled { item.action() }
        XCTAssertEqual(calls, ["send", "tray", "history"])
    }

    @MainActor func testNativeMoreMenuKeepsSubmenusAndLiveControls() throws {
        var model = phone
        var actions = PanelActions()
        var stopped = false
        var instructed = false
        var quietTarget: String?
        actions.stopFinding = { stopped = true }
        actions.showPhoneQuietInstructions = { _ in instructed = true }
        actions.setPhoneDnd = { id, _, _ in quietTarget = id }
        model.phoneQuietAvailability = ["phone": .ready]
        model.ringing = .phone("Phone")
        model.available.remove(.findDevice)
        func item(_ shortcut: PanelShortcut) -> PopUpMenuItem {
            PanelCommands(model: model, actions: actions, trayCount: 0, glance: nil, toggleGlance: { _ in }).item(shortcut)
        }
        let menu = PopUpMenuPresenter.menu([item(.link), item(.dnd), item(.find)])
        XCTAssertEqual(menu.items[0].submenu?.items.last?.isEnabled, false)
        let dnd = try XCTUnwrap(menu.items[1].submenu)
        dnd.performActionForItem(at: 0)
        XCTAssertEqual(quietTarget, "phone")
        XCTAssertTrue(menu.items[2].isEnabled)
        menu.performActionForItem(at: 2)
        XCTAssertTrue(stopped)
        model.phoneQuietAvailability = ["phone": .disabled]
        item(.silence).action()
        XCTAssertTrue(instructed)
    }

    @MainActor func testPingUsesTheConfiguredShortcutAndExistingAction() {
        XCTAssertEqual(ShortcutAction.ping.defaultKey, "Off")
        var model = phone
        model.shortcutKeys[.ping] = "G"
        model.shortcutShift = true
        var actions = PanelActions()
        var sent = false
        actions.ping = { sent = true }

        let item = PanelCommands(model: model, actions: actions, trayCount: 0, glance: nil,
                                 toggleGlance: { _ in }).item(.ping)
        XCTAssertTrue(item.enabled)
        XCTAssertEqual(item.key, "g")
        XCTAssertEqual(item.modifiers, [.control, .option, .shift])
        item.action()
        XCTAssertTrue(sent)
    }

    @MainActor func testSilenceControlsDistinguishDndFromIndependentRingerModes() throws {
        var model = phone
        model.phoneQuietAvailability = ["phone": .ready]
        var actions = PanelActions()
        var requestedActive: Bool?
        actions.setPhoneSilence = { _, active, _, _ in requestedActive = active }

        let turnOff = L10n.text("action.turnOff", fallback: "Turn Off")
        let restore = L10n.text("quick.silence.restore", fallback: "Restore Ringer")
        let turnOn = L10n.text("quick.silence.onIndefinite", fallback: "Silence Device (Until Turned Off)")
        let cases: [(dnd: Bool, mode: PhoneRingerMode, owned: Bool, silenced: Bool, title: String)] = [
            (true, .silent, false, false, turnOn),
            (true, .silent, true, true, restore),
            (true, .vibrate, false, true, turnOff),
            (false, .silent, false, true, turnOff),
            (false, .vibrate, true, true, restore),
            (false, .normal, false, false, turnOn),
        ]
        for scenario in cases {
            let state = PhoneQuietState(status: PhoneQuietStatusPacket(
                dndAccess: true, dndActive: scenario.dnd, dndOwned: false, dndRemainingMs: nil,
                ringerMode: scenario.mode, silenceOwned: scenario.owned, silenceRemainingMs: nil
            ))
            model.phoneQuietStates = [PhoneQuietDisplay(deviceID: "phone", deviceName: "Phone", state: state)]
            let item = PanelCommands(model: model, actions: actions, trayCount: 0, glance: nil,
                                     toggleGlance: { _ in }).item(.silence)
            XCTAssertEqual(state.isSilenced, scenario.silenced)
            XCTAssertEqual(item.checked, scenario.silenced)
            let first = try XCTUnwrap(item.submenu?.first)
            XCTAssertEqual(first.title, scenario.title)
            requestedActive = nil
            first.action()
            XCTAssertEqual(requestedActive, !scenario.silenced)
        }
    }

    @MainActor func testRetryKeepsPinnedRowsThroughFeatureHandshakeAndRepeatedDrops() throws {
        let layout = try XCTUnwrap(PanelShortcuts(rawValue: "files,messages,lock,calls,link"))
        var connected = phone
        connected.rings = [DeviceRing(id: "phone", deviceID: "phone", name: "Phone", state: .connected,
                                      trusted: true, platform: "android", peer: nil)]
        var retry = connected
        retry.state = .idle
        retry.rings = deviceRings(trusted: [TrustedDeviceInfo(id: "phone", name: "Phone")], peers: [],
                                  connected: [], pairing: .idle,
                                  reconnecting: ["phone": ReconnectDisplay(lastSeen: Date(), struggling: false)])
        // The old feature snapshot may still be present at the first disconnect publication.
        var offline = retry
        offline.rings = deviceRings(trusted: [TrustedDeviceInfo(id: "phone", name: "Phone")], peers: [], state: .idle)
        offline.available = []
        offline.messagesUnread = nil
        offline.phoneNotificationsAvailability = []
        offline.screenPhone = nil
        var handshake = offline
        handshake.state = connected.state
        handshake.rings = connected.rings

        func bar(_ model: PanelModel) -> some View {
            MenuBarPanelSurface {
                QuickActionBar(model: model, actions: PanelActions(), shortcuts: layout, glance: nil,
                               toggleGlance: { _ in }, edit: {}).padding(.horizontal, 12)
            }
        }
        let host = NSHostingController(rootView: bar(connected))
        let size = NSSize(width: StreamPanelView.width, height: 800)
        let height = host.sizeThatFits(in: size).height
        XCTAssertGreaterThan(height, 140)
        for _ in 0..<3 {
            for model in [retry, offline, retry, handshake, connected] {
                host.rootView = bar(model)
                XCTAssertEqual(host.sizeThatFits(in: size).height, height, accuracy: 0.5)
                XCTAssertEqual(layout.pinned.filter { $0.isVisible(in: model) }, layout.pinned)
                XCTAssertEqual(layout.moreGroups(in: model), layout.moreGroups(in: connected))
                let commands = PanelCommands(model: model, actions: PanelActions(), trayCount: 0,
                                             glance: nil, toggleGlance: { _ in })
                XCTAssertEqual(commands.item(.messages).enabled, model.isConnected && model.messagesUnread != nil)
                XCTAssertEqual(commands.item(.lock).enabled, model.isConnected)
                if !model.isConnected {
                    let enabled = PanelShortcut.allCases.filter { commands.item($0).enabled }
                    XCTAssertEqual(Set(enabled), [.files, .tray, .transfers, .macCall])
                }
            }
        }
    }

    @MainActor func testEveryPinCountFitsPanel() throws {
        var layout = try XCTUnwrap(PanelShortcuts(rawValue: ""))
        let proposal = NSSize(width: StreamPanelView.width, height: 1800)
        for count in 0...PanelShortcut.allCases.count {
            if count > 0 { layout.toggle(PanelShortcut.allCases[count - 1]) }
            let bar = QuickActionBar(model: phone, actions: PanelActions(), shortcuts: layout, glance: nil,
                                     toggleGlance: { _ in }, edit: {})
            let size = NSHostingController(rootView: MenuBarPanelSurface { bar.padding(.horizontal, 12) })
                .sizeThatFits(in: proposal)
            XCTAssertLessThan(size.height, 220, "Pin count \(count)")
            XCTAssertEqual(size.width, StreamPanelView.width)
            let editor = PanelShortcutEditor(model: phone, shortcuts: .constant(layout), done: {})
            let editSize = NSHostingController(rootView: MenuBarPanelSurface { editor }).sizeThatFits(in: proposal)
            XCTAssertLessThan(editSize.height, 520)
            XCTAssertEqual(editSize.width, StreamPanelView.width)
        }
    }

    /// Dispatch through the actual panel and scroll view so a control stealing the press fails this test.
    @MainActor func testEditorMouseScrollReorderAndUnpin() throws {
        _ = NSApplication.shared
        let suite = "ShortcutMouse.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "settings.panel.shortcuts"
        let initial = "lock,files,link,calls,messages"
        defaults.set(initial, forKey: key)
        let panel = StatusPanel(contentRect: NSRect(x: -10_000, y: -10_000, width: StreamPanelView.width, height: 493),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        prepareInvisibleTestWindow(panel)
        var model = phone
        model.rings = [DeviceRing(id: "phone", deviceID: "phone", name: "Phone", state: .connected,
                                  trusted: true, platform: "android", peer: nil)]
        let host = NSHostingView(rootView: MenuBarPanelSurface {
            StreamPanelView(model: model, actions: PanelActions())
        }.defaultAppStorage(defaults))
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        func cells(_ view: NSView) -> [ShortcutMouseView] {
            if let cell = view as? ShortcutMouseView { return [cell] }
            return view.subviews.flatMap { cells($0) }
        }
        func nativeButton(_ title: String, in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == title { return button }
            for subview in view.subviews {
                if let button = nativeButton(title, in: subview) { return button }
            }
            return nil
        }
        func cell(_ pin: PanelShortcut) throws -> ShortcutMouseView {
            try XCTUnwrap(cells(host).first { $0.shortcut == pin })
        }
        func center(_ pin: PanelShortcut) throws -> CGPoint {
            let view = try cell(pin)
            XCTAssertGreaterThanOrEqual(view.bounds.intersection(view.visibleRect).height, 44)
            return view.convert(CGPoint(x: view.bounds.midX, y: 22), to: nil)
        }
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        func send(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            panel.sendEvent(try event(type, point))
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        func drag(_ source: PanelShortcut, onto target: PanelShortcut?) throws {
            let start = try center(source)
            let end = try target.map { try center($0) } ?? CGPoint(x: 20, y: 20)
            let session = try XCTUnwrap(cell(source).drag)
            try send(.leftMouseDown, start)
            try send(.leftMouseDragged, CGPoint(x: start.x + 8, y: start.y))
            try send(.leftMouseDragged, end)
            let preview = try XCTUnwrap(session.preview)
            XCTAssertEqual(preview.source, source)
            XCTAssertEqual(preview.target, target)
            try send(.leftMouseUp, end)
            XCTAssertNil(session.preview)
        }

        func click(_ point: CGPoint) throws {
            try send(.leftMouseDown, point)
            try send(.leftMouseUp, point)
        }
        func openEditor() throws {
            // Edit is at the trailing end of the row beneath the two rows of bubbles.
            panel.setContentSize(host.fittingSize)
            try click(CGPoint(x: 329, y: panel.frame.height - 242))
            panel.setContentSize(host.fittingSize)
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            XCTAssertEqual(cells(host).count, 5)
        }

        try openEditor()
        // AppKit rebuilds cursor regions as the pinned rows scroll out of the clip view.
        // Exercise both partially clipped and fully offscreen bubbles, then drag again.
        let first = try cell(.lock)
        let scroll = try XCTUnwrap(first.enclosingScrollView)
        let clip = scroll.contentView
        let bottom = try XCTUnwrap(scroll.documentView).bounds.height - clip.bounds.height
        XCTAssertGreaterThan(bottom, 180)
        for _ in 0..<3 {
            for y in [60, 120, bottom, 120, 60, 0] {
                clip.scroll(to: CGPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(clip)
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
                let visible = first.bounds.intersection(first.visibleRect)
                if y == bottom { XCTAssertTrue(visible.isNull) }
                if y == 60 {
                    XCTAssertGreaterThan(visible.height, 0)
                    XCTAssertLessThan(visible.height, first.bounds.height)
                }
                panel.resetCursorRects()
            }
        }
        XCTAssertEqual(defaults.string(forKey: key), initial)
        let files = try center(.files)
        XCTAssertEqual(try center(.calls).x, (try center(.lock).x + files.x) / 2, accuracy: 0.5)
        XCTAssertEqual(try center(.messages).x, (try center(.link).x + files.x) / 2, accuracy: 0.5)
        try drag(.messages, onto: .files)
        XCTAssertEqual(defaults.string(forKey: key), "lock,messages,files,link,calls")
        try drag(.messages, onto: .calls)
        XCTAssertEqual(defaults.string(forKey: key), initial)
        try drag(.files, onto: .lock)
        XCTAssertEqual(defaults.string(forKey: key), "files,lock,link,calls,messages")
        try drag(.link, onto: nil)
        XCTAssertEqual(defaults.string(forKey: key), "files,lock,link,calls,messages")

        let minus = try center(.calls).applying(CGAffineTransform(translationX: -18, y: 18))
        try click(minus)
        XCTAssertEqual(defaults.string(forKey: key), "files,lock,link,messages")
        XCTAssertEqual(cells(host).count, 4)

        // Calls is now the first unpinned action in More Actions.
        try click(CGPoint(x: 30, y: panel.frame.height - 205))
        XCTAssertEqual(defaults.string(forKey: key), "files,lock,link,messages,calls")
        // Native buttons track synchronously; a SwiftUI-rendered button needs both mouse events sent to the panel.
        if let done = nativeButton(L10n.text("action.done", fallback: "Done"), in: host) {
            done.performClick(nil)
        } else {
            let done = CGPoint(x: panel.frame.width - 46, y: 24)
            // The SwiftUI host can contain a private native button that tracks the release in its own event loop.
            NSApp.postEvent(try event(.leftMouseUp, done), atStart: true)
            try click(done)
        }
        let deadline = Date().addingTimeInterval(2)
        while !cells(host).isEmpty && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(cells(host).isEmpty)
        try openEditor()
        XCTAssertLessThan(try center(.messages).x, try center(.calls).x)
        try drag(.calls, onto: .messages)
        XCTAssertEqual(defaults.string(forKey: key), "files,lock,link,calls,messages")
    }

    @MainActor func testCommandShortcutsShowModifiersInMenusAndTooltips() throws {
        var model = phone
        model.shortcutKeys = [.clipboard: "C", .link: "L", .call: "Off"]
        model.shortcutShift = false

        let commands = PanelCommands(model: model, actions: PanelActions(), trayCount: 0, glance: nil, toggleGlance: { _ in })
        let pingItem = commands.item(.ping)
        XCTAssertEqual(pingItem.key, "", "Ping has no keyboard shortcut")
        XCTAssertEqual(pingItem.modifiers, [])
        XCTAssertFalse(pingItem.help?.contains("\u{2303}") == true, "Ping has no keyboard shortcut in its tooltip")

        let linkItem = commands.item(.link)
        let copiedLinkItem = try XCTUnwrap(linkItem.submenu?.first)
        XCTAssertEqual(copiedLinkItem.key, "l")
        XCTAssertEqual(copiedLinkItem.modifiers, [.control, .option])

        let menu = PopUpMenuPresenter.menu([linkItem, pingItem])
        XCTAssertEqual(menu.items[0].submenu?.items.first?.keyEquivalent, "l")
        XCTAssertEqual(menu.items[0].submenu?.items.first?.keyEquivalentModifierMask, [.control, .option])
        XCTAssertEqual(menu.items[1].keyEquivalent, "")
        XCTAssertEqual(menu.items[1].keyEquivalentModifierMask, [])

        XCTAssertEqual(model.helpWithShortcut("Send the clipboard", for: .clipboard), "Send the clipboard (\u{2303}\u{2325}C)")

        model.shortcutShift = true
        let shiftedCommands = PanelCommands(model: model, actions: PanelActions(), trayCount: 0, glance: nil, toggleGlance: { _ in })
        let shiftedLink = try XCTUnwrap(shiftedCommands.item(.link).submenu?.first)
        XCTAssertEqual(shiftedLink.key, "l")
        XCTAssertEqual(shiftedLink.modifiers, [.control, .option, .shift])
        let shiftedPing = shiftedCommands.item(.ping)
        XCTAssertEqual(shiftedPing.key, "")
        XCTAssertEqual(shiftedPing.modifiers, [])
        XCTAssertEqual(model.helpWithShortcut("Send the clipboard", for: .clipboard), "Send the clipboard (\u{2303}\u{2325}\u{21E7}C)")

        model.shortcutKeys = [.clipboard: "Off", .link: "Off", .call: "Off"]
        let offCommands = PanelCommands(model: model, actions: PanelActions(), trayCount: 0, glance: nil, toggleGlance: { _ in })
        XCTAssertEqual(offCommands.item(.ping).key, "")
        XCTAssertEqual(offCommands.item(.ping).modifiers, [])
        XCTAssertEqual(offCommands.item(.link).submenu?.first?.key, "")
        XCTAssertEqual(offCommands.item(.link).submenu?.first?.modifiers, [])
        XCTAssertEqual(model.helpWithShortcut("Send the clipboard", for: .clipboard), "Send the clipboard")
    }
}
