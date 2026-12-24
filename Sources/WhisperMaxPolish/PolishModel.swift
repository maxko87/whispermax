import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers
import WhisperMaxCore

/// The language model behind "Smarter clean-up" (see `Polish`), run on this Mac's GPU with Apple's MLX.
public final class PolishModel: @unchecked Sendable {
    /// Where it comes from: a fixed revision, so an update upstream never changes what WhisperMax types.
    public static let repository = "mlx-community/Qwen3.5-9B-MLX-4bit"
    public static let revision = "938d8919941c6e7efd3c7150eff7fe9d12afa631"
    /// The files it needs, with their sizes in bytes, for progress and for checking a download finished.
    public static let files: [(name: String, bytes: Int64)] = [
        ("config.json", 3_331),
        ("tokenizer.json", 19_989_343),
        ("tokenizer_config.json", 1_139),
        ("chat_template.jinja", 7_756),
        ("model.safetensors.index.json", 123_592),
        ("model-00001-of-00002.safetensors", 5_349_771_222),
        ("model-00002-of-00002.safetensors", 600_449_850),
    ]
    public static var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    private let container: ModelContainer
    private let stops: Set<Int>
    private let lead: Lead

    /// The model's state after reading `Polish.promptLead`, copied for each dictation so only the text is
    /// read then. Touched only inside `container.perform`, which runs one call at a time.
    private final class Lead: @unchecked Sendable {
        var tokens: [Int] = []
        var cache: [KVCache] = []
    }

    private init(container: ModelContainer, stops: Set<Int>, lead: Lead) {
        self.container = container
        self.stops = stops
        self.lead = lead
    }

    /// Loads the model from a folder holding `files`. Takes a few seconds; keep the result.
    public static func load(from folder: URL) async throws -> PolishModel {
        // MLX keeps freed buffers for reuse; a dictation app should not sit on gigabytes it no longer needs.
        MLX.Memory.cacheLimit = 256 * 1024 * 1024
        let container = try await LLMModelFactory.shared.loadContainer(from: folder, using: TokenizerFromFolder())
        let stops: Set<Int> = await container.perform { context in
            Set(["<|im_end|>", "<|endoftext|>"].compactMap { context.tokenizer.convertTokenToId($0) })
        }
        let lead = Lead()
        try await container.perform { context in
            let tokens = context.tokenizer.encode(text: Polish.promptLead, addSpecialTokens: false)
            let cache = try context.model.newCache(parameters: nil)
            let output = context.model(LMInput.Text(tokens: MLXArray(tokens))[text: .newAxis], cache: cache, state: nil)
            eval(output.logits)
            eval(cache.flatMap { $0.state })
            lead.tokens = tokens
            lead.cache = cache
        }
        let model = PolishModel(container: container, stops: stops, lead: lead)
        _ = await model.polish("Hello there.", deadline: .distantFuture)  // the first answer is slow; get it over with
        return model
    }

    public struct Answer: Sendable {
        public let text: String
        /// Seconds spent reading the prompt, and in all.
        public let reading: Double, total: Double
        public let pieces: Int
    }

    /// What the model makes of `text`, unchecked (see `Polish.accept`), or nil when `deadline` passed or the
    /// task was cancelled before it finished.
    public func polish(_ text: String, deadline: Date) async -> Answer? {
        let stops = self.stops, lead = self.lead
        return try? await container.perform { context -> Answer? in
            let start = Date()
            var prompt = context.tokenizer.encode(text: Polish.prompt(text), addSpecialTokens: false)
            let wordsIn = context.tokenizer.encode(text: text, addSpecialTokens: false).count
            let parameters = GenerateParameters(maxTokens: Polish.pieceLimit(forTextPieces: wordsIn), temperature: 0)
            // Start from the state after the instructions, when the prompt begins with exactly those pieces.
            var cache: [KVCache]? = nil
            if !lead.cache.isEmpty, prompt.count > lead.tokens.count, prompt.starts(with: lead.tokens) {
                prompt.removeFirst(lead.tokens.count)
                cache = lead.cache.map { $0.copy() }
            }
            var iterator = try TokenIterator(
                input: LMInput(tokens: MLXArray(prompt)), model: context.model, cache: cache, parameters: parameters)
            var out: [Int] = [], reading = 0.0
            while let token = autoreleasepool(invoking: { iterator.next() }) {
                if reading == 0 { reading = Date().timeIntervalSince(start) }
                if stops.contains(token) { break }
                out.append(token)
                if Task.isCancelled || Date() > deadline { return nil }
            }
            let answer = context.tokenizer.decode(tokenIds: out, skipSpecialTokens: true)
            return Answer(text: answer, reading: reading, total: Date().timeIntervalSince(start), pieces: out.count)
        } ?? nil
    }

    /// Gives back the memory MLX kept for reuse. The model itself goes when the last reference does.
    public static func releaseMemory() {
        MLX.Memory.clearCache()
    }
}

/// Loads the tokenizer from the model's folder with Hugging Face's swift-transformers.
private struct TokenizerFromFolder: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?, additionalContext: [String: any Sendable]?) throws -> [Int] {
        try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
    }
}
