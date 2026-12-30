import Foundation

/*
 * Codes from messages (edition): finds a one-time code in an SMS the phone forwarded, so the Mac can
 * adds a Copy code action to its notification. The model runs on the Mac.
 * The guard only accepts codes that appear in the message and have a plausible shape.
 * A refusal, error or timeout shows the ordinary notification.
 *
 * Message text and codes are never logged, whatever Settings > Privacy > Logging says.
 */

/// Accepts the model's code only if it appears in the message as a whole token and looks like a code.
/// Can only refuse; it never finds a code itself. Same rule as `strict_guard` in the model research
/// (outputs/continoid/research/otp-tiny-model/common.py) and Android's CodeGuard.
enum CodeGuard {
    /// The code to show and copy (separators and a short prefix such as "G-" removed, letter case as in
    /// the message), or nil to fall back to the plain notification.
    ///
    /// Rules:
    /// - a leading prefix of one or two letters ("G-482913") is dropped; every remaining part (split on
    ///   spaces and hyphens) contains a digit, and when there are several parts each has at least three
    ///   characters ("482 913", not "30-10-26");
    /// - the code is 4 to 8 letters or digits in all;
    /// - the answer is in the message literally, as a whole token (any letter case), or the message
    ///   has a split token ("482 913", "PP-301842") whose groups each have 3 or more characters and a
    ///   digit, and which equals the answer once its separators are removed. A space or hyphen is never
    ///   allowed between any two characters, so "5minMe" does not match "5 min me".
    static func accept(_ answer: String?, in text: String) -> String? {
        guard var raw = answer?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw.count <= 24 else { return nil }
        var parts = raw.split(whereSeparator: isSeparator).map(String.init)
        if parts.count > 1, isShortPrefix(parts[0]) {
            parts.removeFirst()
            raw = String(raw.drop(while: { !isSeparator($0) }).drop(while: isSeparator))
        }
        guard !parts.isEmpty, parts.allSatisfy({ $0.contains(where: \.isASCIIDigit) }) else { return nil }
        guard parts.count == 1 || parts.allSatisfy({ $0.count >= 3 }) else { return nil }
        let core = parts.joined()
        guard (4...8).contains(core.count), core.allSatisfy(\.isASCIIAlphanumeric) else { return nil }
        let whole = NSRange(text.startIndex..., in: text)

        // 1. Literally in the message, as a whole token.
        if let literal = try? NSRegularExpression(pattern: tokenEdgeLeft + NSRegularExpression.escapedPattern(for: raw) + tokenEdgeRight, options: [.caseInsensitive]),
           let match = literal.firstMatch(in: text, range: whole), let range = Range(match.range, in: text) {
            return String(text[range].filter(\.isASCIIAlphanumeric))
        }

        // 2. A split token in the message whose groups, joined, are the answer.
        let wanted = core.uppercased()
        for match in splitToken.matches(in: text, range: whole) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let token = String(text[range])
            guard token.contains(where: isSeparator) else { continue }
            var groups = token.split(whereSeparator: isSeparator).map(String.init)
            var prefix = ""
            if isShortPrefix(groups[0]) { prefix = groups.removeFirst().uppercased() }
            guard !groups.isEmpty, groups.allSatisfy({ $0.contains(where: \.isASCIIDigit) }) else { continue }
            let joined = groups.joined()
            if wanted == joined.uppercased() || wanted == prefix + joined.uppercased() {
                return joined
            }
        }
        return nil
    }

    private static func isSeparator(_ character: Character) -> Bool { character == " " || character == "-" || character.isWhitespace }

    private static func isShortPrefix(_ part: String) -> Bool { (1...2).contains(part.count) && part.allSatisfy(\.isASCIILetter) }

    private static let tokenEdgeLeft = "(?<![0-9A-Za-z])"
    private static let tokenEdgeRight = "(?![0-9A-Za-z])"
    /// 3 or more letters or digits with at least one digit.
    private static let digitGroup = "(?=[0-9A-Za-z]*[0-9])[0-9A-Za-z]{3,}"
    /// A lookahead, so overlapping candidates are all tried: an optional 1 or 2 letter prefix, then
    /// digit groups joined by one space or hyphen each.
    private static let splitToken = try! NSRegularExpression(
        pattern: "(?=" + tokenEdgeLeft + "((?:[A-Za-z]{1,2}[ \\-])?" + digitGroup + "(?:[ \\-]" + digitGroup + ")*)" + tokenEdgeRight + ")"
    )
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
    var isASCIILetter: Bool { isASCII && isLetter }
    var isASCIIAlphanumeric: Bool { isASCIIDigit || isASCIILetter }
}

/// The relay's cheap pre-check, applied here first so plain messages never leave the Mac: a whole
/// token of 4 to 10 letters or digits with a digit in it, or two digit groups split by one space or
/// hyphen. Same rule as the Android test screen.
func looksLikeOtpTraffic(_ text: String) -> Bool {
    let range = NSRange(text.startIndex..., in: text)
    return otpTokenPattern.firstMatch(in: text, range: range) != nil || otpSplitPattern.firstMatch(in: text, range: range) != nil
}

let otpTokenPattern = try! NSRegularExpression(pattern: "(?<![0-9A-Za-z])(?=[0-9A-Za-z]*[0-9])[0-9A-Za-z]{4,10}(?![0-9A-Za-z])")
let otpSplitPattern = try! NSRegularExpression(pattern: "(?<![0-9A-Za-z])[0-9]{2,5}[ -][0-9]{2,5}(?![0-9A-Za-z])")

/// Android packages that are SMS apps, for phones that do not yet say which app is the default.
let knownSmsPackages: Set<String> = [
    "com.google.android.apps.messaging",
    "com.android.mms",
    "com.android.messaging",
    "com.samsung.android.messaging",
    "com.oneplus.mms",
    "com.oplus.mms",
    "com.coloros.mms",
    "com.miui.mms",
    "com.motorola.messaging",
    "com.truecaller",
]

/// The four mail apps whose notifications may carry a code (email_codes_draft1, docs/codes-from-email.md):
/// Gmail, Outlook, Proton Mail and Spark. Only these, never other apps in the email category.
let knownMailPackages: Set<String> = [
    "com.google.android.gm",
    "com.microsoft.office.outlook",
    "ch.protonmail.android",
    "com.readdle.spark",
]

/// What the code reader may look at in one forwarded notification, and which text it reads.
enum CodeCandidate: Equatable {
    /// A text message: the notification text or its matching expanded SMS.
    case sms(String)
    /// A mail-app notification: the phone's `preview` if present, else the notification text.
    case email(String)

    var text: String {
        switch self {
        case let .sms(text), let .email(text): text
        }
    }

    var isEmail: Bool {
        if case .email = self { return true }
        return false
    }
}

/// Whether a forwarded notification is a message the code reader may look at.
func isCodeCandidate(packageName: String, smsDefaultApp: Bool?, redacted: Bool?, text: String,
                     emailApp: Bool? = nil, preview: String? = nil, emailCodes: Bool = false) -> Bool {
    codeCandidate(packageName: packageName, smsDefaultApp: smsDefaultApp, redacted: redacted, text: text,
                  emailApp: emailApp, preview: preview, emailCodes: emailCodes) != nil
}

/// The text to read, or nil when the notification is not a code candidate. Codes from messages being on is
/// checked by the caller; `emailCodes` is its "Also read codes in email" switch.
///
/// A mail notification counts only when the phone marked it `emailApp` (it does so only for the four mail
/// apps and never for a group summary) and, as a second check, its package is one of `knownMailPackages`.
func codeCandidate(packageName: String, smsDefaultApp: Bool?, redacted: Bool?, text: String,
                   emailApp: Bool? = nil, preview: String? = nil, emailCodes: Bool = false,
                   smsCodePreview: String? = nil) -> CodeCandidate? {
    guard redacted != true else { return nil }
    let fromSmsApp = smsDefaultApp ?? knownSmsPackages.contains(packageName)
    if fromSmsApp {
        if smsDefaultApp == true, redacted == false, let smsCodePreview,
           let expanded = readableCodeText(smsCodePreview), let visible = readableCodeText(text) {
            let start = visible.replacingOccurrences(of: #"(?:…|\.\.\.)$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !start.isEmpty, expanded.hasPrefix(start), expanded.count > start.count,
               let joined = smsCodeText(expanded) { return .sms(joined) }
        }
        return smsCodeText(text).map(CodeCandidate.sms)
    }
    guard emailCodes, emailApp == true, knownMailPackages.contains(packageName) else { return nil }
    let source = preview.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? text
    guard let trimmed = readableCodeText(source) else { return nil }
    // The same join as text messages; then the email-only pre-check (EmailCodeRules.swift), which includes the gate.
    let joined = codeReadText(trimmed)
    return emailCodePrecheck(joined) ? .email(joined) : nil
}

/// The conversation's Copy code action and forwarded SMS use the same length check, digit join and gate.
func smsCodeText(_ text: String) -> String? {
    guard let trimmed = readableCodeText(text) else { return nil }
    let joined = codeReadText(trimmed)
    return looksLikeCodeText(joined) ? joined : nil
}

/// Trimmed, non-empty and at most 600 UTF-16 units (including both parts of a surrogate pair). A longer message is never
/// cut (that could drop the code).
private func readableCodeText(_ text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf16.count <= CodeModelInput.maximumTextLength else { return nil }
    return trimmed
}

// MARK: - Model input and output

enum CodeModelInput {
    static let maximumTextLength = 600
    static let maximumSenderLength = 64
    /// The whole read, from receipt to banner, never waits longer than this.
    static let budget: TimeInterval = 2
    /// The JSON supplied to the on-device system model.
    static func modelInput(text: String, sender: String?) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf16.count <= maximumTextLength else { return nil }
        var body: [String: Any] = ["v": 1, "text": trimmed]
        if let sender = sender?.trimmingCharacters(in: .whitespacesAndNewlines), !sender.isEmpty {
            body["sender"] = prefix(sender, utf16Limit: maximumSenderLength)
        }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    /// Whole characters only, at most `utf16Limit` UTF-16 units.
    static func prefix(_ value: String, utf16Limit: Int) -> String {
        var result = ""
        for character in value {
            guard result.utf16.count + character.utf16.count <= utf16Limit else { break }
            result.append(character)
        }
        return result
    }

}

enum CodeReadFailure: String, Equatable, Sendable {
    case timeout, unavailable, invalidResponse = "invalid_response"
    /// The model is not downloaded or has been removed.
    case modelMissing = "model_missing"
    case modelRefused = "model_refused"
}

enum CodeModelAnswer: Equatable, Sendable {
    case candidate(String)
    case noCode
    /// The full message ruled out a code. A shorter mail snippet could hide that context.
    case rejected
    case failed(CodeReadFailure)
}

/// What the Mac shows for one message.
enum CodeReadOutcome: Equatable {
    /// A code that passed the guard.
    case code(String)
    /// The model found no code, or the guard refused its answer.
    case noCode
    case fallback(CodeReadFailure)

    /// For diagnostics: an outcome word, never the code.
    var diagnosticName: String {
        switch self {
        case .code: "found"
        case .noCode: "none"
        case let .fallback(reason): reason.rawValue
        }
    }
}

protocol CodeAnswerSource: Sendable {
    func answer(text: String, sender: String?) async -> CodeModelAnswer
}

/// One message in, one outcome out, within `budget` seconds.
struct CodeReader: Sendable {
    let source: CodeAnswerSource
    var budget: TimeInterval = CodeModelInput.budget

    init(source: CodeAnswerSource, budget: TimeInterval = CodeModelInput.budget) {
        self.source = source
        self.budget = budget
    }

    /// One message, SMS or mail, through the same model, prompt and guard. The guard checks the answer against
    /// the whole message with links and copyright years blanked (`codeGuardText`). A mail that gives no code on
    /// the first read gets up to two more on snippets around its best tokens (`emailModelSnippets`), all inside
    /// one budget; a text message is read once.
    func read(text: String, sender: String?, channel: CodeChannel = .sms) async -> CodeReadOutcome {
        let deadline = Date().addingTimeInterval(budget)
        let guardText = codeGuardText(text)
        let pieces = channel == .email ? [text] + emailModelSnippets(text) : [text]
        for (index, piece) in pieces.enumerated() {
            let left = deadline.timeIntervalSinceNow
            guard left > 0.05 else { return index == 0 ? .fallback(.timeout) : .noCode }
            switch await readOnce(text: piece, sender: sender, budget: left) {
            case let .candidate(code):
                if let accepted = CodeGuard.accept(code, in: guardText) { return .code(accepted) }
            case .noCode:
                continue
            case .rejected:
                return .noCode
            case let .failed(reason):
                return .fallback(reason)
            }
        }
        return .noCode
    }

    private func readOnce(text: String, sender: String?, budget: TimeInterval) async -> CodeModelAnswer {
        // Whichever comes first, the answer or the budget. The engine is not waited for after the
        // budget: the model on this Mac cannot be stopped mid-answer, and the plain notification
        // must not wait for it.
        let race = CodeAnswerRace()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                race.start(continuation, budget: budget) { await source.answer(text: text, sender: sender) }
            }
        } onCancel: {
            race.finish(.failed(.timeout))
        }
    }
}

/// Resumes once, with the first of the answer and the budget, and cancels the other.
private final class CodeAnswerRace: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CodeModelAnswer, Never>?
    private var early: CodeModelAnswer?
    private var done = false
    private var tasks: [Task<Void, Never>] = []

    func start(_ continuation: CheckedContinuation<CodeModelAnswer, Never>, budget: TimeInterval,
               operation: @escaping @Sendable () async -> CodeModelAnswer) {
        lock.lock()
        if done {
            let value = early ?? .failed(.timeout)
            lock.unlock()
            continuation.resume(returning: value)
            return
        }
        self.continuation = continuation
        tasks = [
            Task { self.finish(await operation()) },
            Task {
                try? await Task.sleep(nanoseconds: UInt64(budget * 1_000_000_000))
                self.finish(.failed(.timeout))
            },
        ]
        lock.unlock()
    }

    func finish(_ value: CodeModelAnswer) {
        lock.lock()
        guard !done else { return lock.unlock() }
        done = true
        let waiting = continuation
        continuation = nil
        if waiting == nil { early = value }
        let running = tasks
        tasks = []
        lock.unlock()
        running.forEach { $0.cancel() }
        waiting?.resume(returning: value)
    }
}

// MARK: - Presentation

/// Auto-copy runs only when someone is at this Mac: unlocked, and input in the last two minutes.
func shouldAutoCopyCode(enabled: Bool, screenLocked: Bool, idleSeconds: TimeInterval) -> Bool {
    enabled && !screenLocked && idleSeconds < 120
}

/// The phone's own report of whether Android shows message text to Continoid.
enum CodeAccessStatus: String, Equatable {
    /// Android shows Continoid the full text (companion link, the ADB permission, or Android 14 and older).
    case allowed
    /// Android replaced message text with "Sensitive notification content hidden".
    case hidden
    /// Android 15 or newer and no companion link yet.
    case notLinked = "not_linked"

    /// A phone sends one of these words in `codes.status`; anything else is ignored.
    init?(wire: String) {
        self.init(rawValue: wire)
    }
}

/// The codes.* messages a phone sends this Mac (sms_codes_draft1).
enum CodesWire {
    static let maximumBytes = 1_024

    /// A codes.* plaintext: at most 1,024 bytes, a JSON object of version 1; nil otherwise.
    static func payload(_ data: Data) -> [String: Any]? {
        guard data.count <= maximumBytes, let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              payload["version"] as? Int == 1 else { return nil }
        return payload
    }

    /// codes.advertise_stop: the advertised service to stop. `linked` is for the phone's own screen; this Mac does not read it.
    static func advertiseStop(_ payload: [String: Any]) -> UUID? {
        guard let raw = payload["serviceUuid"] as? String else { return nil }
        return UUID(uuidString: raw)
    }
}
