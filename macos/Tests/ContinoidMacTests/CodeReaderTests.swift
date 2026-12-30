import CoreBluetooth
import Foundation
import XCTest
@testable import ContinoidMac

/// Codes from messages. Messages come only from protocol/test-vectors/otp-samples.json (synthetic).
final class CodeReaderTests: XCTestCase {
    private struct Sample {
        let id: String
        let body: String
        let sender: String
        let codes: [String]
    }

    private var samples: [Sample] = []

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../../protocol/test-vectors/otp-samples.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let list = try XCTUnwrap(root["samples"] as? [[String: Any]])
        samples = list.map {
            Sample(id: $0["id"] as! String, body: $0["body"] as! String, sender: $0["sender"] as! String, codes: $0["code"] as! [String])
        }
        XCTAssertEqual(samples.count, 42)
    }

    private func sample(_ id: String) -> Sample { samples.first { $0.id == id }! }

    func testAppleReadsSyntheticSMSWithinNotificationBudget() async throws {
        try XCTSkipUnless(AppleCodeSource.isAvailable, "Requires a ready system model")
        let reader = CodeReader(source: AppleCodeSource())
        for item in samples {
            let expected = item.codes.first.flatMap { CodeGuard.accept($0, in: item.body) }
            guard let candidate = codeCandidate(packageName: "com.google.android.apps.messaging",
                                                smsDefaultApp: true, redacted: false, text: item.body) else {
                XCTAssertTrue(item.codes.isEmpty, item.id)
                continue
            }
            let outcome = await reader.read(text: candidate.text, sender: item.sender)
            if let expected {
                XCTAssertTrue(outcome == .code(expected), "\(item.id) got \(outcome.diagnosticName)")
            } else if case .code = outcome {
                XCTFail("\(item.id) false positive")
            }
        }
    }

    func testExplicitAppleCodesIncludeWarningsOtherNumbersAndSplitDigits() throws {
        for item in samples where !item.codes.isEmpty {
            let expected = try XCTUnwrap(CodeGuard.accept(item.codes.first, in: item.body))
            XCTAssertEqual(AppleCodeRules(item.body).decision, .candidate(expected), item.id)
        }
        let joined = try XCTUnwrap(smsCodeText(" OTP is 0 4 8 2 9 1 "))
        XCTAssertEqual(AppleCodeRules(joined).decision, .candidate("048291"))
        let split = try XCTUnwrap(smsCodeText("Your sign-in code is 7q3-9XT"))
        XCTAssertEqual(AppleCodeRules(split).decision, .candidate("7q39XT"))
    }

    func testExplicitAppleCodesNeverSelectAmbiguousMessages() {
        for item in samples where item.codes.isEmpty {
            if case .candidate = AppleCodeRules(item.body).decision { XCTFail(item.id) }
        }
        for text in [
            "Your OTP is 123456. Your other OTP is 654321.",
            "Your OTP 123456 has expired.",
            "Your verification code is 2026/12/27.",
            "OTP: 1234.50",
            "123456 is not your OTP.",
            "Use promo code SAVE50 for 50% off. Do not share.",
            "Your verification code is https://example.com/123456",
            "Your OTP: © 2026",
        ] {
            XCTAssertEqual(AppleCodeRules(text).decision, .rejected, text)
        }
    }

    // MARK: Guard

    func testGuardAcceptsEveryExpectedCodeAsWritten() {
        for item in samples where !item.codes.isEmpty {
            for code in item.codes {
                let accepted = CodeGuard.accept(code, in: item.body)
                let expected = code.replacingOccurrences(of: "G-", with: "").filter { $0 != "-" && $0 != " " }
                XCTAssertEqual(accepted, expected, item.id)
            }
        }
    }

    func testGuardRefusesWhatIsNotLiterallyInTheMessage() {
        let otp = sample("otp01").body
        XCTAssertNil(CodeGuard.accept("482914", in: otp), "not in the text")
        XCTAssertNil(CodeGuard.accept("4829", in: otp), "part of a longer token")
        XCTAssertNil(CodeGuard.accept("4417", in: "card ending 44175"), "part of a longer token")
        // The invented code a model gave for the "authentication successful using OTP" notice.
        XCTAssertNil(CodeGuard.accept("123456", in: sample("neg12").body))
        // A live answer with junk after the code (otp26): 17 characters, so it falls back.
        XCTAssertNil(CodeGuard.accept("381-406 4sgLq1p5sV6", in: sample("otp26").body))
    }

    func testGuardRefusesShapesThatAreNotCodes() {
        let text = "Pay 2,499.00 now. Ref ABCDEF and 123 and 12345678901 and token AB12CD34EF56 and SAVE50"
        XCTAssertNil(CodeGuard.accept("2,499.00", in: text))
        XCTAssertNil(CodeGuard.accept("ABCDEF", in: text), "no digit")
        XCTAssertNil(CodeGuard.accept("123", in: text), "too short")
        XCTAssertNil(CodeGuard.accept("12345678901", in: text), "too long")
        XCTAssertNil(CodeGuard.accept("AB12CD34EF56", in: text), "too long")
        XCTAssertNil(CodeGuard.accept(nil, in: text))
        XCTAssertNil(CodeGuard.accept("", in: text))
        XCTAssertNil(CodeGuard.accept("  ", in: text))
        // Shape alone never decides: a promo code that is literally there passes; the model decides it is not a code.
        XCTAssertEqual(CodeGuard.accept("SAVE50", in: text), "SAVE50")
    }

    func testGuardKeepsTheMessagesLetterCaseAndJoinsSeparators() {
        XCTAssertEqual(CodeGuard.accept("ab3de9", in: "Your code is aB3dE9."), "aB3dE9")
        XCTAssertEqual(CodeGuard.accept("441902", in: "Use 441 902 to sign in"), "441902")
        XCTAssertEqual(CodeGuard.accept("441 902", in: "Use 441-902 to sign in"), "441902")
        XCTAssertEqual(CodeGuard.accept("G-739108", in: "G-739108 is your Google verification code."), "739108")
        XCTAssertNil(CodeGuard.accept("ABC-DEF1", in: "Use ABC-DEF1"), "every part needs a digit after the prefix")
    }

    // MARK: Pre-check

    /// The holes the model research found in the old guard (a space or hyphen between any two
    /// characters), and the rest of the stricter rule from otp-tiny-model/common.py.
    func testStrictGuardRefusesWordsAndDatesThatLookLikeCodes() {
        XCTAssertNil(CodeGuard.accept("5minMe", in: "Order #2231 25 min me aa jayega. 5 min me pahunch jayenge."), "\"5 min me\" is three words")
        XCTAssertNil(CodeGuard.accept("30-10-26", in: "Your bill of Rs 499 is due on 30-10-26. Pay now."), "a date: groups shorter than 3")
        XCTAssertNil(CodeGuard.accept("301026", in: "Your bill of Rs 499 is due on 30-10-26. Pay now."), "the joined date is not in the text")
        XCTAssertNil(CodeGuard.accept("4 8 2 9 1 3", in: "Code 4 8 2 9 1 3"), "single-character groups")
        XCTAssertNil(CodeGuard.accept("12 34", in: "Seat 12 34"), "two short groups")
        XCTAssertNil(CodeGuard.accept("48291", in: "Use 48 291 now"), "the text splits it into a short group")
        XCTAssertNil(CodeGuard.accept("123456789", in: "Ref 123456789"), "longer than 8")
        XCTAssertNil(CodeGuard.accept("AB-CDEF", in: "Use AB-CDEF"), "no digit")
    }

    func testStrictGuardAcceptsRealSplitAndPrefixedCodes() {
        XCTAssertEqual(CodeGuard.accept("482913", in: "Your code is 482 913."), "482913")
        XCTAssertEqual(CodeGuard.accept("482 913", in: "Your code is 482 913."), "482913")
        XCTAssertEqual(CodeGuard.accept("591047", in: "OTP: 591-047"), "591047")
        XCTAssertEqual(CodeGuard.accept("PP301842", in: "Passport Seva code PP-301842"), "301842")
        XCTAssertEqual(CodeGuard.accept("301842", in: "Passport Seva code PP-301842"), "301842")
        XCTAssertEqual(CodeGuard.accept("G-482917", in: "G-482917 is your Google verification code."), "482917")
        XCTAssertEqual(CodeGuard.accept("482917", in: "G-482917 is your Google verification code."), "482917")
        XCTAssertEqual(CodeGuard.accept("7392", in: "Zepto login ke liye OTP 7392 hai. Order 25 min me aa jayega."), "7392")
        XCTAssertEqual(CodeGuard.accept("12345678", in: "PIN 12345678"), "12345678", "8 is the longest")
        XCTAssertEqual(CodeGuard.accept("x7Kp92", in: "Code: X7KP92"), "X7KP92", "letter case as in the message")
        XCTAssertEqual(CodeGuard.accept("0042", in: "OTP 0042 for login"), "0042", "leading zeros")
    }

    func testPreCheckFindsLikelyCodeMessages() {
        for item in samples where !item.codes.isEmpty {
            XCTAssertTrue(looksLikeOtpTraffic(item.body), item.id)
        }
        let rejected = samples.filter { $0.codes.isEmpty && !looksLikeOtpTraffic($0.body) }.map(\.id)
        XCTAssertEqual(rejected, ["neg03", "neg05", "neg07", "neg10"])
        XCTAssertFalse(looksLikeOtpTraffic("See you at the station"))
        XCTAssertTrue(looksLikeOtpTraffic("code 59-04"))
    }

    func testCandidatesAreUnhiddenSmsWithSomethingCodeLike() {
        let body = sample("otp01").body
        XCTAssertTrue(isCodeCandidate(packageName: "x.sms", smsDefaultApp: true, redacted: false, text: body))
        XCTAssertFalse(isCodeCandidate(packageName: "x.sms", smsDefaultApp: true, redacted: true, text: body))
        XCTAssertFalse(isCodeCandidate(packageName: "com.whatsapp", smsDefaultApp: false, redacted: nil, text: body))
        // An older phone does not say which app is the SMS app: the known list decides.
        XCTAssertTrue(isCodeCandidate(packageName: "com.google.android.apps.messaging", smsDefaultApp: nil, redacted: nil, text: body))
        XCTAssertFalse(isCodeCandidate(packageName: "com.whatsapp", smsDefaultApp: nil, redacted: nil, text: body))
        XCTAssertFalse(isCodeCandidate(packageName: "x.sms", smsDefaultApp: true, redacted: nil, text: "See you at 5"))
        XCTAssertFalse(isCodeCandidate(packageName: "x.sms", smsDefaultApp: true, redacted: nil, text: String(repeating: "a", count: 600) + " 482913 x"))
        XCTAssertFalse(isCodeCandidate(packageName: "x.sms", smsDefaultApp: true, redacted: nil, text: "   "))
    }

    // MARK: Reader

    private struct FakeSource: CodeAnswerSource {
        var result: CodeModelAnswer = .candidate("482913")
        var delay: TimeInterval = 0

        func answer(text: String, sender: String?) async -> CodeModelAnswer {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            return result
        }
    }

    func testReaderShowsAGuardedCode() async {
        let text = sample("otp01").body
        let outcome = await CodeReader(source: FakeSource()).read(text: text, sender: "VM-HDFCBK")
        XCTAssertEqual(outcome, .code("482913"))
        XCTAssertEqual(outcome.diagnosticName, "found")
    }

    func testReaderFallsBackWhenTheGuardRefuses() async {
        let text = sample("otp01").body
        let outcome = await CodeReader(source: FakeSource(result: .candidate("999999"))).read(text: text, sender: nil)
        XCTAssertEqual(outcome, .noCode)
    }

    func testReaderGivesUpAtTheBudget() async {
        let started = Date()
        let outcome = await CodeReader(source: FakeSource(delay: 5), budget: 0.2).read(text: sample("otp01").body, sender: nil)
        XCTAssertEqual(outcome, .fallback(.timeout))
        XCTAssertEqual(outcome.diagnosticName, "timeout")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    // MARK: Presentation

    func testAutoCopyNeedsTheSettingAnUnlockedMacAndRecentInput() {
        XCTAssertTrue(shouldAutoCopyCode(enabled: true, screenLocked: false, idleSeconds: 5))
        XCTAssertFalse(shouldAutoCopyCode(enabled: false, screenLocked: false, idleSeconds: 5))
        XCTAssertFalse(shouldAutoCopyCode(enabled: true, screenLocked: true, idleSeconds: 5))
        XCTAssertFalse(shouldAutoCopyCode(enabled: true, screenLocked: false, idleSeconds: 120))
    }

    func testCopiedLineCountsDown() {
        let start = Date(timeIntervalSince1970: 1_000)
        var card = LiveCodeCard(id: "r", code: "482913", sender: "HDFC Bank", deviceName: "OnePlus 11", receivedAt: start)
        XCTAssertNil(card.copiedLine(now: start))
        card.copiedAt = start
        XCTAssertEqual(card.copiedLine(now: start.addingTimeInterval(18.2)), "Copied. Clears in 42 s.")
        XCTAssertNil(card.copiedLine(now: start.addingTimeInterval(60)))
        card.copiedAutomatically = true
        XCTAssertEqual(card.copiedLine(now: start), "Copied automatically. Clears in 60 s.")
    }

    // MARK: Companion link status

    func testCodeAccessStatusMapping() {
        XCTAssertEqual(CodeAccessStatus(wire: "allowed"), .allowed)
        XCTAssertEqual(CodeAccessStatus(wire: "hidden"), .hidden)
        XCTAssertEqual(CodeAccessStatus(wire: "not_linked"), .notLinked)
        XCTAssertNil(CodeAccessStatus(wire: "linked"))
        XCTAssertNil(CodeAccessDisplay.status(.allowed).issue)
        XCTAssertEqual(CodeAccessDisplay.status(.hidden).issue, "Hidden by Android: link this device to the Mac")
        XCTAssertEqual(CodeAccessDisplay.status(.notLinked).issue, "Not linked: Android may hide codes from Continoid")
        XCTAssertFalse(CodeAccessDisplay.status(.allowed).offersLink)
        XCTAssertTrue(CodeAccessDisplay.status(.hidden).offersLink)
        XCTAssertFalse(CodeAccessDisplay.noPhone.offersLink)
        XCTAssertFalse(CodeAccessDisplay.phoneTooOld.offersLink)
    }

    func testAdvertiseReadiness() {
        XCTAssertEqual(try? companionAdvertiseReadiness(.poweredOn).get(), true)
        XCTAssertEqual(try? companionAdvertiseReadiness(.unknown).get(), false)
        XCTAssertEqual(try? companionAdvertiseReadiness(.resetting).get(), false)
        XCTAssertEqual(companionAdvertiseReadiness(.poweredOff), .failure(.bluetoothOff))
        XCTAssertEqual(companionAdvertiseReadiness(.unauthorized), .failure(.unauthorized))
        XCTAssertEqual(companionAdvertiseReadiness(.unsupported), .failure(.unsupported))
    }
}

/// Copy code: concealed, kept on this Mac, cleared after 60 s only if nothing else was copied.
@MainActor
final class CodeClipboardTests: XCTestCase {
    private final class FakePasteboard: CodePasteboard {
        var changeCount = 10
        var written: [String] = []
        var cleared = 0
        var writeFails = false

        func writeCode(_ code: String) -> Int? {
            guard !writeFails else { return nil }
            changeCount += 1
            written.append(code)
            return changeCount
        }

        func clearCode() {
            changeCount += 1
            cleared += 1
        }
    }

    private var scheduled: [(TimeInterval, @MainActor () -> Void)] = []

    private func clipboard(_ pasteboard: FakePasteboard) -> CodeClipboard {
        CodeClipboard(pasteboard: pasteboard) { [weak self] delay, work in self?.scheduled.append((delay, work)) }
    }

    func testAppleCodesFromSMSAndMailCopyToAPrivatePasteboard() async throws {
        try XCTSkipUnless(AppleCodeSource.isAvailable, "Requires a ready system model")
        let board = NSPasteboard(name: NSPasteboard.Name("continoid.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let engine = LocalCodeEngine(modelPath: { nil }, makeRunner: { LlamaRunner() })
        let reader = CodeReader(source: LocalCodeSource(engine: engine, preferred: AppleCodeSource()))
        let clip = CodeClipboard(pasteboard: board) { _, _ in }
        for (body, expected) in [
            ("Your Example code: 081-406 Don't share this code with others", "081406"),
            (CodeModelSample.text, CodeModelSample.expectedCode),
            ("Verification code: ９５３\u{2011}０２１. Ref 5342.", "953021"),
            ("Your account login code is 7q3-9XT. Expires in 5 minutes.", "7q39XT"),
        ] {
            for mail in [false, true] {
                let candidate = try XCTUnwrap(codeCandidate(packageName: mail ? "com.google.android.gm" : "com.android.mms",
                                                            smsDefaultApp: !mail, redacted: false, text: mail ? "Example" : body,
                                                            emailApp: mail, preview: mail ? body : nil, emailCodes: mail))
                let outcome = await reader.read(text: candidate.text, sender: "Example", channel: candidate.isEmail ? .email : .sms)
                guard case let .code(code) = outcome else { return XCTFail(outcome.diagnosticName) }
                XCTAssertTrue(clip.copy(code))
                XCTAssertEqual(board.string(forType: .string), expected)
            }
        }
    }

    func testClearsAfterSixtySecondsWhenUnchanged() {
        let board = FakePasteboard()
        let clip = clipboard(board)
        clip.copy("482913")
        XCTAssertEqual(board.written, ["482913"])
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled[0].0, 60)
        scheduled[0].1()
        XCTAssertEqual(board.cleared, 1)
        XCTAssertNil(clip.pendingChangeCount)
    }

    func testLeavesALaterCopyAlone() {
        let board = FakePasteboard()
        let clip = clipboard(board)
        clip.copy("482913")
        board.changeCount += 1 // the user copied something else
        scheduled[0].1()
        XCTAssertEqual(board.cleared, 0)
    }

    func testANewCodeReplacesTheOldTimer() {
        let board = FakePasteboard()
        let clip = clipboard(board)
        clip.copy("482913")
        clip.copy("730164")
        scheduled[0].1() // the first timer no longer owns the clipboard
        XCTAssertEqual(board.cleared, 0)
        scheduled[1].1()
        XCTAssertEqual(board.cleared, 1)
    }

    func testFailedCopyDoesNotScheduleClipboardClearing() {
        let board = FakePasteboard()
        board.writeFails = true
        let clip = clipboard(board)
        XCTAssertFalse(clip.copy("482913"))
        XCTAssertNil(clip.pendingChangeCount)
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertEqual(board.cleared, 0)
    }

    func testRealPasteboardWriteIsConcealedTransientAndLocal() {
        let board = NSPasteboard(name: NSPasteboard.Name("continoid.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let count = board.writeCode("482913")
        XCTAssertNotNil(count)
        XCTAssertEqual(count, board.changeCount)
        let types = Set((board.types ?? []).map(\.rawValue))
        XCTAssertTrue(types.contains("org.nspasteboard.ConcealedType"))
        XCTAssertTrue(types.contains("org.nspasteboard.TransientType"))
        XCTAssertTrue(clipboardTypesAreSecret(Array(types)), "Automatic clipboard must skip it")
        XCTAssertEqual(board.string(forType: .string), "482913")
        board.clearCode()
        XCTAssertNil(board.string(forType: .string))
    }
}
