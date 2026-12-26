import CoreML
import FluidAudio
import Foundation

/// Cohere Transcribe 2.0 (2B parameters, Apache 2.0), run on the Neural Engine through FluidAudio.
/// More accurate than Parakeet v2 on dictation, but every call runs the encoder over a full
/// 35-second window, so text takes about a second after the key is let go (measured on an M1 Max
/// and an M4). The model is FP16 only (INT8 ruins its output): about 4.3 GB on disk and in memory.
public final class CohereEngine: @unchecked Sendable {
    private let pipeline = CoherePipeline()
    private let models: CoherePipeline.LoadedModels
    private let serial = Serial()

    /// Runs calls strictly one after another: CoherePipeline is an actor, and an actor lets a second
    /// call start while the first is waiting on the model.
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

    private init(models: CoherePipeline.LoadedModels) {
        self.models = models
    }

    private static let repo = Repo.cohereTranscribe2Coreml
    /// "base": the encoder, decoder and vocabulary without the word timestamp heads, which
    /// dictation doesn't use.
    private static let variant = "base"
    private static let completeMarker = ".whispermax-complete"
    /// The files are about 4.25 GB. The repository holds 25 GB (other encoders and the uncompiled
    /// models), so refuse a listing over 5 GB rather than fill someone's disk if it ever changes.
    public static let downloadLimit: Int64 = 5_000_000_000

    /// Where the model lives under `base` (next to the Parakeet models).
    public static func folder(base: URL) -> URL {
        base.appendingPathComponent(repo.folderName, isDirectory: true)
    }

    public static func isDownloaded(base: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder(base: base).appendingPathComponent(completeMarker).path)
    }

    public static func delete(base: URL) {
        try? FileManager.default.removeItem(at: folder(base: base))
    }

    /// Downloads (if needed) and loads the model. `progress` gets 0...1 while downloading.
    public static func load(base: URL, limit: Int64 = downloadLimit,
                            progress: (@Sendable (Double) -> Void)? = nil) async throws -> CohereEngine {
        let folder = folder(base: base)
        if !isDownloaded(base: base) {
            // Resumes where an interrupted download stopped. Repo downloads count the download as
            // the first half of the work, so double it.
            try await ModelHub.download(repo, to: base, variant: variant, config: DownloadConfig(maxTotalBytes: limit)) { update in
                if case .downloading = update.phase { progress?(min(1, update.fractionCompleted * 2)) }
            }
            try Task.checkCancellation()
            FileManager.default.createFile(atPath: folder.appendingPathComponent(completeMarker).path, contents: Data())
            progress?(1)
        }
        let models = try await CoherePipeline.loadModels(
            encoderDir: folder, decoderDir: folder, vocabDir: folder,
            model: .transcribe2, computeUnits: .cpuAndNeuralEngine, wordTimestamps: false)
        let engine = CohereEngine(models: models)
        // The first run after loading is slow; do it now instead of on the first dictation.
        _ = try? await engine.transcribe((0..<32_000).map { Float(sin(Double($0) * 0.05)) * 0.05 })
        return engine
    }

    /// 16 kHz mono samples in, English text out (with punctuation and capitals).
    public func transcribe(_ samples: [Float]) async throws -> String {
        // Pad very short clips with silence, as for Parakeet.
        let minimum = 4_800
        let audio = samples.count < minimum ? samples + [Float](repeating: 0, count: minimum - samples.count) : samples
        let pipeline = self.pipeline
        let models = self.models
        return try await serial.run {
            let result = try await pipeline.transcribeLong(
                audio: audio, models: models, language: .english, transcriptMode: .clean)
            return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
