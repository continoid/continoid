import Foundation

/*
 * Code text rules shared by every code message, SMS and email alike (Rahul, 2026-10-31: one pipeline, the
 * same model, prompt and guard for both). They came out of the Phase 0 email eval and are source-neutral;
 * on the SMS sets they changed no outcome (outputs/continoid/research/otp-tiny-model/email/sms_shared_rescore.py):
 *
 * - `codeReadText` joins codes flattened from HTML digit boxes ("4 8 2 9 1 3", "6-0-2-7-3-1"); the model and the
 *   guard read the joined text.
 * - `looksLikeCodeText` is the gate before the model: the relay's pre-check after that join, or a split
 *   letters-and-digits code ("7Q3-9XT"). On the Mac we also handle typographic separators,
 *   decimal digits in other scripts and spaces between mixed groups.
 * - `codeGuardText` blanks links and copyright years, so a code found only in a link ("/verify/482913") or
 *   "(c) 2026" is refused by the guard.
 *
 * Refusing codes whose sentence says "expired" was measured too and is NOT shared: it lost 17 SMS codes ("Use
 * 683392 (NOT 679014, that one has EXPIRED)"). It stays in the email pre-check (EmailCodeRules.swift), with the
 * code words and marketing checks that decide whether a mail is worth reading.
 */

private let codeTextEdgeLeft = "(?<![0-9A-Za-z])"
private let codeTextEdgeRight = "(?![0-9A-Za-z])"

private func codeTextRegex(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
}

func codeTextMatches(_ pattern: NSRegularExpression, _ text: String) -> [NSRange] {
    pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
}

/// Replaces each match of `pattern` with what `transform` returns for it (nil keeps the match).
func codeTextReplacing(_ pattern: NSRegularExpression, in text: String, _ transform: (String) -> String?) -> String {
    let source = text as NSString
    var result = ""
    var last = 0
    for range in codeTextMatches(pattern, text) {
        result += source.substring(with: NSRange(location: last, length: range.location - last))
        let match = source.substring(with: range)
        result += transform(match) ?? match
        last = NSMaxRange(range)
    }
    return result + source.substring(from: last)
}

private let codeURLPattern = codeTextRegex(
    "(?:https?://|www\\.)[^\\s<>\"]+|(?<![0-9A-Za-z@.])[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*\\.[A-Za-z]{2,}/[^\\s<>\"]*",
    caseInsensitive: false
)
private let codeCopyrightPattern = codeTextRegex("(?:\u{00A9}|\\(c\\)|copyright)\\s*(?:[0-9]{4}\\s*[-,]\\s*)?[0-9]{4}", caseInsensitive: true)
/// 3 to 8 groups of 1 or 2 digits split by single spaces: "4 8 2 9 1 3", "48 29 13".
private let codeSpacedDigits = codeTextRegex(codeTextEdgeLeft + "[0-9]{1,2}(?: [0-9]{1,2}){2,7}" + codeTextEdgeRight, caseInsensitive: false)
/// 4 to 8 single digits joined by hyphens: "6-0-2-7-3-1" (dates have two-digit parts and stay).
private let codeHyphenDigits = codeTextRegex("(?<![0-9A-Za-z\\-])[0-9](?:-[0-9]){3,7}(?![0-9A-Za-z\\-])", caseInsensitive: false)
/// A split letters-and-digits code, each half with a digit. A 2FA label or validity
/// duration adjacent to a four-digit OTP is not part of the code.
let codeAlnumSplitPattern = codeTextRegex(
    codeTextEdgeLeft + #"(?!(?i:2fa) )(?=[A-Za-z]*[0-9])[0-9A-Za-z]{3,4}[ -]"#
        + #"(?!\d(?i:min|sec)\b)(?=[A-Za-z]*[0-9])[0-9A-Za-z]{3,4}"# + codeTextEdgeRight
)

// Fold decimal digits only, never lookalike letters, fractions or other numeric symbols.
private let localDigits = codeTextRegex(#"[[:Nd:]&&[^0-9]]"#)
// Text renderers insert non-breaking spaces and hyphens or invisible breaks in codes.
// Only normalise separators inside runs. Keep case and line boundaries intact.
private let invisibleBreaks = #"\u200B\u200E\u200F\u2060\uFEFF"#
private let typographicHyphens = #"\u2010-\u2013"#
private let codeFormatting = codeTextRegex(
    #"(?<=[0-9])(?:[\#(invisibleBreaks)]+|\p{Zs}+)(?=[0-9])"#
    + #"|(?<=[a-zA-Z0-9])[\#(typographicHyphens)](?=[a-zA-Z0-9])"#)

/// Normalise presentation before the gate, model and guard so all three see identical tokens.
func codeReadText(_ text: String) -> String {
    let decimal = codeTextReplacing(localDigits, in: text) { $0.first?.wholeNumberValue.map(String.init) }
    let formatted = codeTextReplacing(codeFormatting, in: decimal) { match in
        if match.first?.isWhitespace == true { return " " }
        return match.first?.isPunctuation == true ? "-" : ""
    }
    let spaced = codeTextReplacing(codeSpacedDigits, in: formatted) { match in
        let digits = match.replacingOccurrences(of: " ", with: "")
        return (4...8).contains(digits.count) ? digits : nil
    }
    return codeTextReplacing(codeHyphenDigits, in: spaced) { $0.replacingOccurrences(of: "-", with: "") }
}

/// Match the detected code in the original preview without changing other digits or spacing.
func codeMaskPattern(_ code: String, in text: String) -> String {
    var variants: [Int: Set<Character>] = [:]
    for scalar in text.unicodeScalars where !scalar.isASCII && scalar.properties.generalCategory == .decimalNumber {
        if let value = Character(scalar).wholeNumberValue { variants[value, default: []].insert(Character(scalar)) }
    }
    return code.map { character in
        if let value = character.wholeNumberValue, let digits = variants[value] {
            return "[\(character)\(String(digits))]"
        }
        return NSRegularExpression.escapedPattern(for: String(character))
    }.joined(separator: #"[\s\#(invisibleBreaks)\#(typographicHyphens)-]*"#)
}

/// Links and copyright years replaced by spaces of the same length (UTF-16), so offsets stay.
func codeGuardText(_ text: String) -> String {
    let blank: (String) -> String? = { String(repeating: " ", count: ($0 as NSString).length) }
    return codeTextReplacing(codeCopyrightPattern, in: codeTextReplacing(codeURLPattern, in: text, blank), blank)
}

/// The gate before the model, for SMS and mail alike (on joined text).
func looksLikeCodeText(_ text: String) -> Bool {
    looksLikeOtpTraffic(text) || codeAlnumSplitPattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
}
