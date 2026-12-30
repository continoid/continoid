import Foundation
import CLlamaRuntime

/// The on-device code model through llama.cpp's Apple framework (MIT), with Metal. One context of
/// 512 tokens (the prompt is about 82 tokens, the answer about 13), greedy decoding, the model's own
/// chat template. llama.cpp's log is switched off, so message text can never reach a log.
final class LlamaRunner: LocalModelRunner {
    private static let contextTokens: UInt32 = 512
    // Swift's type initializer serializes backend setup. The handle remains open for the
    // process lifetime because llama owns shared backend state and retains the log callback.
    private static let backend: ContinoidLlamaAPI? = {
        guard let api = resolveAPI() else { return nil }
        api.log_set({ _, _, _ in }, nil)
        api.backend_init()
        return api
    }()

    static var frameworkBinary: URL? {
        if Bundle.main.bundleURL.pathExtension == "app" {
            // Packaged apps must only load the framework inside their signed bundle.
            return Bundle.main.privateFrameworksURL?.appendingPathComponent("llama.framework/llama")
        }
        // A SwiftPM test or command-line build has no app bundle.
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return package.appendingPathComponent(".build/artifacts/macos/llama/llama.xcframework/macos-arm64_x86_64/llama.framework/llama")
    }

    static func resolveAPI(version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
                           binary: () -> URL? = { frameworkBinary }) -> ContinoidLlamaAPI? {
        guard localCodeModelSupported(version), let url = binary(), url.isFileURL,
              let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST) else { return nil }
        var api = ContinoidLlamaAPI()
        guard loadLlamaAPI(handle, &api) else {
            dlclose(handle)
            return nil
        }
        return api
    }

    private var api: ContinoidLlamaAPI?
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    private var vocab: OpaquePointer?
    private var template: String?

    deinit { unload() }

    func load(file: FileHandle) throws {
        unload()
        guard let api = Self.backend else { throw LocalModelError.loadFailed }
        self.api = api
        var modelParams = api.model_default_params()
        modelParams.n_gpu_layers = 99
        // Keep using the verified file even if the directory entry is replaced during loading.
        let descriptor = dup(file.fileDescriptor)
        guard descriptor >= 0 else { throw LocalModelError.loadFailed }
        guard let stream = fdopen(descriptor, "rb") else {
            Darwin.close(descriptor)
            throw LocalModelError.loadFailed
        }
        defer { fclose(stream) }
        guard let loaded = api.model_load_from_file_ptr(stream, modelParams) else { throw LocalModelError.loadFailed }
        var contextParams = api.context_default_params()
        contextParams.n_ctx = Self.contextTokens
        contextParams.n_batch = Self.contextTokens
        contextParams.n_ubatch = Self.contextTokens
        let threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        contextParams.n_threads = threads
        contextParams.n_threads_batch = threads
        contextParams.no_perf = true
        guard let created = api.init_from_model(loaded, contextParams) else {
            api.model_free(loaded)
            throw LocalModelError.contextFailed
        }
        let chain = api.sampler_chain_init(api.sampler_chain_default_params())
        api.sampler_chain_add(chain, api.sampler_init_greedy())
        model = loaded
        context = created
        sampler = chain
        vocab = api.model_get_vocab(loaded)
        template = api.model_chat_template(loaded, nil).map { String(cString: $0) }
    }

    func unload() {
        guard let api else { return }
        self.api = nil
        if let sampler { api.sampler_free(sampler) }
        if let context { api.free(context) }
        if let model { api.model_free(model) }
        sampler = nil
        context = nil
        model = nil
        vocab = nil
        template = nil
    }

    func complete(user: String, maxTokens: Int) throws -> String {
        guard let api, let context, let sampler, let vocab else { throw LocalModelError.loadFailed }
        let prompt = formatted(user, api: api)
        // A template that already starts with the BOS marker must not get a second one.
        var tokens = try tokenize(prompt, addSpecial: !prompt.hasPrefix("<bos>"), vocab: vocab, api: api)
        guard !tokens.isEmpty, tokens.count + maxTokens < Int(Self.contextTokens) else { throw LocalModelError.promptTooLong }
        api.memory_clear(api.get_memory(context), true)
        api.sampler_reset(sampler)
        let prefill = tokens.withUnsafeMutableBufferPointer { buffer in
            api.decode(context, api.batch_get_one(buffer.baseAddress, Int32(buffer.count)))
        }
        guard prefill == 0 else { throw LocalModelError.decodeFailed }
        var bytes: [UInt8] = []
        var piece = [CChar](repeating: 0, count: 64)
        for _ in 0..<maxTokens {
            var token = api.sampler_sample(sampler, context, -1)
            if api.vocab_is_eog(vocab, token) { break }
            let count = api.token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if count > 0 { bytes += piece[0..<Int(count)].map { UInt8(bitPattern: $0) } }
            if CodeModelPrompt.isComplete(String(decoding: bytes, as: UTF8.self)) { break }
            let step = api.decode(context, api.batch_get_one(&token, 1))
            guard step == 0 else { throw LocalModelError.decodeFailed }
        }
        tokens.removeAll()
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The user message in the model's chat template (Gemma's turn markers).
    private func formatted(_ user: String, api: ContinoidLlamaAPI) -> String {
        let fallback = "<start_of_turn>user\n\(user)<end_of_turn>\n<start_of_turn>model\n"
        guard let template else { return fallback }
        return template.withCString { templatePointer in
            "user".withCString { role in
                user.withCString { content in
                    var message = llama_chat_message(role: role, content: content)
                    var buffer = [CChar](repeating: 0, count: user.utf8.count * 2 + 256)
                    var length = api.chat_apply_template(templatePointer, &message, 1, true, &buffer, Int32(buffer.count))
                    if length > Int32(buffer.count) {
                        buffer = [CChar](repeating: 0, count: Int(length) + 1)
                        length = api.chat_apply_template(templatePointer, &message, 1, true, &buffer, Int32(buffer.count))
                    }
                    guard length > 0 else { return fallback }
                    return String(decoding: buffer[0..<Int(length)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
                }
            }
        }
    }

    private func tokenize(_ text: String, addSpecial: Bool, vocab: OpaquePointer, api: ContinoidLlamaAPI) throws -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
        var count = api.tokenize(vocab, text, length, &tokens, Int32(tokens.count), addSpecial, true)
        if count < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-count))
            count = api.tokenize(vocab, text, length, &tokens, Int32(tokens.count), addSpecial, true)
        }
        guard count >= 0 else { throw LocalModelError.promptTooLong }
        return Array(tokens.prefix(Int(count)))
    }
}
