import Foundation

/*
 * Decline incoming call with SMS (`call_decline_sms_draft1`, docs/protocol.md).
 * Numbers and message bodies are never logged.
 */

let callDeclineSmsFeatureKey = "call_decline_sms_draft1"
let phoneLinksOpenFeatureKey = "phone_links_open_draft1"

enum CallDeclineSmsKinds {
    static let request = "calls.decline_sms"
    static let result = "calls.decline_sms_result"
}

enum CallDeclineSmsLimits {
    static let requestBytes = 1_024
    static let resultBytes = 512
    static let notificationIDMax = 512
    static let messageMaxChars = 320
}

enum CallDeclineSmsRefusal: String, Equatable {
    case disabled
    case notFound = "not_found"
    case permissionRequired = "permission_required"
    case noNumber = "no_number"
    case failed
}

struct CallDeclineSmsRequest: Equatable {
    let requestId: String
    let notificationId: String
    let message: String

    func encoded() -> Data? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isCanonicalProtocolUUID(requestId) != nil,
              !notificationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              notificationId.count <= CallDeclineSmsLimits.notificationIDMax,
              !trimmed.isEmpty,
              trimmed.count <= CallDeclineSmsLimits.messageMaxChars else {
            return nil
        }
        let payload: [String: Any] = [
            "version": 1,
            "requestId": requestId.lowercased(),
            "notificationId": notificationId,
            "message": trimmed,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              data.count <= CallDeclineSmsLimits.requestBytes else {
            return nil
        }
        return data
    }
}

struct CallDeclineSmsResult: Equatable {
    let requestId: String
    let notificationId: String
    let declined: Bool
    let smsSent: Bool
    let reason: CallDeclineSmsRefusal?

    static func decode(_ data: Data) -> CallDeclineSmsResult? {
        guard let object = decodeStrictProtocolJSONObject(data, maxBytes: CallDeclineSmsLimits.resultBytes),
              jsonInteger(object["version"]) == 1,
              let requestId = isCanonicalProtocolUUID(object["requestId"]),
              let notificationId = object["notificationId"] as? String,
              !notificationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              notificationId.count <= CallDeclineSmsLimits.notificationIDMax,
              let declined = jsonBool(object["declined"]),
              let smsSent = jsonBool(object["smsSent"]) else {
            return nil
        }
        let reason: CallDeclineSmsRefusal?
        if let raw = object["reason"] as? String {
            reason = CallDeclineSmsRefusal(rawValue: raw) ?? .failed
        } else {
            reason = nil
        }
        return CallDeclineSmsResult(
            requestId: requestId,
            notificationId: notificationId,
            declined: declined,
            smsSent: smsSent,
            reason: reason
        )
    }
}

func callDeclineSmsRefusalStatus(_ result: CallDeclineSmsResult, peerName: String) -> String {
    if result.declined && result.smsSent {
        return L10n.text("callcard.decline_sms.sent", fallback: "Call declined and message sent")
    }
    if result.declined && !result.smsSent {
        return switch result.reason {
        case .noNumber: L10n.text("callcard.decline_sms.no_number", fallback: "Call declined; caller number unavailable")
        case .permissionRequired: String(format: L10n.text("callcard.decline_sms.permission", fallback: "Call declined; allow SMS on %@"), peerName)
        default: L10n.text("callcard.decline_sms.sms_failed", fallback: "Call declined; message could not be sent")
        }
    }
    return switch result.reason {
    case .disabled: String(format: L10n.text("callcard.decline_sms.disabled", fallback: "Decline with message is turned off on %@"), peerName)
    case .notFound: L10n.text("callcard.decline_sms.not_found", fallback: "That call is no longer ringing")
    case .permissionRequired: String(format: L10n.text("callcard.decline_sms.permission_call", fallback: "Allow call and SMS access on %@"), peerName)
    case .noNumber: L10n.text("callcard.decline_sms.no_number_only", fallback: "Caller number unavailable")
    default: L10n.text("callcard.decline_sms.failed", fallback: "Could not decline call with message")
    }
}

func defaultDeclineSmsReplies() -> [String] {
    [
        L10n.text("callcard.decline_sms.reply1", fallback: "I\u{2019}ll call you back soon."),
        L10n.text("callcard.decline_sms.reply2", fallback: "In a meeting, can\u{2019}t talk right now."),
        L10n.text("callcard.decline_sms.reply3", fallback: "On my way."),
    ]
}
