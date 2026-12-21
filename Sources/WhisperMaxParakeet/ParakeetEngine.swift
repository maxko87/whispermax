import CoreML
import FluidAudio
import Foundation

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
    private let manager: AsrManager
    private let decoderLayers: Int
    private let serial = Serial()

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
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        let engine = ParakeetEngine(variant: variant, manager: manager, decoderLayers: await manager.decoderLayerCount)
        // The first run after loading is slow; do it now instead of on the first dictation.
        _ = try? await engine.transcribe((0..<32_000).map { Float(sin(Double($0) * 0.05)) * 0.05 })
        return engine
    }

    /// 16 kHz mono samples in, text out (with punctuation and capitals).
    public func transcribe(_ samples: [Float]) async throws -> String {
        // The model needs at least 0.3 s; pad very short clips with silence.
        let minimum = 8_000
        let audio = samples.count >= minimum ? samples : samples + [Float](repeating: 0, count: minimum - samples.count)
        let manager = manager
        let layers = decoderLayers
        return try await serial.run {
            var state = TdtDecoderState.make(decoderLayers: layers)
            return try await manager.transcribe(audio, decoderState: &state).text
        }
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
