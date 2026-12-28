import AppKit
import SwiftUI
import XCTest
@testable import ContinoidMac

@MainActor
final class SettingsFooterSmokeTests: XCTestCase {
    func testSidebarFooterButtonsOpenTheirPages() throws {
        _ = NSApplication.shared
        let cases: [(String, CGFloat, SettingsGroup)] = [("", 30, .app), ("updates", 74, .support)]
        for (query, offset, destination) in cases {
            var group = SettingsGroup.devices
            let selection = Binding(get: { group }, set: { group = $0 })
            let host = NSHostingController(rootView: BrandRoot(reduceMotion: true) {
                SettingsWindowView(model: SettingsModel(), actions: SettingsActions(), group: selection, searchQuery: query)
            })
            host.sizingOptions = []
            let window = SettingsWindow.make(content: host, title: "Settings", frameAutosaveName: nil)
            prepareInvisibleTestWindow(window)
            window.setFrameOrigin(testOffscreenVisibleFrame.origin)
            window.setContentSize(NSSize(width: 700, height: 500))
            window.orderFrontRegardless()
            defer { window.orderOut(nil); window.close() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let bounds = host.view.convert(host.view.bounds, to: nil)
            let point = NSPoint(x: bounds.minX + 60, y: bounds.minY + offset)
            try click(point, in: window)
            XCTAssertEqual(group, destination, "search query: \(query)")
        }
    }

    func testShortSidebarScrollsToFooterAfterNavigationRows() throws {
        _ = NSApplication.shared
        var group = SettingsGroup.devices
        let selection = Binding(get: { group }, set: { group = $0 })
        let host = NSHostingController(rootView: BrandRoot(reduceMotion: true) {
            SettingsWindowView(model: SettingsModel(), actions: SettingsActions(), group: selection)
        })
        host.sizingOptions = []
        let window = SettingsWindow.make(content: host, title: "Settings", frameAutosaveName: nil)
        prepareInvisibleTestWindow(window)
        window.setFrameOrigin(testOffscreenVisibleFrame.origin)
        window.contentMinSize = NSSize(width: 700, height: 300)
        window.setContentSize(NSSize(width: 700, height: 300))
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        func scrollViews(in view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap { scrollViews(in: $0) }
        }

        let scroll = try XCTUnwrap(scrollViews(in: host.view).first {
            $0.convert($0.bounds, to: nil).midX < 150
        })
        let clip = scroll.contentView
        let document = try XCTUnwrap(scroll.documentView)
        let viewport = clip.convert(clip.bounds, to: nil)
        let bottomOfSidebar = host.view.convert(host.view.bounds, to: nil).minY
        XCTAssertLessThan(viewport.minY - bottomOfSidebar, 20)
        let appPoint = NSPoint(x: viewport.minX + 60, y: viewport.minY + 28)
        try click(appPoint, in: window)
        XCTAssertFalse([.support, .app].contains(group))

        let bottom = document.bounds.height - clip.bounds.height
        XCTAssertGreaterThan(bottom, 0)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.isFlipped ? bottom : 0))
        scroll.reflectScrolledClipView(clip)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        try click(appPoint, in: window)
        XCTAssertEqual(group, .app)
    }

    private func click(_ point: NSPoint, in window: NSWindow) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
}
