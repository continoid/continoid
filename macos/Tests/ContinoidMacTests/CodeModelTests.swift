import CryptoKit
import Foundation
import XCTest
@testable import ContinoidMac

/// Codes from messages > On this Mac: manifest, acceptance, resume rules, checksum, engine choice, the
/// local engine with a fake model, and the download with a fake network. No real model or network.
final class CodeModelTests: XCTestCase {
    private let prefix = "https://github.com/continoid/continoid/releases/download/"

    private func manifest(version: Int = 1, size: Int64 = 2_000_000, sha256: String = String(repeating: "a", count: 64),
                          url: String? = nil, terms: String = "gemma-2026-04-01+continoid-1") -> CodeModelManifest {
        CodeModelManifest(schema: 1, version: version, name: "Test model", url: url ?? prefix + "models/continoid-otp-v\(version).gguf",
                          size: size, sha256: sha256, termsVersion: terms,
                          licenceURL: "https://ai.google.dev/gemma/terms", prohibitedUseURL: "https://ai.google.dev/gemma/prohibited_use_policy")
    }

    func testLlamaIsNeverOpenedBelowItsDeploymentTarget() {
        for minor in 0...2 {
            let version = OperatingSystemVersion(majorVersion: 13, minorVersion: minor, patchVersion: 9)
            XCTAssertNil(LlamaRunner.resolveAPI(version: version) {
                XCTFail("Even locating llama is unnecessary on an unsupported system")
                return nil
            })
        }
        XCTAssertTrue(localCodeModelSupported(.init(majorVersion: 13, minorVersion: 3, patchVersion: 0)))
        XCTAssertTrue(localCodeModelSupported(.init(majorVersion: 14, minorVersion: 0, patchVersion: 0)))
    }

    func testLlamaRejectsMissingAndIncompleteLibrariesAndLoadsThePinnedFramework() throws {
        let supported = OperatingSystemVersion(majorVersion: 13, minorVersion: 3, patchVersion: 0)
        XCTAssertNil(LlamaRunner.resolveAPI(version: supported) { self.directory.appendingPathComponent("missing") })
        XCTAssertNil(LlamaRunner.resolveAPI(version: supported) { URL(fileURLWithPath: "/usr/lib/libSystem.B.dylib") })
        guard localCodeModelSupported() else { return }
        // Exercise an actual C function returning a struct by value, without loading model weights.
        let api = try XCTUnwrap(LlamaRunner.resolveAPI())
        XCTAssertGreaterThan(api.context_default_params().n_batch, 0)
    }

    func testNativeRunnerAcceptsAnOpenFileAndRejectsNonModelData() throws {
        guard localCodeModelSupported() else { throw XCTSkip("Requires the llama runtime") }
        let url = directory.appendingPathComponent("test.gguf")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("synthetic test fixture".utf8).write(to: url)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try LlamaRunner().load(file: file)) { error in
            XCTAssertEqual(error as? LocalModelError, .loadFailed)
        }
        XCTAssertNoThrow(try file.seek(toOffset: 0))
    }

    @MainActor
    func testUnsupportedSystemDoesNotOfferOrRestoreAModel() async throws {
        let spec = manifest()
        let transport = FakeModelTransport(data: Data())
        let files = CodeModelFiles(directory: directory)
        try files.prepare()
        let queued = CodeModelDownloadRecord(manifest: spec, userPaused: false)
        try JSONEncoder().encode(queued).write(to: files.downloadRecord)
        let model = CodeModelStore(files: files, transport: transport, bundledManifest: spec,
                                   manifestURL: URL(string: prefix + "models/otp-model.json"), assetURLPrefix: prefix,
                                   supportsLocalModel: false, watchNetwork: false)
        await model.refreshManifest(force: true)
        model.start()
        XCTAssertFalse(model.isAvailable)
        XCTAssertFalse(model.isReady)
        XCTAssertNil(model.download)
        XCTAssertNil(model.manifest)
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.downloadRecord.path))
    }

    // MARK: Manifest

    func testParsesTheBundledManifest() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/otp-model.json")
        let parsed = try XCTUnwrap(CodeModelManifest.parse(Data(contentsOf: url), assetURLPrefix: prefix))
        XCTAssertEqual(parsed.schema, 1)
        XCTAssertEqual(parsed.fileName, "continoid-otp-v\(parsed.version).gguf")
        XCTAssertTrue(parsed.url.hasSuffix("/models/" + parsed.fileName), "the asset is named like the file")
        XCTAssertGreaterThan(parsed.size, 200_000_000)
        XCTAssertLessThan(parsed.size, 300_000_000)
    }

    func testManifestRefusesAnythingUnsafeOrMalformed() throws {
        let encoder = JSONEncoder()
        XCTAssertNotNil(CodeModelManifest.parse(try encoder.encode(manifest()), assetURLPrefix: prefix))
        let bad: [CodeModelManifest] = [
            manifest(url: "http://github.com/continoid/continoid/releases/download/models/x.gguf"),
            manifest(url: "https://example.com/model.gguf"),
            manifest(sha256: "ABC"),
            manifest(sha256: String(repeating: "A", count: 64)),
            manifest(size: 10),
            manifest(size: 3_000_000_000),
            manifest(version: 0),
            manifest(terms: ""),
            CodeModelManifest(schema: 2, version: 1, name: "x", url: prefix + "models/x.gguf", size: 2_000_000, sha256: String(repeating: "a", count: 64),
                              termsVersion: "t", licenceURL: "https://a", prohibitedUseURL: "https://b"),
            CodeModelManifest(schema: 1, version: 1, name: "x", url: prefix + "models/x.gguf", size: 2_000_000, sha256: String(repeating: "a", count: 64),
                              termsVersion: "t", licenceURL: "http://a", prohibitedUseURL: "https://b"),
        ]
        for item in bad {
            XCTAssertNil(CodeModelManifest.parse(try encoder.encode(item), assetURLPrefix: prefix), "\(item)")
        }
        XCTAssertNil(CodeModelManifest.parse(Data("not json".utf8), assetURLPrefix: prefix))
        XCTAssertNil(CodeModelManifest.parse(try encoder.encode(manifest()), assetURLPrefix: "http://insecure/"))
    }

    /// M3: an online manifest this build does not pin is never offered, whatever its version, even with a valid shape.
    @MainActor
    func testAnUnpinnedOnlineManifestIsNotOffered() async throws {
        let (one, shaOne) = payload(1_200_000)
        let transport = FakeModelTransport(data: one)
        let store = store(transport, manifest: manifest(version: 1, size: Int64(one.count), sha256: shaOne))
        store.start()
        await waitUntil { store.installed != nil }
        transport.manifestBody = try JSONEncoder().encode(manifest(version: 9, size: 1_300_000, sha256: String(repeating: "b", count: 64)))
        await store.refreshManifest(force: true)
        XCTAssertNil(store.update)
        XCTAssertEqual(store.manifest?.version, 1)
    }

    /// M3: a model installed earlier is loaded only if this build pins it; otherwise it is removed and the pinned one offered.
    @MainActor
    func testAnInstalledModelThisBuildDoesNotPinIsRemoved() async throws {
        let (one, shaOne) = payload(1_200_000)
        let first = manifest(version: 1, size: Int64(one.count), sha256: shaOne)
        let installing = store(FakeModelTransport(data: one), manifest: first)
        installing.start()
        await waitUntil { installing.installed != nil }
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(first.fileName).path))

        // Same directory, a build whose bundled and pinned manifests name another file.
        let other = manifest(version: 1, size: 1_300_000, sha256: String(repeating: "c", count: 64))
        let restored = store(FakeModelTransport(data: Data()), manifest: other)
        XCTAssertNil(restored.installed)
        XCTAssertNil(restored.modelPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(first.fileName).path), "the unpinned file is removed")
        XCTAssertEqual(restored.manifest, other, "the pinned model is offered")

        // The same build again keeps a model it does pin.
        let (two, shaTwo) = payload(1_300_000)
        let pinnedOne = manifest(version: 1, size: Int64(two.count), sha256: shaTwo)
        let again = store(FakeModelTransport(data: two), manifest: pinnedOne)
        again.start()
        await waitUntil { again.installed != nil }
        XCTAssertNotNil(store(FakeModelTransport(data: Data()), manifest: pinnedOne).installed)
    }

    func testTheBundledManifestIsPinned() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/otp-model.json")
        let parsed = try XCTUnwrap(CodeModelManifest.parse(Data(contentsOf: url), assetURLPrefix: prefix))
        XCTAssertTrue(CodeModelManifest.pinned.contains(parsed), "a new bundled model needs its pin")
        XCTAssertEqual(CodeModelManifest.pinned.map(\.sha256), ["69fe14b205ecaebbd1fa5d167f48a25c687b493341ff92476ca163a2ea12390f"])
    }

    func testNewestManifestWins() {
        let one = manifest(version: 1), two = manifest(version: 2)
        XCTAssertEqual(CodeModelManifest.newest(one, two), two)
        XCTAssertEqual(CodeModelManifest.newest(two, one), two)
        XCTAssertEqual(CodeModelManifest.newest(nil, one), one)
        XCTAssertEqual(CodeModelManifest.newest(one, nil), one)
    }

    // MARK: Acceptance

    func testAcceptanceIsRecordedWithDateAndVersionAndCoversOnlyTheSameTerms() throws {
        let date = Date(timeIntervalSince1970: 1_793_000_000)
        let record = CodeModelAcceptance(acceptedAt: date, modelVersion: 1, termsVersion: "gemma-2026-04-01+continoid-1")
        let data = try XCTUnwrap(CodeModelAcceptance.encode([record]))
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"modelVersion\":1"))
        XCTAssertTrue(json.contains("2026-10-26"), "ISO 8601 date: \(json)")
        XCTAssertEqual(CodeModelAcceptance.decode(data), [record])
        XCTAssertEqual(CodeModelAcceptance.decode(nil), [])
        XCTAssertEqual(CodeModelAcceptance.decode(Data("[{]".utf8)), [])
        XCTAssertTrue(record.covers(manifest(version: 2)), "a new model under the same terms needs no new tick")
        XCTAssertFalse(record.covers(manifest(terms: "gemma-2027-01-01+continoid-2")))
    }

    func testReaderUsesTheLocalModel() async {
        let runner = FakeRunner(output: #"{"kind":"otp","code":"482913"}"#)
        let engine = LocalCodeEngine(modelPath: { "/dev/null" }, makeRunner: { runner })
        let text = "OTP is 482913 for txn of INR 2,499.00. Do not share."
        let local = CodeReader(source: LocalCodeSource(engine: engine))
        let outcome = await local.read(text: text, sender: "HDFCBK")
        XCTAssertEqual(outcome, .code("482913"))
        XCTAssertEqual(runner.prompts.last, "Find the one-time code in this SMS. Answer JSON.\nSender: HDFCBK\nSMS: \(text)")
    }

    private struct FixedCodeSource: CodeAnswerSource {
        let result: CodeModelAnswer

        func answer(text: String, sender: String?) async -> CodeModelAnswer { result }
    }

    func testPreferredLocalModelUsesTheGuardAndFallsBackOnlyWhenUnavailable() async {
        let runner = FakeRunner(output: #"{"kind":"otp","code":"482913"}"#)
        let engine = LocalCodeEngine(modelPath: { "/dev/null" }, makeRunner: { runner })
        let text = "Your sign-in code is 482913."
        let cases: [(CodeModelAnswer, CodeReadOutcome)] = [
            (.candidate("482913"), .code("482913")),
            (.candidate("492813"), .noCode),
            (.noCode, .noCode),
            (.failed(.modelRefused), .fallback(.modelRefused)),
            (.failed(.unavailable), .code("482913")),
            (.failed(.modelMissing), .code("482913")),
            (.failed(.timeout), .code("482913")),
        ]
        for (answer, expected) in cases {
            let source = LocalCodeSource(engine: engine, preferred: FixedCodeSource(result: answer))
            let outcome = await CodeReader(source: source).read(text: text, sender: nil)
            XCTAssertEqual(outcome, expected)
        }
        XCTAssertEqual(runner.prompts.count, 3, "Only system failures that can be recovered should invoke Gemma")
    }

    func testSettingsShowsAppleIntelligenceReadyWithoutADownload() {
        let display = CodeModelDisplay(appleIntelligenceAvailable: true)
        XCTAssertTrue(display.ready)
        XCTAssertNil(display.manifest)
        XCTAssertEqual(CodeModelText.title(display), "Apple Intelligence ready")
    }

    func testGemmaOfferedOnlyWhenAppleIntelligenceIsUnavailableOrMissesTheSample() {
        var display = CodeModelDisplay(manifest: manifest())
        XCTAssertTrue(display.offersGemmaDownload)
        display.appleIntelligenceAvailable = true
        XCTAssertFalse(display.offersGemmaDownload, "Ready without a test")
        for result in [
            CodeModelTestResult(code: nil, seconds: 0.1, loaded: false, failed: false),
            CodeModelTestResult(code: nil, seconds: 0.1, loaded: false, failed: true),
            CodeModelTestResult(code: nil, seconds: 2, loaded: false, failed: true, timedOut: true),
        ] {
            display.testResult = result
            XCTAssertTrue(display.offersGemmaDownload)
            XCTAssertEqual(CodeModelText.title(display), "Apple Intelligence test failed")
        }
        display.testing = true
        XCTAssertFalse(display.offersGemmaDownload)
        display.testing = false
        display.testResult = CodeModelTestResult(code: CodeModelSample.expectedCode, seconds: 0.1, loaded: false, failed: false)
        XCTAssertFalse(display.offersGemmaDownload)
        XCTAssertEqual(CodeModelText.title(display), "Apple Intelligence ready")
    }

    func testGemmaOfferRequiresAnAvailableDownloadAndNoExistingCopy() {
        let file = manifest()
        var display = CodeModelDisplay(manifest: file)
        display.download = CodeModelDownload(manifest: file, received: 1, state: .paused)
        XCTAssertFalse(display.offersGemmaDownload)
        display.download = nil
        display.installed = InstalledCodeModel(version: file.version, name: file.name, size: file.size,
                                               sha256: file.sha256, fileName: file.fileName, installedAt: Date())
        XCTAssertFalse(display.offersGemmaDownload)
        display.installed = nil
        display.available = false
        XCTAssertFalse(display.offersGemmaDownload)
        XCTAssertFalse(CodeModelDisplay().offersGemmaDownload)
    }

    func testPreparingSystemModelWithoutGemmaManifestShowsPreparingDetail() {
        let display = CodeModelDisplay(available: false, appleIntelligencePreparing: true)
        XCTAssertFalse(display.offersGemmaDownload)
        XCTAssertFalse(display.ready)
        XCTAssertEqual(CodeModelText.title(display), "Apple Intelligence preparing")
        XCTAssertEqual(CodeModelText.detail(display), "The built-in model is getting ready.")
    }

    func testPreferredModelFailureWithoutGemmaDoesNotClaimTheModelIsMissing() async {
        let missing = LocalCodeEngine(modelPath: { nil }, makeRunner: { FakeRunner(output: "") })
        let source = LocalCodeSource(engine: missing, preferred: FixedCodeSource(result: .failed(.unavailable)))
        let outcome = await CodeReader(source: source).read(text: "OTP 482913", sender: nil)
        XCTAssertEqual(outcome, .fallback(.unavailable), "no Gemma fallback should report model_missing")
    }

    func testMissingSystemAndGemmaReportsMissingModel() async {
        let missing = LocalCodeEngine(modelPath: { nil }, makeRunner: { FakeRunner(output: "") })
        let source = LocalCodeSource(engine: missing, preferred: FixedCodeSource(result: .failed(.modelMissing)))
        let outcome = await CodeReader(source: source).read(text: "OTP 482913", sender: nil)
        XCTAssertEqual(outcome, .fallback(.modelMissing))
    }

    func testAppleIntelligenceReadsASyntheticSignInCodeWhenAvailable() async throws {
        try XCTSkipUnless(AppleCodeSource.isAvailable, "Requires Apple Intelligence and a ready system model")
        let reader = CodeReader(source: AppleCodeSource(), budget: 15)
        let text = "To finish signing in to Example, enter 482913 on the screen. It expires in 10 minutes. Ref: 3391."
        XCTAssertNil(AppleCodeRules(text).decision, "Exercise the model for implicit wording")
        let outcome = await reader.read(text: text, sender: "Example")
        XCTAssertEqual(outcome, .code("482913"))
    }

    func testAppleIntelligenceAllowsOverlappingReadsWhenAvailable() async throws {
        try XCTSkipUnless(AppleCodeSource.isAvailable, "Requires Apple Intelligence and a ready system model")
        let reader = CodeReader(source: AppleCodeSource(modelOnly: true), budget: 15)
        async let first = reader.read(text: CodeModelSample.text, sender: CodeModelSample.sender)
        async let second = reader.read(text: "Use code SAVE50 for 50% off your next order! Valid till 31 Dec.", sender: "SWIGGY")
        async let third = reader.read(text: "Your Example sign-in code is 872014. It expires in 10 minutes. Ref: 3391.", sender: "Example")
        let (sample, promo, login) = await (first, second, third)
        XCTAssertEqual(sample, .code(CodeModelSample.expectedCode))
        XCTAssertEqual(promo, .noCode)
        XCTAssertEqual(login, .code("872014"))
    }

    func testAppleIntelligenceReadsSettingsSampleAndIgnoresPromoWhenAvailable() async throws {
        try XCTSkipUnless(AppleCodeSource.isAvailable, "Requires Apple Intelligence and a ready system model")
        let reader = CodeReader(source: AppleCodeSource(modelOnly: true))
        let sample = await reader.read(text: CodeModelSample.text, sender: CodeModelSample.sender)
        XCTAssertEqual(sample, .code(CodeModelSample.expectedCode))
        let promo = await reader.read(text: "Use code SAVE50 for 50% off your next order! Valid till 31 Dec.", sender: "SWIGGY")
        XCTAssertEqual(promo, .noCode)
    }

    // MARK: Local engine

    func testPromptAnswersParseLikeTheResearchHarness() {
        XCTAssertEqual(CodeModelPrompt.parse(#"{"kind":"otp","code":"482913"}"#), .candidate("482913"))
        XCTAssertEqual(CodeModelPrompt.parse(#" {"kind":"otp","code":"G-482913"}<end_of_turn>"#), .candidate("G-482913"))
        XCTAssertEqual(CodeModelPrompt.parse(#"{"kind":"none","code":null}"#), .noCode)
        XCTAssertEqual(CodeModelPrompt.parse(#"{"kind":"otp","code":""}"#), .noCode)
        XCTAssertEqual(CodeModelPrompt.parse(#"{"kind":"otp","code":null}"#), .noCode)
        XCTAssertEqual(CodeModelPrompt.parse("I think the code is 482913"), .failed(.invalidResponse))
        XCTAssertEqual(CodeModelPrompt.parse(#"{"kind":"otp","code":"4829"#), .failed(.invalidResponse))
        XCTAssertTrue(CodeModelPrompt.isComplete(#"{"kind":"none","code":null}"#))
        XCTAssertFalse(CodeModelPrompt.isComplete(#"{"kind":"otp","co"#))
        XCTAssertEqual(CodeModelPrompt.user(sender: nil, text: " OTP 1234 "), "Find the one-time code in this SMS. Answer JSON.\nSender: \nSMS: OTP 1234")
    }

    func testLocalEngineLoadsOnceAndAnswersThroughTheGuard() async {
        let runner = FakeRunner(output: #"{"kind":"otp","code":"5minMe"}"#)
        var made = 0
        let engine = LocalCodeEngine(modelPath: { "/dev/null" }, makeRunner: { made += 1; return runner })
        let reader = CodeReader(source: LocalCodeSource(engine: engine))
        let first = await reader.read(text: "Delivery in 5 min me aa jayega", sender: nil)
        XCTAssertEqual(first, .noCode, "the guard refuses words joined into a code")
        runner.output = #"{"kind":"otp","code":"7392"}"#
        let second = await reader.read(text: "OTP 7392 hai", sender: nil)
        XCTAssertEqual(second, .code("7392"))
        let status = await engine.status()
        XCTAssertTrue(status.loaded)
        XCTAssertEqual(status.loads, 1)
        XCTAssertEqual(made, 1)
        XCTAssertEqual(runner.loads, 1)
    }

    func testLocalEngineUnloadsAfterIdleAndLoadsAgain() async throws {
        let runner = FakeRunner(output: #"{"kind":"none","code":null}"#)
        let engine = LocalCodeEngine(idleTimeout: 0.1, modelPath: { "/dev/null" }, makeRunner: { runner })
        let first = await engine.timedAnswer(text: "Hello 1234", sender: nil)
        XCTAssertTrue(first.loaded)
        XCTAssertEqual(first.answer, .noCode)
        let warm = await engine.timedAnswer(text: "Hello 1234", sender: nil)
        XCTAssertFalse(warm.loaded)
        try await Task.sleep(nanoseconds: 400_000_000)
        let idle = await engine.status()
        XCTAssertFalse(idle.loaded, "unloaded after the idle timeout")
        XCTAssertEqual(runner.unloads, 1)
        let again = await engine.timedAnswer(text: "Hello 1234", sender: nil)
        XCTAssertTrue(again.loaded)
        let status = await engine.status()
        XCTAssertEqual(status.loads, 2)
    }

    func testLocalEngineFallsBackWithoutAModelOrWhenItFails() async {
        let missing = LocalCodeEngine(modelPath: { nil }, makeRunner: { FakeRunner(output: "") })
        let none = await CodeReader(source: LocalCodeSource(engine: missing)).read(text: "OTP 1234", sender: nil)
        XCTAssertEqual(none, .fallback(.modelMissing))
        XCTAssertEqual(none.diagnosticName, "model_missing")

        let broken = FakeRunner(output: "")
        broken.loadError = LocalModelError.loadFailed
        let failing = LocalCodeEngine(modelPath: { "/dev/null" }, makeRunner: { broken })
        let failed = await CodeReader(source: LocalCodeSource(engine: failing)).read(text: "OTP 1234", sender: nil)
        XCTAssertEqual(failed, .fallback(.unavailable))

        let rambling = LocalCodeEngine(modelPath: { "/dev/null" }, makeRunner: { FakeRunner(output: "The code is 1234") })
        let invalid = await CodeReader(source: LocalCodeSource(engine: rambling)).read(text: "OTP 1234", sender: nil)
        XCTAssertEqual(invalid, .fallback(.invalidResponse))
    }

    func testSlowModelStillFallsBackAtTheBudget() async {
        let runner = FakeRunner(output: #"{"kind":"otp","code":"1234"}"#)
        runner.delay = 1.0
        let engine = LocalCodeEngine(modelPath: { "/dev/null" }, makeRunner: { runner })
        let started = Date()
        let outcome = await CodeReader(source: LocalCodeSource(engine: engine), budget: 0.2).read(text: "OTP 1234", sender: nil)
        XCTAssertEqual(outcome, .fallback(.timeout))
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.9)
    }

    func testTimedOutQueuedReadDoesNotUseTheModel() async throws {
        let runner = FakeRunner(output: #"{"kind":"otp","code":"1234"}"#)
        let gate = DispatchSemaphore(value: 0)
        runner.firstCompletionGate = gate
        let engine = LocalCodeEngine(modelPath: { "/dev/null" }, makeRunner: { runner })
        let first = Task { await engine.answer(text: "First OTP 1234", sender: nil) }
        let startDeadline = Date().addingTimeInterval(2)
        while runner.prompts.isEmpty, Date() < startDeadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(runner.prompts.count, 1)

        let queued = await CodeReader(source: LocalCodeSource(engine: engine), budget: 0.1).read(text: "Expired OTP 1234", sender: nil)
        XCTAssertEqual(queued, .fallback(.timeout))
        gate.signal()
        _ = await first.value
        let next = await CodeReader(source: LocalCodeSource(engine: engine)).read(text: "New OTP 1234", sender: nil)
        XCTAssertEqual(next, .code("1234"))
        XCTAssertEqual(runner.prompts.count, 2)
        XCTAssertFalse(runner.prompts.contains { $0.contains("Expired OTP") })
    }

    // MARK: Resume rules

    func testResumePlan() {
        XCTAssertEqual(RangeResume.plan(partialSize: nil, expectedSize: 100, sameFile: true), .fresh)
        XCTAssertEqual(RangeResume.plan(partialSize: 0, expectedSize: 100, sameFile: true), .fresh)
        XCTAssertEqual(RangeResume.plan(partialSize: 40, expectedSize: 100, sameFile: true), .resume(from: 40))
        XCTAssertEqual(RangeResume.plan(partialSize: 40, expectedSize: 100, sameFile: false), .fresh)
        XCTAssertEqual(RangeResume.plan(partialSize: 100, expectedSize: 100, sameFile: true), .verify)
        XCTAssertEqual(RangeResume.plan(partialSize: 120, expectedSize: 100, sameFile: true), .fresh)
        XCTAssertNil(RangeResume.header(offset: 0))
        XCTAssertEqual(RangeResume.header(offset: 40), "bytes=40-")
    }

    func testRangeAnswers() {
        XCTAssertEqual(RangeResume.decide(status: 200, contentRange: nil, offset: 40, expectedSize: 100), .write(from: 0), "range ignored: start again")
        XCTAssertEqual(RangeResume.decide(status: 206, contentRange: "bytes 40-99/100", offset: 40, expectedSize: 100), .write(from: 40))
        XCTAssertEqual(RangeResume.decide(status: 206, contentRange: "bytes 40-99/*", offset: 40, expectedSize: 100), .write(from: 40))
        XCTAssertEqual(RangeResume.decide(status: 206, contentRange: "bytes 0-99/100", offset: 40, expectedSize: 100), .restart, "wrong start")
        XCTAssertEqual(RangeResume.decide(status: 206, contentRange: "bytes 40-99/200", offset: 40, expectedSize: 100), .restart, "a different file")
        XCTAssertEqual(RangeResume.decide(status: 206, contentRange: nil, offset: 40, expectedSize: 100), .restart)
        XCTAssertEqual(RangeResume.decide(status: 416, contentRange: "bytes */100", offset: 100, expectedSize: 100), .complete)
        XCTAssertEqual(RangeResume.decide(status: 416, contentRange: "bytes */100", offset: 40, expectedSize: 100), .restart)
        XCTAssertEqual(RangeResume.decide(status: 404, contentRange: nil, offset: 0, expectedSize: 100), .fail(status: 404))
        XCTAssertNil(RangeResume.parseContentRange("items 1-2/3"))
        XCTAssertNil(RangeResume.parseContentRange("bytes 9-2/30"))
        XCTAssertEqual(RangeResume.parseContentRange("bytes 1-2/3")?.total, 3)
    }

    func testTransferRateSmoothsAndEstimatesTimeLeft() {
        var rate = TransferRate()
        rate.add(time: 0, bytes: 0)
        XCTAssertNil(rate.bytesPerSecond)
        rate.add(time: 0.1, bytes: 1_000_000)
        XCTAssertNil(rate.bytesPerSecond, "too soon to say")
        rate.add(time: 1, bytes: 10_000_000)
        XCTAssertEqual(rate.bytesPerSecond ?? 0, 10_000_000, accuracy: 1)
        XCTAssertEqual(rate.secondsLeft(remaining: 50_000_000) ?? 0, 5, accuracy: 0.01)
        rate.add(time: 2, bytes: 12_000_000)
        XCTAssertEqual(rate.bytesPerSecond ?? 0, 7_600_000, accuracy: 1)
        rate.reset()
        XCTAssertNil(rate.secondsLeft(remaining: 1))
    }

    func testWordsForTheProgressLine() {
        XCTAssertEqual(CodeModelText.megabytes(253_115_200), "253 MB")
        XCTAssertEqual(CodeModelText.amount(112_400_000, of: 253_115_200), "112 of 253 MB")
        XCTAssertEqual(CodeModelText.timeLeft(16.2), "about 17 s left")
        XCTAssertEqual(CodeModelText.timeLeft(130), "about 3 min left")
        XCTAssertFalse(CodeModelText.failure(.offline).isEmpty)
        for error: CodeModelDownloadError in [.noSpace(needed: 253_000_000, available: 1_000), .offline, .checksum, .server(503), .server(0), .disk] {
            XCTAssertFalse(CodeModelText.failure(error).contains("\u{2014}"), "no em dashes")
        }
    }

    // MARK: Checksum

    @MainActor
    func testAReplacedModelNeverReachesTheRunnerOnRestoreOrReload() async throws {
        let (data, sha) = payload()
        let model = manifest(size: Int64(data.count), sha256: sha)
        let files = CodeModelFiles(directory: directory)
        let target = files.model(model.fileName)
        let installing = store(FakeModelTransport(data: data), manifest: model)
        installing.start()
        await waitUntil { installing.installed != nil }
        let runner = FakeRunner(output: #"{"kind":"none","code":null}"#)
        let cold = store(FakeModelTransport(data: Data()), manifest: model, runner: runner)
        let first = await cold.engine.answer(text: "test", sender: nil)
        XCTAssertEqual(first, .noCode)
        cold.engine.unload()
        var wrong = data
        wrong[wrong.count - 1] ^= 1
        try wrong.write(to: target, options: .atomic)
        let second = store(FakeModelTransport(data: Data()), manifest: model)
        for source in [cold, second] {
            let refused = await source.engine.answer(text: "test", sender: nil)
            XCTAssertEqual(refused, .failed(.unavailable))
            await waitUntil { !source.isReady }
            XCTAssertNil(source.modelPath)
            XCTAssertNil(source.installed)
        }
        XCTAssertEqual(runner.loads, 1)
        let status = await second.engine.status()
        XCTAssertEqual(status.loads, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.installedRecord.path))
    }

    @MainActor
    func testModelDownloadDoesNotWriteThroughLinks() async throws {
        let (data, sha) = payload()
        let model = manifest(size: Int64(data.count), sha256: sha)
        let files = CodeModelFiles(directory: directory)
        try files.prepare()
        let victim = directory.appendingPathComponent("keep")
        let original = Data("unrelated".utf8)
        try original.write(to: victim)
        for hardLink in [false, true] {
            let part = files.partial(model)
            if hardLink {
                try FileManager.default.linkItem(at: victim, to: part)
            } else {
                try FileManager.default.createSymbolicLink(at: part, withDestinationURL: victim)
            }
            XCTAssertThrowsError(try sha256Hex(of: part))
            do {
                _ = try await transferCodeModel(manifest: model, offset: Int64(original.count), partial: part,
                                                transport: FakeModelTransport(data: data), lock: NSLock()) { _ in }
                XCTFail("Refuse an unsafe resume")
            } catch {
                XCTAssertEqual(error as? CodeModelTransferFailure, .disk)
            }
            XCTAssertEqual(try Data(contentsOf: victim), original)
            try FileManager.default.removeItem(at: part)
        }
    }

    @MainActor
    func testModelCleanupRefusesLinkedFoldersAndPreservesDirectoriesAtPartialNames() throws {
        let files = CodeModelFiles(directory: directory)
        let manager = FileManager.default
        let model = manifest()
        let other = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: other) }
        let original = Data("keep".utf8)
        let part = files.partial(model)
        let external = other.appendingPathComponent(part.lastPathComponent)
        try original.write(to: external)
        try manager.createSymbolicLink(at: directory, withDestinationURL: other)
        let live = store(FakeModelTransport(data: Data()), manifest: model, space: 0)
        live.start()
        XCTAssertEqual(live.download?.state, .failed(.disk))
        live.cancel()
        XCTAssertEqual(try Data(contentsOf: external), original)

        try manager.removeItem(at: directory)
        try files.prepare()
        try manager.createDirectory(at: part, withIntermediateDirectories: false)
        let inside = part.appendingPathComponent("keep")
        try original.write(to: inside)
        live.start()
        live.cancel()
        XCTAssertEqual(try Data(contentsOf: inside), original)
    }

    func testSha256OfAFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("continoid-sha-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        XCTAssertEqual(try sha256Hex(of: url), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let big = Data((0..<3_000_000).map { UInt8($0 % 251) })
        try big.write(to: url)
        XCTAssertEqual(try sha256Hex(of: url), SHA256.hash(data: big).map { String(format: "%02x", $0) }.joined(), "read in pieces")
    }

    // MARK: Download

    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("continoid-model-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func payload(_ size: Int = 1_500_000) -> (Data, String) {
        let data = Data((0..<size).map { UInt8(($0 * 7) % 256) })
        return (data, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    @MainActor
    private func store(_ transport: FakeModelTransport, manifest: CodeModelManifest, space: Int64? = 10_000_000_000,
                       runner: FakeRunner = FakeRunner(output: #"{"kind":"otp","code":"482913"}"#),
                       pinned: [CodeModelManifest] = [],
                       useAppleIntelligence: Bool = false,
                       appleAvailability: @escaping () -> AppleIntelligenceAvailability = { .unavailable },
                       availabilityWatchInterval: UInt64 = CodeModelStore.defaultAvailabilityWatchInterval,
                       checksum: @escaping @Sendable (URL) async -> String? = { url in
                           await Task.detached(priority: .utility) { try? sha256Hex(of: url) }.value
                       }) -> CodeModelStore {
        CodeModelStore(files: CodeModelFiles(directory: directory), transport: transport, bundledManifest: manifest,
                       manifestURL: URL(string: prefix + "models/otp-model.json"), assetURLPrefix: prefix,
                       spaceQuery: { _ in space }, makeRunner: { runner }, pinned: pinned,
                       supportsLocalModel: true, useAppleIntelligence: useAppleIntelligence, appleAvailability: appleAvailability,
                       availabilityWatchInterval: availabilityWatchInterval, watchNetwork: false, checksum: checksum)
    }

    @MainActor
    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    @MainActor
    func testDownloadsChecksAndInstallsOutsideBackups() async throws {
        let (data, sha) = payload()
        let transport = FakeModelTransport(data: data)
        let model = manifest(size: Int64(data.count), sha256: sha)
        let runner = FakeRunner(output: #"{"kind":"otp","code":"482913"}"#)
        let store = store(transport, manifest: model, runner: runner)
        store.start()
        await waitUntil { store.installed != nil }
        let installed = try XCTUnwrap(store.installed)
        XCTAssertEqual(installed.version, 1)
        XCTAssertEqual(installed.sha256, sha)
        XCTAssertNil(store.download)
        XCTAssertTrue(store.justFinished)
        let file = directory.appendingPathComponent(model.fileName)
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertEqual(store.modelPath, file.path)
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("download.json").path))
        XCTAssertEqual(transport.ranges, [nil])

        // Settings' Test reads the sample with the model and times it.
        store.runTest()
        await waitUntil { store.testResult != nil }
        XCTAssertEqual(store.testResult?.code, "482913")
        XCTAssertEqual(store.testResult?.failed, false)
        // The warm-up after the download read the synthetic messages once.
        await waitUntil { runner.prompts.count >= CodeModelSample.warmUp.count + 1 }
        XCTAssertGreaterThanOrEqual(runner.prompts.count, CodeModelSample.warmUp.count + 1)

        // A second launch finds the model on disk.
        let again = self.store(transport, manifest: model)
        XCTAssertEqual(again.installed, installed)

        store.remove()
        XCTAssertNil(store.installed)
        XCTAssertNil(store.modelPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor
    func testResumesWithARangeAfterTheNetworkDrops() async throws {
        let (data, sha) = payload()
        let transport = FakeModelTransport(data: data)
        transport.dropAfter = [600_000]
        let store = store(transport, manifest: manifest(size: Int64(data.count), sha256: sha))
        store.start()
        await waitUntil { store.download?.state == .failed(.offline) }
        XCTAssertEqual(store.download?.state, .failed(.offline))
        let kept = try XCTUnwrap(store.download?.received)
        XCTAssertGreaterThan(kept, 0)
        XCTAssertLessThan(kept, Int64(data.count))
        store.retry()
        await waitUntil { store.installed != nil }
        XCTAssertNotNil(store.installed)
        XCTAssertEqual(transport.ranges.count, 2)
        XCTAssertEqual(transport.ranges.last ?? nil, "bytes=\(kept)-")
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("continoid-otp-v1.gguf")), data)
    }

    @MainActor
    func testAppleIntelligenceAvailabilityWatchKeepsGemmaAsFallback() async throws {
        let (data, sha) = payload()
        let model = manifest(size: Int64(data.count), sha256: sha)
        var availability = AppleIntelligenceAvailability.unavailable
        let live = store(FakeModelTransport(data: data), manifest: model, useAppleIntelligence: true,
                         appleAvailability: { availability }, availabilityWatchInterval: 10_000_000)
        live.start()
        await waitUntil { live.installed != nil }
        let installed = try XCTUnwrap(live.installed)
        let file = directory.appendingPathComponent(model.fileName)
        XCTAssertFalse(live.appleIntelligenceAvailable)
        XCTAssertTrue(live.isReady)

        availability = .available
        await waitUntil { live.appleIntelligenceAvailable }
        XCTAssertTrue(live.appleIntelligenceAvailable)
        XCTAssertEqual(live.installed, installed)
        XCTAssertEqual(live.modelPath, file.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        availability = .preparing
        await waitUntil { live.systemAvailability == .preparing }
        XCTAssertFalse(live.appleIntelligenceAvailable)
        XCTAssertTrue(live.isReady, "Gemma is ready while Apple Intelligence prepares")
        let fallback = LocalCodeSource(engine: live.engine, preferred: FixedCodeSource(result: .failed(.unavailable)))
        let outcome = await CodeReader(source: fallback).read(text: "OTP 482913", sender: nil)
        XCTAssertEqual(outcome, .code("482913"))

        availability = .unavailable
        await waitUntil { live.systemAvailability == .unavailable }
        XCTAssertTrue(live.isReady)
        XCTAssertEqual(live.installed, installed)
    }

    @MainActor
    func testLaunchWithAppleIntelligenceReadyKeepsInstalledGemma() async throws {
        let (data, sha) = payload()
        let model = manifest(size: Int64(data.count), sha256: sha)
        let installing = store(FakeModelTransport(data: data), manifest: model)
        installing.start()
        await waitUntil { installing.installed != nil }
        let installed = try XCTUnwrap(installing.installed)
        let file = directory.appendingPathComponent(model.fileName)

        var availability = AppleIntelligenceAvailability.available
        let restored = store(FakeModelTransport(data: Data()), manifest: model, useAppleIntelligence: true, appleAvailability: { availability })
        XCTAssertTrue(restored.appleIntelligenceAvailable)
        XCTAssertEqual(restored.installed, installed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        restored.remove()
        XCTAssertTrue(restored.isReady)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        availability = .preparing
        restored.refreshSystemAvailability()
        XCTAssertFalse(restored.isReady)
        XCTAssertTrue(restored.isAvailable, "Gemma is offered when the system model is preparing")
    }

    @MainActor
    func testUserApprovedDownloadContinuesWhenAppleIntelligenceBecomesReady() async throws {
        let (data, sha) = payload(3_000_000)
        let model = manifest(size: Int64(data.count), sha256: sha)
        let transport = FakeModelTransport(data: data)
        transport.chunkDelay = 0.01
        var availability = AppleIntelligenceAvailability.unavailable
        let live = store(transport, manifest: model, useAppleIntelligence: true, appleAvailability: { availability })
        live.start()
        await waitUntil { (live.download?.received ?? 0) > 0 }
        availability = .available
        live.refreshSystemAvailability()
        XCTAssertNotNil(live.download)
        await waitUntil { live.installed != nil }
        XCTAssertNotNil(live.installed)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(model.fileName)), data)
    }

    @MainActor
    func testCancelledVerificationCannotInstallAnotherAttemptsPartial() async throws {
        let (data, sha) = payload(3_000_000)
        let model = manifest(size: Int64(data.count), sha256: sha)
        let files = CodeModelFiles(directory: directory)
        try files.prepare()
        try data.write(to: files.partial(model))
        try JSONEncoder().encode(CodeModelDownloadRecord(manifest: model, userPaused: true)).write(to: files.downloadRecord)
        let checksum = SuspendedFirstChecksum()
        let transport = FakeModelTransport(data: data)
        transport.chunkDelay = 0.03
        let live = store(transport, manifest: model, checksum: { await checksum.digest($0) })
        live.resume()
        let deadline = Date().addingTimeInterval(5)
        while !(await checksum.firstReadSuspended), Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        let suspended = await checksum.firstReadSuspended
        XCTAssertTrue(suspended)
        guard suspended else { live.cancel(); return }
        XCTAssertEqual(live.download?.state, .verifying)
        live.cancel()
        live.start()
        await waitUntil { (live.download?.received ?? 0) > 0 }
        await checksum.releaseFirstRead()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(live.installed, "A stale digest may not install the new partial")
        XCTAssertEqual(live.download?.state, .running)
        await waitUntil { live.installed != nil }
        XCTAssertNotNil(live.installed)
        XCTAssertEqual(try Data(contentsOf: files.model(model.fileName)), data)
    }

    @MainActor
    func testSettingsTestRejectsIncorrectSampleCodeAndReportsColdLoad() async throws {
        let (data, sha) = payload()
        let model = manifest(size: Int64(data.count), sha256: sha)
        let installing = store(FakeModelTransport(data: data), manifest: model)
        installing.start()
        await waitUntil { installing.installed != nil }
        XCTAssertNotNil(installing.installed)

        // The card number appears in the sample, so the normal message guard accepts it.
        let runner = FakeRunner(output: #"{"kind":"otp","code":"4417"}"#)
        let restored = store(FakeModelTransport(data: data), manifest: model, runner: runner)
        restored.runTest()
        await waitUntil { restored.testResult != nil }
        XCTAssertEqual(restored.testResult?.failed, true)
        XCTAssertNil(restored.testResult?.code)

        // A separate, cold engine answers correctly and the test retains its load feedback.
        let correct = store(FakeModelTransport(data: data), manifest: model)
        correct.runTest()
        await waitUntil { correct.testResult != nil }
        XCTAssertEqual(correct.testResult?.code, CodeModelSample.expectedCode)
        XCTAssertEqual(correct.testResult?.failed, false)
        XCTAssertEqual(correct.testResult?.loaded, true)
    }

    @MainActor
    func testSettingsTestUsesNotificationDeadline() async throws {
        let (data, sha) = payload()
        let model = manifest(size: Int64(data.count), sha256: sha)
        let installing = store(FakeModelTransport(data: data), manifest: model)
        installing.start()
        await waitUntil { installing.installed != nil }
        XCTAssertNotNil(installing.installed)
        let runner = FakeRunner(output: #"{"kind":"otp","code":"482913"}"#)
        runner.delay = 4
        let restored = store(FakeModelTransport(data: data), manifest: model, runner: runner)
        restored.runTest()
        await waitUntil(CodeModelInput.budget + 1) { restored.testResult != nil }
        let result = try XCTUnwrap(restored.testResult)
        XCTAssertTrue(result.failed)
        XCTAssertTrue(result.timedOut)
        XCTAssertNil(result.code)
        XCTAssertLessThan(result.seconds, CodeModelInput.budget + 1)
    }

    @MainActor
    func testPauseSurvivesARestartAndResumes() async throws {
        let (data, sha) = payload(3_000_000)
        let transport = FakeModelTransport(data: data)
        transport.chunkDelay = 0.03
        let model = manifest(size: Int64(data.count), sha256: sha)
        let first = store(transport, manifest: model)
        first.start()
        await waitUntil { (first.download?.received ?? 0) > 100_000 }
        first.pause()
        XCTAssertEqual(first.download?.state, .paused)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertLessThan(first.download?.received ?? 0, Int64(data.count))

        // The app quits and opens again: the download is still there, paused where it stopped.
        transport.chunkDelay = 0
        let second = store(transport, manifest: model)
        let restored = try XCTUnwrap(second.download)
        XCTAssertEqual(restored.state, .paused, "a pause by the user stays paused")
        XCTAssertGreaterThan(restored.received, 0)
        second.resume()
        await waitUntil { second.installed != nil }
        XCTAssertNotNil(second.installed)
        XCTAssertEqual(transport.ranges.last ?? nil, "bytes=\(restored.received)-")
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(model.fileName)), data)
    }

    @MainActor
    func testAnInterruptedDownloadCarriesOnAfterARestart() async throws {
        let (data, sha) = payload()
        let model = manifest(size: Int64(data.count), sha256: sha)
        // What a quit mid-download leaves: part of the file and a record that it was running.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.prefix(500_000).write(to: directory.appendingPathComponent(model.fileName + ".part"))
        try JSONEncoder().encode(CodeModelDownloadRecord(manifest: model, userPaused: false)).write(to: directory.appendingPathComponent("download.json"))
        let transport = FakeModelTransport(data: data)
        let store = store(transport, manifest: model)
        await waitUntil { store.installed != nil }
        XCTAssertNotNil(store.installed)
        XCTAssertEqual(transport.ranges, ["bytes=500000-"])
    }

    @MainActor
    func testServerThatIgnoresRangesStartsTheFileAgain() async throws {
        let (data, sha) = payload()
        let transport = FakeModelTransport(data: data)
        transport.dropAfter = [400_000]
        transport.ignoreRanges = true
        let store = store(transport, manifest: manifest(size: Int64(data.count), sha256: sha))
        store.start()
        await waitUntil { store.download?.state == .failed(.offline) }
        store.retry()
        await waitUntil { store.installed != nil }
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("continoid-otp-v1.gguf")), data)
    }

    @MainActor
    func testDamagedFileIsFetchedOnceMoreThenReported() async throws {
        let (data, _) = payload()
        let transport = FakeModelTransport(data: data)
        let store = store(transport, manifest: manifest(size: Int64(data.count), sha256: String(repeating: "0", count: 64)))
        store.start()
        await waitUntil { store.download?.state == .failed(.checksum) }
        XCTAssertEqual(store.download?.state, .failed(.checksum))
        XCTAssertEqual(transport.ranges, [nil, nil], "one automatic retry from the start")
        XCTAssertNil(store.installed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("continoid-otp-v1.gguf.part").path), "the damaged file is deleted")
    }

    @MainActor
    func testDamagedOnceThenGoodInstalls() async throws {
        let (data, sha) = payload()
        let transport = FakeModelTransport(data: data)
        transport.corruptFirst = true
        let store = store(transport, manifest: manifest(size: Int64(data.count), sha256: sha))
        store.start()
        await waitUntil { store.installed != nil }
        XCTAssertNotNil(store.installed)
        XCTAssertEqual(transport.ranges.count, 2)
    }

    @MainActor
    func testNotEnoughSpaceStopsBeforeDownloading() async {
        let (data, sha) = payload()
        let transport = FakeModelTransport(data: data)
        let store = store(transport, manifest: manifest(size: Int64(data.count), sha256: sha), space: 50_000_000)
        store.start()
        XCTAssertEqual(store.download?.state, .failed(.noSpace(needed: Int64(data.count), available: 50_000_000)))
        XCTAssertTrue(transport.ranges.isEmpty, "nothing was requested")
        store.cancel()
        XCTAssertNil(store.download)
    }

    @MainActor
    func testServerErrorsAreReportedAndCancelCleansUp() async {
        let (data, sha) = payload()
        let transport = FakeModelTransport(data: data)
        transport.status = 503
        let store = store(transport, manifest: manifest(size: Int64(data.count), sha256: sha))
        store.start()
        await waitUntil { store.download?.state == .failed(.server(503)) }
        XCTAssertEqual(store.download?.state, .failed(.server(503)))
        store.cancel()
        XCTAssertNil(store.download)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("download.json").path))
    }

    @MainActor
    func testAnUpdateFromTheManifestReplacesTheOldModel() async throws {
        let (one, shaOne) = payload(1_200_000)
        let (two, shaTwo) = payload(1_300_000)
        let transport = FakeModelTransport(data: one)
        let first = manifest(version: 1, size: Int64(one.count), sha256: shaOne)
        let second = manifest(version: 2, size: Int64(two.count), sha256: shaTwo)
        let store = store(transport, manifest: first, pinned: [second])
        store.start()
        await waitUntil { store.installed != nil }
        XCTAssertNil(store.update)

        transport.manifestBody = try JSONEncoder().encode(second)
        await store.refreshManifest(force: true)
        XCTAssertEqual(store.update, second)
        transport.data = two
        store.start()
        await waitUntil { store.installed?.version == 2 }
        XCTAssertEqual(store.installed?.version, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(first.fileName).path), "the old file is removed")
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(second.fileName)), two)
        XCTAssertNil(store.update)
    }
}

// MARK: - Fakes

extension LocalCodeEngine {
    /// Standalone runner tests use a dummy file. The opt-in benchmark supplies its own GGUF.
    convenience init(idleTimeout: TimeInterval = LocalCodeEngine.defaultIdleTimeout,
                     modelPath: @escaping @Sendable () -> String?, makeRunner: @escaping () -> LocalModelRunner) {
        self.init(idleTimeout: idleTimeout, modelPath: modelPath, openModel: { path in
            try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        }, makeRunner: makeRunner)
    }
}

final class FakeRunner: LocalModelRunner, @unchecked Sendable {
    var output: String
    var loadError: Error?
    var delay: TimeInterval = 0
    var firstCompletionGate: DispatchSemaphore?
    private let lock = NSLock()
    private(set) var loads = 0
    private var promptLog: [String] = []
    var prompts: [String] { lock.withLock { promptLog } }
    private(set) var unloads = 0
    private var loaded = false

    init(output: String) { self.output = output }

    func load(file: FileHandle) throws {
        if let loadError { throw loadError }
        loads += 1
        loaded = true
    }

    func complete(user: String, maxTokens: Int) throws -> String {
        precondition(loaded)
        lock.withLock { promptLog.append(user) }
        if let gate = firstCompletionGate {
            firstCompletionGate = nil
            _ = gate.wait(timeout: .now() + 5)
        }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return output
    }

    func unload() {
        if loaded { unloads += 1 }
        loaded = false
    }
}

private actor SuspendedFirstChecksum {
    private var first = true
    private var release: CheckedContinuation<Void, Never>?
    var firstReadSuspended: Bool { release != nil }

    func digest(_ url: URL) async -> String? {
        let digest = try? sha256Hex(of: url)
        if first {
            first = false
            await withCheckedContinuation { continuation in
                release = continuation
            }
        }
        return digest
    }

    func releaseFirstRead() {
        release?.resume()
        release = nil
    }
}

/// Serves `data` in 64 KB pieces, honouring Range unless told not to; can drop the connection
/// after a number of bytes (once per entry in `dropAfter`), corrupt the first body, or fail.
final class FakeModelTransport: CodeModelTransport, @unchecked Sendable {
    private let lock = NSLock()
    var data: Data
    var dropAfter: [Int] = []
    var ignoreRanges = false
    var corruptFirst = false
    var status = 200
    var chunkDelay: TimeInterval = 0
    var manifestBody = Data()
    private var requested: [String?] = []

    init(data: Data) { self.data = data }

    var ranges: [String?] {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }

    func get(_ url: URL, range: String?) -> AsyncThrowingStream<CodeModelTransportEvent, Error> {
        lock.lock()
        requested.append(range)
        let drop = dropAfter.isEmpty ? nil : dropAfter.removeFirst()
        let corrupt = corruptFirst
        corruptFirst = false
        let body = data
        let status = status
        let delay = chunkDelay
        let ignore = ignoreRanges
        lock.unlock()
        return AsyncThrowingStream { continuation in
            let task = Task {
                var start = 0
                if !ignore, let range, let from = Int(range.dropFirst(6).dropLast()) { start = from }
                guard status == 200 else {
                    continuation.yield(.response(status: status, contentRange: nil))
                    continuation.finish()
                    return
                }
                if start > 0 {
                    continuation.yield(.response(status: 206, contentRange: "bytes \(start)-\(body.count - 1)/\(body.count)"))
                } else {
                    continuation.yield(.response(status: 200, contentRange: nil))
                }
                var offset = start
                var sent = 0
                while offset < body.count {
                    if Task.isCancelled { return continuation.finish(throwing: CancellationError()) }
                    if let drop, sent >= drop { return continuation.finish(throwing: URLError(.networkConnectionLost)) }
                    let end = min(body.count, offset + 65_536)
                    var piece = body.subdata(in: offset..<end)
                    if corrupt, offset == 0 { piece[0] ^= 0xFF }
                    continuation.yield(.data(piece))
                    sent += piece.count
                    offset = end
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func fetch(_ url: URL) async throws -> (Int, Data) {
        (200, lock.withLock { manifestBody })
    }
}
