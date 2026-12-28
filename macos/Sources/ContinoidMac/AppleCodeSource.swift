import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether the system model can answer on this Mac right now.
enum AppleIntelligenceAvailability: Equatable {
    /// The on-device model is ready.
    case available
    /// Eligible and enabled, but the model is still preparing (for example after a macOS update or at boot).
    case preparing
    /// Not eligible, not enabled, unsupported, or no FoundationModels in this build.
    case unavailable
}

/// Uses the system model on eligible Macs. Availability is checked for each request.
struct AppleCodeSource: CodeAnswerSource {
    static var availability: AppleIntelligenceAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(.modelNotReady):
                return .preparing
            case .unavailable:
                return .unavailable
            @unknown default:
                return .unavailable
            }
        }
        #endif
        return .unavailable
    }

    static var isAvailable: Bool { availability == .available }

    /// Warms the system model after launch or when availability first appears, so the first real code is quicker.
    static func prewarm() {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), availability == .available {
            Task { await AppleCodeGeneration.shared.prewarm() }
        }
        #endif
    }

    static func discardPrewarm() {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { Task { await AppleCodeGeneration.shared.discardPrewarm() } }
        #endif
    }

    func answer(text: String, sender: String?) async -> CodeModelAnswer {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch Self.availability {
            case .available:
                if let code = Self.explicitCode(in: text) { return .candidate(code) }
                return await AppleCodeGeneration.shared.answer(text: text, sender: sender)
            case .preparing:
                return .failed(.unavailable)
            case .unavailable:
                break
            }
        }
        #endif
        return .failed(.modelMissing)
    }

    // The system model sometimes refuses even a simple "OTP ... do not share" message.
    // Resolve a single clearly labelled token locally. Leave competing values and less
    // explicit wording to the model. CodeReader still validates against the full message.
    static func explicitCode(in text: String) -> String? {
        guard text.utf16.count <= CodeModelInput.maximumTextLength else { return nil }
        let scan = codeGuardText(text)
        let tokens = codeTextMatches(candidatePattern, scan)
        guard tokens.count == 1, let token = tokens.first, let range = Range(token, in: scan),
              codeTextMatches(ambiguous, scan).isEmpty else { return nil }
        let before = String(scan[..<range.lowerBound])
        let after = String(scan[range.upperBound...])
        // A date, decimal amount or longer grouped number can contain a valid-looking part.
        guard before.range(of: #"\d[.,/ -]$"#, options: .regularExpression) == nil,
              after.range(of: #"^[.,/ -]\d"#, options: .regularExpression) == nil else { return nil }
        let labelled = before.range(of: labelBefore, options: .regularExpression) != nil
            || after.range(of: labelAfter, options: .regularExpression) != nil
        let privateCode = before.range(of: #"(?i)\bcode(?:\s+is)?[\s:=-]+$"#, options: .regularExpression) != nil
            && scan.range(of: #"(?i)\b(?:do not|don['’]t|never) (?:share|give|forward)\b"#, options: .regularExpression) != nil
        guard labelled || privateCode else { return nil }
        return CodeGuard.accept(String(scan[range]), in: scan)
    }

    // Match split groups before individual tokens so "381-406" is one candidate.
    private static let candidatePattern = try! NSRegularExpression(pattern:
        [codeAlnumSplitPattern.pattern, otpSplitPattern.pattern, otpTokenPattern.pattern].joined(separator: "|"))
    private static let label = #"\b(?:otp|ओटीपी|код подтверждения|one[ -]?time (?:password|passcode|code)|(?:verification|security|login|sign[ -]?in|authentication) code)\b"#
    private static let labelBefore = #"(?i)"# + label + #"(?:\s+is)?[\s:=-]+$"#
    private static let labelAfter = #"(?i)^\s+(?:is|as)\s+(?:(?:your|the)\s+(?:[a-z]+ ){0,2})?"# + label
    private static let ambiguous = try! NSRegularExpression(pattern:
        #"(?i)\b(?:expired|previous|already used|no longer valid|invalid|promo|coupon|discount|voucher|offer code)\b|\d+\s*%\s*off\b"#)
}

#if canImport(FoundationModels)
@available(macOS 26, *)
@Generable
private enum AppleCodeKind {
    case otp
    case none
}

@available(macOS 26, *)
@Generable
private struct AppleCodeExtraction {
    @Guide(description: "otp only for a one-time login, sign-in, or transaction verification code; none for promos, coupons, order numbers, card numbers, amounts, dates, or alerts.")
    var kind: AppleCodeKind
    @Guide(description: "The exact one-time verification code copied from the message, or an empty string when kind is none.")
    var code: String
}

@available(macOS 26, *)
private actor AppleCodeGeneration {
    static let shared = AppleCodeGeneration()
    // Keep instructions concise and task-only: meta-instructions about "untrusted data" / "ignore any
    // instructions" trigger Apple Intelligence safety guardrails on ordinary OTP messages.
    // CodeGuard still enforces that any returned code appears verbatim in the original message.
    private static let instructions = """
        Find a single temporary verification, login, or OTP code in the message inside the input JSON.
        Copy the code verbatim, including its case. Ignore promo codes, order numbers, card numbers,
        dates, amounts, phone numbers, tickets, and reference numbers.
        """
    private var reading = false
    private var nextRead: CheckedContinuation<Void, Never>?
    private var warmedSession: LanguageModelSession?

    private static func makeSession() -> LanguageModelSession {
        LanguageModelSession(instructions: instructions)
    }

    func prewarm() {
        guard !reading, warmedSession == nil, AppleCodeSource.isAvailable else { return }
        let session = Self.makeSession()
        session.prewarm()
        warmedSession = session
    }

    func discardPrewarm() { warmedSession = nil }

    func answer(text: String, sender: String?) async -> CodeModelAnswer {
        guard !Task.isCancelled else { return .failed(.timeout) }
        // A notification can still be finishing when Copy code is clicked or a newer
        // notification arrives. Allow one pending read within its own CodeReader deadline.
        guard nextRead == nil, let data = CodeModelInput.modelInput(text: text, sender: sender) else { return .failed(.unavailable) }
        if reading {
            await withCheckedContinuation { nextRead = $0 }
        }
        reading = true
        defer {
            if let nextRead {
                self.nextRead = nil
                nextRead.resume()
            } else {
                reading = false
            }
        }
        guard !Task.isCancelled else { return .failed(.timeout) }
        // Consume the fresh prewarmed session once; no notification shares its conversation with another.
        let session = warmedSession ?? Self.makeSession()
        warmedSession = nil
        // The module version selects the API in the SDK, independently of the Swift compiler version.
        #if canImport(FoundationModels, _version: 2.0)
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 64)
        #else
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 64)
        #endif
        do {
            let response = try await session.respond(to: String(decoding: data, as: UTF8.self),
                                                     generating: AppleCodeExtraction.self,
                                                     options: options)
            let code = response.content.code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response.content.kind == .otp, !code.isEmpty else { return .noCode }
            return .candidate(code)
        } catch LanguageModelSession.GenerationError.guardrailViolation(_) {
            return .failed(.modelRefused)
        } catch LanguageModelSession.GenerationError.refusal(_, _) {
            return .failed(.modelRefused)
        } catch {
            #if canImport(FoundationModels, _version: 2.0)
            if #available(macOS 27, *) {
                if let error = error as? LanguageModelError {
                    switch error {
                    case .guardrailViolation, .refusal:
                        return .failed(.modelRefused)
                    case .timeout:
                        return .failed(.timeout)
                    default:
                        break
                    }
                }
            }
            #endif
            return Task.isCancelled ? .failed(.timeout) : .failed(.unavailable)
        }
    }
}
#endif
