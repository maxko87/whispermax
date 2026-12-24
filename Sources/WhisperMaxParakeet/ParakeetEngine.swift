import CoreML
import FluidAudio
import Foundation
import WhisperMaxCore

/// NVIDIA's Parakeet TDT speech models, run on the Neural Engine through FluidAudio.
/// About ten times faster than Whisper Large v3 Turbo: a 10 second clip takes about 0.1 s on an M1 Max.
/// Models download from Hugging Face (FluidInference) on first use, never bundled.
public final class ParakeetEngine: @unchecked Sendable {
    public enum Variant: String, CaseIterable, Sendable {
        /// English only, the most accurate on English.
        case englishV2 = "parakeet-tdt-0.6b-v2"
        /// 25 European languages, detected automatically.
        case multilingualV3 = "parakeet-tdt-0.6b-v3"

        var version: AsrModelVersion {
            switch self {
            case .englishV2: return .v2
            case .multilingualV3: return .v3
            }
        }

        var repo: Repo {
            switch self {
            case .englishV2: return .parakeetV2
            case .multilingualV3: return .parakeetV3
            }
        }
    }

    public let variant: Variant
    /// Gets the text and the words the model was unsure of (lower case), and may mend some of them.
    public var mend: (@Sendable (String, Set<String>) -> String)?
    private let manager: AsrManager
    private let decoderLayers: Int
    private let serial = Serial()
    private let lock = NSLock()
    private var checker: CtcModels?

    /// How sure the word checker must be before a word from the screen replaces what was heard.
    /// Strict on purpose: a wrong swap costs more than a miss.
    nonisolated(unsafe) public static var wordThresholds = VocabularyBoostingSession.Thresholds(cbw: 0, minSimilarity: 0.6)

    /// Runs calls strictly one after another. AsrManager is an actor, but an actor lets a second
    /// call start while the first is waiting on the model, and a warm-up pass must never interleave
    /// with a real transcription.
    private actor Serial {
        private var tail: Task<Void, Never>?

        func run<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
            let previous = tail
            let task = Task { () async throws -> T in
                await previous?.value
                return try await work()
            }
            tail = Task { _ = try? await task.value }
            return try await task.value
        }
    }

    private init(variant: Variant, manager: AsrManager, decoderLayers: Int) {
        self.variant = variant
        self.manager = manager
        self.decoderLayers = decoderLayers
    }

    /// Where `variant` lives under `base` (WhisperMax keeps it next to the Whisper models).
    public static func folder(_ variant: Variant, base: URL) -> URL {
        base.appendingPathComponent(variant.repo.folderName, isDirectory: true)
    }

    public static func isDownloaded(_ variant: Variant, base: URL) -> Bool {
        AsrModels.modelsExist(at: folder(variant, base: base), version: variant.version)
    }

    /// Downloads (if needed), compiles for this Mac and loads the model. `progress` gets 0...1 while
    /// downloading; the first compile afterwards can take a few minutes.
    public static func load(_ variant: Variant, base: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws -> ParakeetEngine {
        let models = try await AsrModels.downloadAndLoad(
            to: folder(variant, base: base),
            version: variant.version,
            progressHandler: { update in
                if case .downloading = update.phase { progress?(update.fractionCompleted) }
            }
        )
        // For v2, WhisperMax looks for skipped speech itself (see MissedSpeech). v3 writes "uh" down,
        // so FluidAudio's own search rarely has anything to do there.
        let manager = AsrManager(config: ASRConfig(seamGapRepair: variant != .englishV2))
        try await manager.loadModels(models)
        let engine = ParakeetEngine(variant: variant, manager: manager, decoderLayers: await manager.decoderLayerCount)
        // The first run after loading is slow; do it now instead of on the first dictation.
        _ = try? await engine.transcribe((0..<32_000).map { Float(sin(Double($0) * 0.05)) * 0.05 })
        return engine
    }

    /// What was already decoded of a recording that is still growing. Transcribing it again with the
    /// same memory only costs the part that is new: audio past 15 seconds is decoded in overlapping
    /// windows, and those that have not changed are not decoded twice. The text is the same either way.
    public final class Memory: @unchecked Sendable {
        fileprivate let windows = BatchWindowReuseContext(maximumEntries: 8)
        private let lock = NSLock()
        private var listens: [Range<Int>: ASRResult] = [:]
        private var words: Task<VocabularyBoostingSession?, Never>?
        public init() {}

        /// The words from the screen to listen for in this dictation, being got ready.
        fileprivate func listen(for words: Task<VocabularyBoostingSession?, Never>) { lock.withLock { self.words = words } }
        fileprivate var wordsToListenFor: Task<VocabularyBoostingSession?, Never>? { lock.withLock { words } }

        /// What a second listen to these samples gave. They don't change as the recording grows.
        fileprivate func listened(to part: Range<Int>) -> ASRResult? { lock.withLock { listens[part] } }
        fileprivate func keep(_ result: ASRResult, for part: Range<Int>) { lock.withLock { listens[part] = result } }
    }

    /// The word checker: a small second model (English only, about 100 MB, downloaded once) that tells
    /// whether a word from the screen fits the recording better than what was heard.
    public func loadWordChecker(base: URL) async throws {
        guard variant == .englishV2, lock.withLock({ checker == nil }) else { return }
        let models = try await CtcModels.downloadAndLoad(to: base.appendingPathComponent("parakeet-ctc-110m-coreml", isDirectory: true), variant: .ctc110m)
        lock.withLock { checker = models }
    }

    /// Listen for these words (names and terms from the screen) in the dictation `memory` belongs to.
    /// Gets them ready in the background; transcribing does not wait for it unless they are needed.
    public func listen(for terms: [String], in memory: Memory) {
        guard !terms.isEmpty, let models = lock.withLock({ checker }) else { return }
        // Names ("Okafor", "Pydantic") may be heard quite differently; ordinary lower-case words must be close.
        let vocabulary = CustomVocabularyContext(terms: terms.map {
            CustomVocabularyTerm(text: $0, minSimilarity: $0.contains(where: \.isUppercase) ? nil : 0.7)
        })
        memory.listen(for: Task {
            try? await VocabularyBoostingSession(
                vocabulary: vocabulary, ctcModels: models,
                config: VocabularyRescorer.Config(spotterRescueEnabled: false), thresholds: Self.wordThresholds)
        })
    }

    /// 16 kHz mono samples in, text out (with punctuation and capitals).
    public func transcribe(_ samples: [Float], memory: Memory? = nil) async throws -> String {
        // The model needs at least 0.3 s; pad very short clips with silence.
        let minimum = 8_000
        let audio = samples.count >= minimum ? samples : samples + [Float](repeating: 0, count: minimum - samples.count)
        let manager = manager
        let layers = decoderLayers
        // Short recordings too: in a single pass the model can stop after the first sentence.
        let checks = variant == .englishV2
        let mend = checks ? mend : nil
        let heard: (text: String, pieces: [MissedSpeech.Piece]) = try await serial.run {
            var state = TdtDecoderState.make(decoderLayers: layers)
            let result = try await manager.transcribe(audio, decoderState: &state, reuse: memory?.windows)
            // The model sometimes writes nothing at all for a clear "Yes" or "1776".
            if !result.text.contains(where: { $0.isLetter || $0.isNumber }), MissedSpeech.soundSteps(audio).filter({ $0 }).count >= 2 {
                for other in Self.otherWays(to: audio) {
                    var state = TdtDecoderState.make(decoderLayers: layers)
                    let heard = try await manager.transcribe(other, decoderState: &state)
                    if heard.text.contains(where: { $0.isLetter || $0.isNumber }) { return (heard.text, []) }
                }
            }
            guard checks else { return (result.text, []) }
            var heard = await Self.addMissedSpeech(to: result, audio: audio) { part in
                if let known = memory?.listened(to: part) { return known }
                var state = TdtDecoderState.make(decoderLayers: layers)
                let heard = try await manager.transcribe(Array(audio[part]), decoderState: &state)
                memory?.keep(heard, for: part)
                return heard
            }
            // A name or term from the screen that the recording fits better than what was heard.
            if heard.text == result.text, let timings = result.tokenTimings, let words = await memory?.wordsToListenFor?.value,
               words.hasCTCRescoringCandidates(text: result.text, tokenTimings: timings),
               let checked = await words.rescore(text: result.text, tokenTimings: timings, audioSamples: audio), checked.wasModified {
                heard.text = ScreenWordGuard.keep(heard: heard.text, checked: checked.text)
            }
            guard let mend else { return heard }
            let doubted = Self.doubted(in: heard.pieces)
            return (doubted.isEmpty ? heard.text : mend(heard.text, doubted), heard.pieces)
        }
        return heard.text
    }

    /// The words with a piece the model gave less than a 90% chance, in lower case without punctuation.
    static func doubted(in pieces: [MissedSpeech.Piece]) -> Set<String> {
        Set(words(in: pieces).filter { $0.sure < 0.9 }.map { $0.text.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted) }.filter { !$0.isEmpty })
    }

    /// Whole words, each as sure as its least sure piece. Marks don't count.
    private static func words(in pieces: [MissedSpeech.Piece]) -> [(text: String, sure: Float)] {
        var words: [(text: String, sure: Float)] = []
        for piece in pieces {
            let text = piece.text.trimmingCharacters(in: CharacterSet(charactersIn: " ▁"))
            if words.isEmpty || piece.text.first == " " || piece.text.first == "▁" { words.append((text: "", sure: 1)) }
            words[words.count - 1].text += text
            if text.contains(where: \.isLetter) { words[words.count - 1].sure = min(words[words.count - 1].sure, piece.confidence) }
        }
        return words.filter { !$0.text.isEmpty }
    }

    /// The most audio the model takes in one pass.
    private static let windowSamples = ASRConstants.maxModelSamples

    /// The same short recording presented differently: more silence behind it, then in front with a trace
    /// of noise, then quieter. One of these nearly always works when the recording as it is gives nothing.
    static func otherWays(to audio: [Float]) -> [[Float]] {
        guard audio.count + 24_000 <= windowSamples else { return [] }
        var seed: UInt32 = 1
        func noise() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return (Float(seed >> 16) / 32_768 - 1) * 0.0005 }
        let second = [Float](repeating: 0, count: 16_000)
        return [audio + second, (second + audio + second[..<8_000]).map { $0 + noise() }, audio.map { $0 * 0.12 }]
    }

    /// Listens again to stretches of a recording that have sound but no words. Costs one short
    /// pass (about 0.08 s) when there is such a stretch, up to four when much is missing, nothing otherwise.
    private static func addMissedSpeech(
        to result: ASRResult, audio: [Float], listen: @escaping @Sendable (Range<Int>) async throws -> ASRResult
    ) async -> (text: String, pieces: [MissedSpeech.Piece]) {
        func pieces(_ result: ASRResult?, from offset: Double = 0) -> [MissedSpeech.Piece] {
            (result?.tokenTimings ?? []).map {
                .init(text: $0.token, start: $0.startTime + offset, end: $0.endTime + offset, confidence: $0.confidence)
            }
        }
        let sound = MissedSpeech.soundSteps(audio)
        let original = pieces(result)
        var text = original
        var tried: Set<[Double]> = []
        // Again after an addition, in case it filled only part of a hole.
        for _ in 0..<3 {
            let holes = MissedSpeech.holes(in: text, sound: sound).filter { tried.insert([$0.start, $0.end]).inserted }
            let current = text
            var found = await withTaskGroup(of: (hole: MissedSpeech.Hole, words: [MissedSpeech.Piece]).self) { group in
                for hole in holes {
                    group.addTask {
                        for part in MissedSpeech.tries(for: hole, count: audio.count, limit: windowSamples) {
                            let start = Double(part.lowerBound) / MissedSpeech.sampleRate
                            let heard = pieces(try? await listen(part), from: start)
                            let cutOff = Double(part.upperBound) / MissedSpeech.sampleRate < hole.end - MissedSpeech.step
                            let words = MissedSpeech.words(from: heard, in: hole, of: current, cutOff: cutOff)
                            if !words.isEmpty { return (hole, words) }
                        }
                        return (hole, [])
                    }
                }
                var found: [(hole: MissedSpeech.Hole, words: [MissedSpeech.Piece])] = []
                for await one in group where !one.words.isEmpty { found.append(one) }
                return found
            }
            if found.isEmpty { break }
            found.sort { $0.hole.index > $1.hole.index }  // from the end, so the earlier places stay right
            for (hole, words) in found { MissedSpeech.insert(words, at: hole.index, into: &text) }
        }
        return (text == original ? result.text : text.map(\.text).joined().trimmingCharacters(in: .whitespaces), text)
    }

    /// A throwaway pass over half a second of silence (about 0.05 s of work). The Neural Engine
    /// runs a pass about 0.08 s slower when it has been idle for even a few seconds, so dictation
    /// calls this when the key goes down and every second while recording.
    public func warmUp() async {
        _ = try? await transcribe([Float](repeating: 0, count: 8_000))
    }

    public static func delete(_ variant: Variant, base: URL) {
        try? FileManager.default.removeItem(at: folder(variant, base: base))
    }
}
