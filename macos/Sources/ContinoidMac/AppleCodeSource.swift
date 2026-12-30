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

    /// Settings must exercise actual generation, even when its sample has a clear label.
    var modelOnly = false

    func answer(text: String, sender: String?) async -> CodeModelAnswer {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            let availability = Self.availability
            guard availability != .unavailable else { return .failed(.modelMissing) }
            guard !Task.isCancelled else { return .failed(.timeout) }
            let rules = modelOnly ? nil : AppleCodeRules(text)
            if let answer = rules?.decision { return answer }
            guard availability == .available else { return .failed(.unavailable) }
            let result = await AppleCodeGeneration.shared.answer(text: text, sender: sender)
            return rules?.validate(result) ?? result
        }
        #endif
        return .failed(.modelMissing)
    }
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
    private var activeReads = 0
    private var warmedSession: LanguageModelSession?

    private static func makeSession() -> LanguageModelSession {
        LanguageModelSession(instructions: instructions)
    }

    func prewarm() {
        guard activeReads == 0, warmedSession == nil, AppleCodeSource.isAvailable else { return }
        let session = Self.makeSession()
        session.prewarm()
        warmedSession = session
    }

    func discardPrewarm() { warmedSession = nil }

    func answer(text: String, sender: String?) async -> CodeModelAnswer {
        guard !Task.isCancelled else { return .failed(.timeout) }
        guard let data = CodeModelInput.modelInput(text: text, sender: sender) else { return .failed(.unavailable) }
        // Only acquisition of a fresh session is serialized. Foundation Models schedules
        // independent requests, each with its own deadline and no shared conversation.
        activeReads += 1
        defer { activeReads -= 1 }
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
