import AppKit
import SwiftUI
import XCTest
@testable import ContinoidMac

@MainActor
final class MacSearchFieldTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var text = ""
        @Published var focused = false
    }

    private struct Fixture: View {
        @ObservedObject var model: Model

        var body: some View {
            MacSearchField(prompt: "Search", text: $model.text, focused: $model.focused, label: "Search items")
                .padding()
        }
    }

    private func searchField(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField { return field }
        return view.subviews.lazy.compactMap { self.searchField(in: $0) }.first
    }

    func testFocusAndTwoWayEditing() throws {
        _ = NSApplication.shared
        let model = Model()
        let host = NSHostingView(rootView: Fixture(model: model))
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 320, height: 80),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        prepareInvisibleTestWindow(window)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        let settle = { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        settle()
        let field = try XCTUnwrap(searchField(in: host))
        XCTAssertEqual(field.accessibilityLabel(), "Search items")
        window.makeFirstResponder(nil)
        model.focused = true
        settle()
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("Search me", replacementRange: NSRange(location: 0, length: 0))
        settle()
        XCTAssertEqual(model.text, "Search me")
        model.text = ""
        settle()
        XCTAssertTrue(field.stringValue.isEmpty)
        window.makeFirstResponder(nil)
        settle()
        XCTAssertFalse(model.focused)
    }

    func testTransferToolbarAndMessagesToolbarAtMinimumWidth() throws {
        _ = NSApplication.shared
        let transfers = TransfersWindowView(state: TransfersWindowState(), live: TransfersLiveFeed(),
                                            filter: .constant(TransfersFilter()), selection: .constant(nil),
                                            pendingSend: .constant(nil))
        try checkToolbar(transfers, size: TransfersWindowView.minimumSize)
        let messages = MessagesView(model: MessagesScreenshots().model, actions: MessagesActions())
        try checkToolbar(messages, size: CGSize(width: 720, height: 460))
    }

    private func checkToolbar<V: View>(_ content: V, size: NSSize) throws {
        let host = NSHostingController(rootView: BrandRoot(reduceMotion: true) { content })
        host.sizingOptions = []
        let window = ContinoidWindows.makeWindow(NSWindow.self, content: host, title: "Fixture", size: size,
                                                  styleMask: [.titled, .closable, .miniaturizable, .resizable])
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        prepareInvisibleTestWindow(window)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertTrue(toolbar.isVisible)
        XCTAssertGreaterThanOrEqual(toolbar.items.count, 2)
        let root = try XCTUnwrap(window.contentView?.superview)
        let field = try XCTUnwrap(searchField(in: root))
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
        XCTAssertGreaterThan(field.bounds.width, 90)
    }
}
