import AppKit
import SwiftUI
import XCTest
@testable import ContinoidMac

@MainActor
final class MacInteractionTests: XCTestCase {
    private final class CursorProbe: NSView {
        var viewport = NSRect.zero
        var registered: [(NSRect, NSCursor)] = []
        override var visibleRect: NSRect { viewport }
        override func addCursorRect(_ rect: NSRect, cursor: NSCursor) {
            registered.append((rect, cursor))
        }
    }

    func testCursorRectOnlyCoversVisiblePartOfControl() {
        _ = NSApplication.shared
        let probe = CursorProbe(frame: NSRect(x: 0, y: 0, width: 100, height: 44))
        probe.viewport = NSRect(x: -50, y: 12, width: 400, height: 100)
        probe.registerVisibleCursor(.pointingHand, in: NSRect(x: 10, y: 0, width: 80, height: 44))
        XCTAssertEqual(probe.registered.first?.0, NSRect(x: 10, y: 12, width: 80, height: 32))
        XCTAssertEqual(probe.registered.first?.1, NSCursor.pointingHand)
        probe.viewport = NSRect(x: 0, y: 60, width: 100, height: 40)
        probe.registerVisibleCursor(.openHand)
        probe.viewport = .null
        probe.registerVisibleCursor(.pointingHand)
        XCTAssertEqual(probe.registered.count, 1)
    }

    private func withWindow<V: View>(_ content: V, test: (NSWindow) throws -> Void) rethrows {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 360, height: 80),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BrandRoot(reduceMotion: true) { content })
        prepareInvisibleTestWindow(window)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try test(window)
    }

    private func click(_ window: NSWindow, x: CGFloat, y: CGFloat? = nil) throws {
        let point = CGPoint(x: x, y: y ?? window.contentLayoutRect.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.035))
        }
    }

    func testSetupToggleRestoresIgnoredAnswersAndCanBeDeselected() throws {
        let bundle = try XCTUnwrap(SetupBundles.all.first { $0.id == "remote" })
        var picked: Set<String> = ["remote", "clipboard"]
        var ignored: Set<String> = ["remote", "mac_actions", "clipboard"]
        let toggle = SetupBundleToggle(bundle: bundle,
                                       picked: Binding(get: { picked }, set: { picked = $0 }),
                                       ignored: Binding(get: { ignored }, set: { ignored = $0 }))
        try withWindow(toggle) { try click($0, x: $0.contentLayoutRect.midX) }
        XCTAssertEqual(picked, ["remote", "clipboard"])
        XCTAssertEqual(ignored, ["clipboard"])
        try withWindow(toggle) { try click($0, x: $0.contentLayoutRect.midX) }
        XCTAssertEqual(picked, ["clipboard"])
    }

    func testRevokeAccessOpensTheSelectedPermissionPage() throws {
        for permission in SetupPermission.allCases {
            var opened: [URL] = []
            let button = RevokeAccessButton(permission: permission) { opened.append($0) }
            try withWindow(button) { window in
                try click(window, x: window.contentLayoutRect.midX)
                XCTAssertEqual(opened, [permission.settingsURL], permission.rawValue)
            }
        }
    }

    func testSettingsLabelTogglesOnceAndDisabledRowDoesNothing() throws {
        var changes: [Bool] = []
        let row = SettingsToggle(title: "Option", isOn: false) { changes.append($0) }
        try withWindow(row) { window in
            try click(window, x: 20)
            XCTAssertEqual(changes, [true])
            try click(window, x: 200)
            XCTAssertEqual(changes, [true, true])
        }
        try withWindow(row.disabled(true)) { window in
            try click(window, x: 20)
            XCTAssertEqual(changes, [true, true])
        }
    }

    func testSettingsSubtitleAndTitleBothForwardClicks() throws {
        var changes: [Bool] = []
        let row = SettingsToggle(title: "Option", subtitle: "Description", info: "More information", isOn: true) { changes.append($0) }
        try withWindow(row) { window in
            let mid = window.contentLayoutRect.midY
            try click(window, x: 20, y: mid + 8)
            XCTAssertEqual(changes, [false])
            try click(window, x: 20, y: mid - 8)
            XCTAssertEqual(changes, [false, false])
        }
    }

    func testSecondaryControlDoesNotTriggerRowAction() throws {
        var primary = 0
        var secondary = 0
        let anchor = MenuAnchor()
        let row = HStack {
            Button { secondary += 1 } label: {
                Image(systemName: "info.circle").frame(width: 24, height: 24)
            }
            .buttonStyle(MacActionStyle())
            .background(MenuAnchorView(anchor: anchor))
            Spacer()
        }
        .frame(height: 44)
        .macSwitchRow(isOn: false) { _ in primary += 1 }
        try withWindow(row) { window in
            let button = try XCTUnwrap(anchor.view)
            let frame = button.convert(button.bounds, to: nil)
            try click(window, x: frame.midX, y: frame.midY)
            XCTAssertEqual(secondary, 1)
            XCTAssertEqual(primary, 0)
            try click(window, x: 150)
            XCTAssertEqual(primary, 1)
            XCTAssertEqual(secondary, 1)
        }
    }

    func testDisclosureCanBeOpenedAndClosedAtFarEndOfLabel() throws {
        var expanded = false
        let group = DisclosureGroup(isExpanded: Binding(get: { expanded }, set: { expanded = $0 })) {
            Text("Details")
        } label: { Text("More") }
        .disclosureGroupStyle(MacDisclosureStyle())
        .frame(maxHeight: .infinity, alignment: .top)
        try withWindow(group) { window in
            try click(window, x: 320, y: 64)
            XCTAssertTrue(expanded)
            try click(window, x: 320, y: 64)
            XCTAssertFalse(expanded)
        }
    }
}
