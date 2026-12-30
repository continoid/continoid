import Foundation

/// A model can refuse to repeat even a plainly labelled OTP. Resolve those locally,
/// and limit less explicit model answers to complete, plausible tokens in this message.
/// CodeReader still checks every result against the entire text, including for mail snippets.
struct AppleCodeRules {
    private let scan: String
    private var eligible = Set<String>()

    /// nil means the system model needs to interpret the wording.
    private(set) var decision: CodeModelAnswer? = .rejected

    init(_ text: String) {
        guard text.utf16.count <= CodeModelInput.maximumTextLength else {
            scan = ""
            return
        }
        scan = codeGuardText(text)
        let authContext = Self.authContext.matches(scan)
        let promotion = Self.promotion.matches(scan)
        var labelled: String?
        for token in codeTextMatches(Self.token, scan) {
            guard let range = Range(token, in: scan),
                  let code = CodeGuard.accept(String(scan[range]), in: scan),
                  !Self.masked.matches(code) else { continue }
            let before = String(scan[..<range.lowerBound])
            let after = String(scan[range.upperBound...])
            guard !Self.excludedBefore.matches(before), !Self.excludedAfter.matches(after) else { continue }

            let explicit = Self.labelBefore.matches(before) || Self.labelAfter.matches(after)
                || Self.purposeBefore.matches(before)
            guard explicit || !promotion else { continue }
            eligible.insert(code)
            if explicit || Self.actionAfter.matches(after)
                || (authContext && (Self.codeBefore.matches(before) || Self.codeAfter.matches(after))) {
                // Repeating the same code (e.g. in a domain footer) is fine.
                // Never pick between two different active codes.
                guard !Self.alternatives.matches(after), labelled == nil || labelled == code else { return }
                labelled = code
            }
        }
        if !eligible.isEmpty { decision = labelled.map(CodeModelAnswer.candidate) }
    }

    /// A hallucination, a masked account or a fragment of a date, card or phone number
    /// must not get through just because CodeGuard can find the characters in the text.
    func validate(_ result: CodeModelAnswer) -> CodeModelAnswer {
        guard case let .candidate(answer) = result else { return result }
        guard let code = CodeGuard.accept(answer, in: scan), eligible.contains(code) else { return .noCode }
        return result
    }

    // Match split groups before individual tokens so "381-406" is one candidate.
    private static let token = try! NSRegularExpression(pattern:
        [codeAlnumSplitPattern.pattern, otpSplitPattern.pattern, otpTokenPattern.pattern].joined(separator: "|"))

    private static let label = #"\b(?:otp|totp|2fa|mfa|one[ -]?time (?:password|passcode|pin|code)|ride pin"#
        + #"|(?:verification|security|log[ -]?in|sign[ -]?in|auth(?:entication)?|2fa|mfa|two[ -]factor|two[ -]step"#
        + #"|password reset|access|delivery) (?:code|pin|passcode)"#
        + #"|ओटीपी|कोड|код подтверждения|код для входа|código de verificación|código de verificação"#
        + #"|code de vérification|bestätigungscode|رمز التحقق)\b"#
    private static let separator = #"\)?(?:\s+(?:is|es|é|est|ist|الخاص بك هو))?[\s:=#\-–—：(\["']+(?:[a-z]{1,2}-)?$"#
    private static let ownership = #"^\s+(?:is|as)\s+(?:(?:your|the)\s+(?:[a-z]+[ -]){0,3})?"#
    private static let labelBefore = regex(label + separator + #"|(?:验证码|驗證碼|認証コード)(?:是|は)?[\s:：]*$"#)
    private static let labelAfter = regex(ownership + label)

    // "OTP for a purchase of Rs. 2,499.00 on card XX1234 is 015621".
    // Require the final "is" or colon in the same clause, never just the closest number.
    private static let purposeBefore = regex(label + #"\s+(?:for|to)\s+(?:[^.!?;\n]|\.(?=\s*\d)){1,140}(?:\s+is\b|:)[\s:#\-]*$"#)
    private static let codeBefore = regex(#"\bcode\b"# + separator)
    private static let codeAfter = regex(ownership + #"code\b"#)
    private static let actionAfter = regex(#"^\s+to\s+(?:log[ -]?in|sign[ -]?in|verify|authenticate|authori[sz]e|reset (?:your )?password)\b"#)
    private static let authContext = regex(
        #"\b(?:do not|don['’]t|never)\s+(?:share|give|forward|disclose)\b|\b(?:expires? in|valid for)\s+\d+\s*(?:min|sec)"#
        + #"|\b(?:verification|otp|2fa|sign[ -]?in|log[ -]?in)\b"#)

    private static let masked = regex(#"^x{2,}\d+$"#)
    private static let promotion = regex(
        #"\b(?:promo|coupon|discount|voucher|offer code|referral code|gift (?:card|code)|meeting id|zoom meeting)\b|\d+\s*%\s*off\b"#)

    // Apply exclusions to each candidate separately. A previous, expired OTP shouldn't
    // suppress a replacement in the same SMS, and "do not share your OTP" is not a negation.
    private static let excludedBefore = regex(
        #"(?:\d[.,/ -]|[$₹€£*]\s*|\b(?:rs\.?|inr|usd|eur|ref(?:erence)?(?: no\.?)?|order|amount|card ending(?: in)?"#
        + #"|call|pnr|txn id|customer id|meeting id|(?:referral|order|gift|promo|zip|area|postal|branch|sort) code)(?:\s+is)?[\s:#-]+)$"#
        + #"|\b(?:not (?:your|the|an?)|old|previous|expired|invalid|already used)\s+(?:[\p{L}]+[ -]){0,3}(?:otp|code|passcode)(?:\s+is)?[\s:=#-]+$"#)
    private static let excludedAfter = regex(
        #"^[.,/ -]\d(?!\d*\s*(?:min|sec))|^[.,;]?\s+(?:(?:this|that|your) (?:code|otp) )?(?:(?:is|has|was)\s+)?"#
        + #"(?:not (?:your|the)|expired|invalid|no longer valid|(?:already )?(?:been )?used|inr|usd|eur)\b"#)
    private static let alternatives = regex(#"^\s*(?:or|and|[,/])\s+(?=[a-z]*\d)[a-z0-9]{4,8}\b"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }
}

private extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
