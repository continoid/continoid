import Foundation
import UserNotifications

let mirroredNotificationCategoryIdentifier = "continoid.android.notification"

func notificationPresentationOptions(for content: UNNotificationContent) -> UNNotificationPresentationOptions {
    content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound]
}

/// Keep a detected code out of the banner and notification history preview.
func mirroredMessagePreview(_ text: String, hiding code: String?) -> String {
    guard let code, !code.isEmpty else { return text }
    let pattern = codeMaskPattern(code, in: text)
    return text.replacingOccurrences(of: pattern, with: "••••", options: [.regularExpression, .caseInsensitive])
}

func mirroredBannerActions(_ remote: [RemoteNotificationActionPayload], smsReply: Bool,
                           codeReference: String?) -> [NotificationBannerAction] {
    var seen = Set<String>()
    var actions = remote.prefix(4).compactMap { action -> NotificationBannerAction? in
        guard !(smsReply && action.allowsReply),
              action.actionToken.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              !action.title.isEmpty, action.title.count <= 64,
              seen.insert(action.actionToken).inserted else { return nil }
        return NotificationBannerAction(id: action.actionToken, title: action.title,
                                        kind: .remote(token: action.actionToken, allowsReply: action.allowsReply))
    }
    if smsReply {
        actions.insert(NotificationBannerAction(id: smsReplyActionIdentifier,
                                               title: L10n.text("sms.reply", fallback: "Reply"), kind: .smsReply), at: 0)
    }
    if let codeReference {
        actions.insert(NotificationBannerAction(id: codeCopyActionIdentifier,
                                               title: L10n.text("codes.copy", fallback: "Copy code"),
                                               kind: .copyCode(reference: codeReference)), at: 0)
    }
    return actions
}
