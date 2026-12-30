import AppKit
import SwiftUI
import UserNotifications
import XCTest
@testable import ContinoidMac

@MainActor
final class MirroredNotificationsTests: XCTestCase {
    func testMirroredPreviewMasksLiteralAndSplitCodes() {
        let message = "Your code is 482 913. Use 482-913 or 482913."
        XCTAssertEqual(mirroredMessagePreview(message, hiding: nil), message)
        XCTAssertEqual(mirroredMessagePreview(message, hiding: "482913"), "Your code is ••••. Use •••• or ••••.")
        XCTAssertEqual(mirroredMessagePreview("Your code is Ab1-234", hiding: "aB1234"), "Your code is ••••")
    }

    func testMirroredPreviewMasksOriginalCodeFormattingWithoutChangingAmounts() {
        let text = "₹१२३४. OTP: ०३७\u{2011}४६१, ٠٣٧\u{200b}٤٦١, ０３７\u{202f}４６１, 037461."
        XCTAssertEqual(mirroredMessagePreview(text, hiding: "037461"), "₹१२३४. OTP: ••••, ••••, ••••, ••••.")
    }

    func testNativeAppAlertsKeepTheirPresentationOptions() {
        let content = UNMutableNotificationContent()
        XCTAssertEqual(notificationPresentationOptions(for: content), [.banner, .list, .sound])
        content.interruptionLevel = .passive
        XCTAssertEqual(notificationPresentationOptions(for: content), [.list])
    }

    func testBannerGrowsForAllActionRows() throws {
        let remoteActions = zip("abcd", ["Mark as read", "Archive", "Delete", "Mute"]).map { token, title in
            RemoteNotificationActionPayload(actionToken: String(repeating: String(token), count: 64), title: title, allowsReply: false)
        }
        let actions = mirroredBannerActions(remoteActions, smsReply: true, codeReference: "code")
        XCTAssertEqual(actions.map(\.kind), [.copyCode(reference: "code"), .smsReply] + remoteActions.map {
            .remote(token: $0.actionToken, allowsReply: false)
        })

        let compact = try XCTUnwrap(renderBanner(actions: []))
        let expanded = try XCTUnwrap(renderBanner(actions: actions))
        XCTAssertEqual(expanded.height - compact.height, 2 * 26 + 6 + 10)
    }

    func testThreeEmailActionsShareOneLine() throws {
        let remoteActions = zip("abc", ["Mark as read", "Archive", "Delete"]).map { token, title in
            RemoteNotificationActionPayload(actionToken: String(repeating: String(token), count: 64), title: title, allowsReply: false)
        }
        let actions = mirroredBannerActions(remoteActions, smsReply: false, codeReference: nil)
        XCTAssertEqual(actions.map(\.title), ["Mark as read", "Archive", "Delete"])
        let compact = try XCTUnwrap(renderBanner(actions: []))
        let expanded = try XCTUnwrap(renderBanner(actions: actions))
        XCTAssertEqual(expanded.height - compact.height, 26 + 10, "one row of actions")
    }

    func testAutoCopiedStateIsKeptOnTheSourceBanner() throws {
        var banner = item(actions: [])
        banner.codeCopied = true
        banner.codeCopiedAutomatically = true
        XCTAssertTrue(banner.codeCopiedAutomatically)
        XCTAssertTrue(banner == banner)
        let target = LiveCodeCard(id: "a", code: "482913", sender: "Bank", deviceName: "Phone", receivedAt: Date())
        let remote = RemoteNotificationActionPayload(actionToken: String(repeating: "a", count: 64), title: "Archive", allowsReply: false)
        let actions = mirroredBannerActions([remote], smsReply: false, codeReference: target.id)
        XCTAssertEqual(actions.map(\.kind), [.copyCode(reference: target.id), .remote(token: remote.actionToken, allowsReply: false)])
        let item = NotificationBannerItem(
            id: "code", deviceID: "phone", notificationID: "n", packageName: "com.google.android.gm",
            applicationName: "Gmail", title: "Gmail", subtitle: "Bank", body: "Your code is ••••",
            applicationIconData: nil, isEmail: true, codeReference: target.id, smsThreadID: nil,
            opensConversation: false, actions: actions, eventID: nil,
            codeCopied: true, codeCopiedAutomatically: true, automaticallyCopiedCode: target.code
        )
        XCTAssertEqual(item.codeReference, target.id)
        XCTAssertTrue(item.isEmail)
        XCTAssertTrue(item.codeCopied)
        XCTAssertTrue(item.codeCopiedAutomatically)
        XCTAssertEqual(item.automaticallyCopiedCode, target.code)
        XCTAssertEqual(item.visibleActions.map(\.kind), [.remote(token: remote.actionToken, allowsReply: false)])

        var manual = item
        manual.codeCopied = false
        manual.codeCopiedAutomatically = false
        manual.automaticallyCopiedCode = nil
        XCTAssertEqual(manual.visibleActions, actions)
        let ordinaryHeight = try XCTUnwrap(renderBanner(item: manual)).height
        let autoCopiedHeight = try XCTUnwrap(renderBanner(item: item)).height
        XCTAssertGreaterThan(autoCopiedHeight, ordinaryHeight, "the copied code gets its own row")
    }

    func testSmsReplyReplacesAndroidInlineReplyAndInvalidActionsAreIgnored() {
        let reply = RemoteNotificationActionPayload(actionToken: String(repeating: "a", count: 64), title: "Android reply", allowsReply: true)
        let read = RemoteNotificationActionPayload(actionToken: String(repeating: "b", count: 64), title: "Mark as read", allowsReply: false)
        let invalid = RemoteNotificationActionPayload(actionToken: "bad-token", title: "Invalid", allowsReply: false)
        XCTAssertEqual(mirroredBannerActions([reply, read, invalid, read], smsReply: true, codeReference: nil).map(\.kind),
                       [.smsReply, .remote(token: read.actionToken, allowsReply: false)])
        XCTAssertTrue(mirroredBannerActions([reply], smsReply: false, codeReference: nil)[0].allowsReply)
    }

    private func makeBannerController() -> NotificationBannerWindowController {
        let controller = NotificationBannerWindowController()
        controller.screenVisibleFrame = { testOffscreenVisibleFrame }
        return controller
    }

    func testBannerUpdatesInPlaceAndRepostsCannotReopenIt() throws {
        _ = NSApplication.shared
        let savedUnavailable = ContinoidWindows.screenUnavailable
        ContinoidWindows.screenUnavailable = { false }
        let controller = makeBannerController()
        defer {
            controller.hideAll()
            ContinoidWindows.screenUnavailable = savedUnavailable
        }
        let original = item()
        XCTAssertTrue(controller.show(original, alert: true))
        let panel = try XCTUnwrap(controller.visiblePanels.first)
        XCTAssertFalse(controller.show(original, alert: false))
        let actions = mirroredBannerActions([], smsReply: true, codeReference: nil)
        XCTAssertTrue(controller.show(item(actions: actions), alert: false))
        XCTAssertEqual(controller.visiblePanels, [panel])
        controller.removeAll(deviceID: "phone")
        XCTAssertTrue(controller.visiblePanels.isEmpty)
        XCTAssertFalse(controller.show(original, alert: false))
        ContinoidWindows.screenUnavailable = { true }
        XCTAssertFalse(controller.show(original, alert: true))
        XCTAssertTrue(controller.visiblePanels.isEmpty)
    }

    func testCopyFailureKeepsTheBannerAndSuccessClosesIt() throws {
        _ = NSApplication.shared
        let savedUnavailable = ContinoidWindows.screenUnavailable
        ContinoidWindows.screenUnavailable = { false }
        let controller = makeBannerController()
        defer {
            controller.hideAll()
            ContinoidWindows.screenUnavailable = savedUnavailable
        }
        let banner = item(codeReference: "current")
        XCTAssertTrue(controller.show(banner, alert: true))
        let panel = try XCTUnwrap(controller.visiblePanels.first)
        var attempted: [String] = []
        controller.onCopyCode = { reference in attempted.append(reference); return false }
        controller.copyCode("replaced", from: banner.id)
        XCTAssertTrue(attempted.isEmpty)
        controller.copyCode("current", from: banner.id)
        XCTAssertEqual(attempted, ["current"])
        XCTAssertEqual(controller.visiblePanels, [panel])
        controller.onCopyCode = { _ in true }
        controller.copyCode("current", from: banner.id)
        XCTAssertTrue(controller.visiblePanels.isEmpty)
    }

    func testNewMessageInAnExistingConversationMovesItsBannerToTheTop() throws {
        _ = NSApplication.shared
        let savedUnavailable = ContinoidWindows.screenUnavailable
        ContinoidWindows.screenUnavailable = { false }
        let controller = makeBannerController()
        defer {
            controller.hideAll()
            ContinoidWindows.screenUnavailable = savedUnavailable
        }
        XCTAssertTrue(controller.show(item(id: "alice", body: "Lunch?"), alert: true))
        XCTAssertTrue(controller.show(item(id: "bob", body: "Call me"), alert: true))
        let alice = try XCTUnwrap(controller.visiblePanels.last)
        XCTAssertEqual(controller.visiblePanels.count, 2)

        // The new message is the newest alert: it goes on top, instead of polling in underneath Bob's
        // older banner, where the old notification is what the person sees first.
        XCTAssertTrue(controller.show(item(id: "alice", body: "Lunch at one?", eventID: "event-2"), alert: true))
        XCTAssertEqual(controller.visiblePanels.count, 2, "a conversation keeps one banner")
        XCTAssertEqual(controller.visiblePanels.first, alice)
    }

    func testASilentRepostKeepsTheBannerWhereItIs() throws {
        _ = NSApplication.shared
        let savedUnavailable = ContinoidWindows.screenUnavailable
        ContinoidWindows.screenUnavailable = { false }
        let controller = makeBannerController()
        defer {
            controller.hideAll()
            ContinoidWindows.screenUnavailable = savedUnavailable
        }
        XCTAssertTrue(controller.show(item(id: "alice", body: "Lunch?"), alert: true))
        XCTAssertTrue(controller.show(item(id: "bob", body: "Call me"), alert: true))
        let alice = try XCTUnwrap(controller.visiblePanels.last)

        // A repost the phone did not mark as a new message (progress, a reaction, a rename) changes the
        // content in place and must not shuffle the stack the person is reading.
        XCTAssertTrue(controller.show(item(id: "alice", body: "Lunch? (edited)"), alert: false))
        XCTAssertEqual(controller.visiblePanels.last, alice)
    }

    private func item(id: String = "banner", body: String = "On my way", eventID: String? = nil,
                      codeReference: String? = nil, actions: [NotificationBannerAction] = []) -> NotificationBannerItem {
        NotificationBannerItem(id: id, deviceID: "phone", notificationID: "notification",
                               packageName: "com.google.android.apps.messaging", applicationName: "Messages",
                               title: "Messages", subtitle: "Alice", body: body, applicationIconData: nil,
                               isEmail: false, codeReference: codeReference, smsThreadID: 7, opensConversation: true,
                               actions: actions, eventID: eventID)
    }

    private func renderBanner(actions: [NotificationBannerAction]) -> CGImage? {
        renderBanner(item: item(actions: actions))
    }

    private func renderBanner(item: NotificationBannerItem) -> CGImage? {
        let view = NotificationBannerView(item: item, onHover: { _ in }, onDismiss: {}, onClick: {},
                                          onAction: { _, _ in }, onReply: {})
        let renderer = ImageRenderer(content: BrandRoot(reduceMotion: true) { view }.environment(\.snapshotRendering, true))
        return renderer.cgImage
    }
}
