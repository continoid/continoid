import XCTest
@testable import ContinoidMac

/// Synthetic text only. Run through the same pre-check and deadline as a mirrored SMS.
final class AppleCodeSourceTests: XCTestCase {
    private let bank = [
        ("INR 25,000.00 on card XX1234 at STORE. OTP: 004379. Ref: 88213457. Never share OTP.", "004379"),
        ("Your OTP for a purchase of Rs. 14,892.05 using card ending 4431 is 517892. Valid for 5 min. Ref 843122.", "517892"),
        ("6152 is your OTP for UPI registration on mobile XX9112. Do not share even with bank staff.", "6152"),
        ("Dear Customer, 017-290 is the OTP to confirm beneficiary 582934. Call 1800 123 4444 if not you.", "017290"),
        ("OTP for NetBanking login: 059623. User ID 39827910. Valid till 09:56.", "059623"),
        ("Bank: Your One Time Password (OTP) is 093715 to pay INR 12499 to ABC. Card No. XX4067.", "093715"),
        ("OTP is: 604831 for transaction of Rs. 6000 on debit card **2410. Never disclose this to anyone.", "604831"),
        ("Use 830019 to authorize a payment of $2305.00 on card ending in 4444. Never share this code.", "830019"),
        ("Your OTP is 002167. Valid for 3 mins.\n@bank.example #002167", "002167"),
        ("Never share your OTP. 841536 is your card transaction OTP for USD 1149.00 at MERCHANT. Ref 128846.", "841536"),
        ("OTP for your transfer to A/c XX4928 of INR 1600 is 367188. Txn ID: 10390123.", "367188"),
        ("Ref: 563140. Your OTP is 756123, valid for 5 minutes. Please do NOT share it.", "756123"),
        ("Do NOT share your OTP 991032 for payment of Rs 7999 on card ending in 0874.", "991032"),
        ("Your OTP for card ending 5541 is 492867, Ref No: 421901.", "492867"),
    ]

    private let auth = [
        ("<#> Your Example code is 304-820. Don't share it with anyone. +1rT8x/2kq9d", "304820"),
        ("Enter 801294 to sign in to Example. This code expires in 10 minutes.", "801294"),
        ("Use code 03B71a to verify your email address.", "03B71a"),
        ("Your 2FA code: 007901. Ref: 20261211", "007901"),
        ("Example two-factor authentication code: a38d02", "a38d02"),
        ("Your Example auth code is: 19jP8L", "19jP8L"),
        ("Your security code is 1122 3355. Never share it.", "11223355"),
        ("Use 007461 as your one-time password for sign-in.", "007461"),
        ("G-907321 is your Google verification code. Do not share it with anyone.", "907321"),
        ("Your Apple ID Code is: 082491. Don't share it with anyone.\n@apple.example #082491", "082491"),
        ("Your password reset code is 57x-Q9M. Expires in 10 min.", "57xQ9M"),
        ("Your sign\u{2011}in code is 519\u{202f}406. Valid for 2 minutes.", "519406"),
        ("Your verification code is 3\u{00a0}8\u{00a0}9\u{00a0}1\u{00a0}9\u{00a0}7", "389197"),
        ("OTP: 45\u{200b}78\u{200b}01. Do not share.", "457801"),
        ("Your OTP is 521\u{2011}897. Ref 562170.", "521897"),
        ("Example login code:\n[005832]\nExpires after 2 minutes.", "005832"),
        ("Your code is 4821. Expires in 5 minutes.", "4821"),
        ("12345 is your Telegram code. Do not give it to anyone.", "12345"),
        ("OTP: 2-0-6-1-9-4. Expires in 10 min.", "206194"),
        ("Your verification code is 9qX-4uT.\n@accounts.example #9qX4uT", "9qX4uT"),
        ("Your new OTP is 927381. Previous OTP 113659 has expired.", "927381"),
        ("Ваш код подтверждения: 912867. Карта *7782. Никому не сообщайте код.", "912867"),
        ("आपका ओटीपी 041367 है। कार्ड XX9123. इसे साझा न करें।", "041367"),
        ("Tu código de verificación es 104251. No lo compartas.", "104251"),
        ("Votre code de vérification est 820354. Ne le partagez pas.", "820354"),
        ("【Example】您的验证码是 083517，5分钟内有效，请勿泄露。", "083517"),
        ("رمز التحقق الخاص بك هو 927311. لا تشاركه مع أحد.", "927311"),
        ("رمز التحقق الخاص بك هو ٠٣٨٤٦٢", "038462"),
        ("आपका ओटीपी ०३७४६१ है। इसे साझा न करें।", "037461"),
        ("認証コードは０８７２４１です。", "087241"),
        ("验证码是012475，请勿泄露。", "012475"),
        ("Dein Bestätigungscode ist 728319.", "728319"),
        ("Seu código de verificação é 609371.", "609371"),
        ("Your Google verification code is G-482913.", "482913"),
        ("Your verification code is 9qX 4uT.", "9qX4uT"),
        ("Example 2FA 0512", "0512"),
        ("OTP 0419 5min validity. Do not share.", "0419"),
    ]

    private let ordinary = [
        "OTP for this transaction has already been used. Ref: 815733.",
        "Never share your OTP, password or PIN. Call 1800 221 2222 to report fraud.",
        "Card ending 4452 spent Rs. 8340.00. Do NOT share OTP. Reference 190204.",
        "A/c XX9876 credited with INR 5000. Ref: 482913. Never share OTP or PIN.",
        "Your OTP 736551 has expired. Request another one.",
        "Your verification code is 2026-12-27.",
        "Your OTP is 1234.50",
        "This is not your OTP: 541203.",
        "Your OTP is 456712. Your other OTP is 230193.",
        "Your verification code is https://example.com/482913",
        "Use code SAVE50 for 50% off. Do not share this code.",
        "Your referral code is AK4912. Invite a friend!",
        "Meeting ID 49218852. Passcode: 942814.",
        "Your order code is 723610. Your parcel arrives tomorrow.",
        "Your OTP is XX5678. Card ending 5678.",
        "OTP: 1234 5678 9012 3456",
        "Do not share your OTP. Your login was successful at 16:22 on 13/12/2026.",
        "Your OTP is 456712 or 230193.",
        "Your one-time code is 548219. This code has expired.",
        "Your OTP 753160 has already been used. Ref 621459.",
        "Your verification code is ¼⅓²³.",
        "Your transaction ref no: 642817. Never share your OTP.",
        "Gift card number 4821 7630 1522 6249. PIN 4821.",
        "Your security code is 1234567890.",
    ]

    private func read(_ body: String) async -> String? {
        guard let text = smsCodeText(body) else { return nil }
        let outcome = await CodeReader(source: AppleCodeSource()).read(text: text, sender: "Example")
        if case let .code(code) = outcome { return code }
        return nil
    }

    func testLabelledCodesWithoutGeneration() throws {
        for (index, item) in (bank + auth).enumerated() {
            let text = try XCTUnwrap(smsCodeText(item.0), "example \(index)")
            XCTAssertEqual(AppleCodeRules(text).decision, .candidate(item.1), "example \(index)")
        }
        for (index, body) in ordinary.enumerated() {
            if case .candidate = AppleCodeRules(codeReadText(body)).decision { XCTFail("ordinary \(index)") }
        }
    }

    func testBankAmountsAndReferenceNumbersDoNotChangeTheChosenCode() throws {
        let tokens = ["0042", "K0i8c9", "002 047", "6-0-2-7-3-1", "08 73 57", "K12-Q0a", "00770114"]
        let amounts = ["₹24,519.80", "$1234.56", "INR 5400", "Rs. 1,12,845.00"]
        let cards = ["XX4431", "ending in 8217", "**0061"]
        for token in tokens {
            let expected = token.filter { $0.isLetter || $0.isNumber }
            for amount in amounts {
                for card in cards {
                    for message in [
                        "OTP for payment of \(amount) on card \(card) is \(token). Ref 653715. Do not share.",
                        "Ref 653715. \(token) is your OTP for \(amount) on card \(card). Valid for 5 min.",
                        "Card \(card): \(amount) transaction. OTP: \(token). Ref 653715.",
                    ] {
                        let text = try XCTUnwrap(smsCodeText(message))
                        XCTAssertEqual(AppleCodeRules(text).decision, .candidate(expected), message)
                        XCTAssertEqual(CodeGuard.accept(expected, in: codeGuardText(text)), expected)
                    }
                }
            }
        }
    }

    func testModelCannotReturnAnExcludedNumberOrPartOfASplitCode() {
        let rules = AppleCodeRules("To finish signing in enter 502-963. Card XX6543, amount $5120.50, Ref: 438291.")
        XCTAssertNil(rules.decision)
        XCTAssertEqual(rules.validate(.candidate("502963")), .candidate("502963"))
        for bad in ["XX6543", "6543", "5120", "438291", "482913"] {
            XCTAssertEqual(rules.validate(.candidate(bad)), .noCode)
        }
        let grouped = AppleCodeRules("To finish signing in enter 5021 9630.")
        XCTAssertEqual(grouped.validate(.candidate("5021")), .noCode)
        XCTAssertEqual(grouped.validate(.candidate("50219630")), .candidate("50219630"))
    }

    func testAdditionalSMS() async throws {
        try XCTSkipUnless(AppleCodeSource.isAvailable, "Requires a ready system model")
        for (index, item) in (bank + auth).enumerated() {
            let code = await read(item.0)
            XCTAssertTrue(code == item.1, "example \(index) \(code == nil ? "missing" : "incorrect")")
        }
        for (index, body) in ordinary.enumerated() {
            let code = await read(body)
            XCTAssertNil(code, "ordinary \(index)")
        }
    }

    func testConcurrentBankNotifications() async throws {
        try XCTSkipUnless(AppleCodeSource.isAvailable, "Requires a ready system model")
        await withTaskGroup(of: Bool.self) { group in
            for (body, expected) in bank {
                group.addTask { await self.read(body) == expected }
            }
            var correct = 0
            for await result in group where result { correct += 1 }
            XCTAssertEqual(correct, bank.count)
        }
    }

    func testSMSContinuationMustMatchAnUnhiddenDefaultAppMessage() throws {
        let full = "OTP for payment of Rs. 5400 on card XX4417 is 017294. Do not share."
        let short = "OTP for payment of Rs. 5400…"
        func candidate(_ preview: String?, text: String = "OTP for payment of Rs. 5400…",
                       sms: Bool? = true, redacted: Bool? = false) -> CodeCandidate? {
            codeCandidate(packageName: "com.android.mms", smsDefaultApp: sms, redacted: redacted,
                          text: text, smsCodePreview: preview)
        }
        let message = try XCTUnwrap(candidate(full))
        XCTAssertEqual(message, .sms(full))
        XCTAssertEqual(AppleCodeRules(message.text).decision, .candidate("017294"))
        XCTAssertEqual(candidate(full, text: "OTP for payment of Rs. 5400..."), message)
        XCTAssertNil(candidate(full, redacted: true))
        XCTAssertNil(candidate(full, sms: false))
        XCTAssertNil(candidate(full, text: "Notice from another bank"))
        XCTAssertNil(candidate(full, text: "…"))
        XCTAssertEqual(candidate(nil), .sms(short))
        XCTAssertEqual(candidate(full, sms: nil), .sms(short))
        XCTAssertEqual(candidate(full, redacted: nil), .sms(short))
        XCTAssertEqual(candidate(full + String(repeating: "x", count: 600)), .sms(short))
    }
}
