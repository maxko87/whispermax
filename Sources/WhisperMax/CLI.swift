import CoreML
import Foundation
import WhisperKit
import WhisperMaxCore

/// Command-line harness that runs audio files through exactly the same model, options and cleanup
/// as live dictation, and prints timings. Used to benchmark models.
///
///   WhisperMax --transcribe a.wav b.m4a [--model <id>] [--encoder ane|gpu] [--vocab "Acme, Kubernetes"]
enum CLI {
    static func run() -> Never {
        Task {
            do {
                try await main()
                exit(0)
            } catch {
                FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
                exit(1)
            }
        }
        dispatchMain()
    }

    private static func value(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private static func main() async throws {
        if CommandLine.arguments.contains("--apple") {
            if #available(macOS 26.0, *) { try await appleMain() } else { print("needs macOS 26") }
            return
        }
        let args = CommandLine.arguments
        let modelID = value("--model") ?? ModelOption.recommendedID
        let vocab = value("--vocab") ?? ""
        let files = fileArgs()

        var folder = Transcriber.modelFolder(modelID)
        if !FileManager.default.fileExists(atPath: folder.appendingPathComponent("AudioEncoder.mlmodelc").path) {
            print("Downloading \(modelID)…")
            folder = try await WhisperKit.download(variant: modelID, downloadBase: Transcriber.baseFolder) { p in
                let pct = Int(p.fractionCompleted * 100)
                if pct % 10 == 0 { print("  \(pct)%") }
            }
            FileManager.default.createFile(atPath: folder.appendingPathComponent(".whispermax-complete").path, contents: Data())
            print("Saved to \(folder.path)")
        }

        func units(_ name: String?) -> MLComputeUnits {
            switch name { case "gpu": return .cpuAndGPU; case "cpu": return .cpuOnly; case "all": return .all; default: return .cpuAndNeuralEngine }
        }
        let encoder = units(value("--encoder"))
        let decoder = units(value("--decoder"))
        let loadStart = Date()
        let kit = try await WhisperKit(WhisperKitConfig(
            model: modelID, downloadBase: Transcriber.baseFolder, modelFolder: folder.path,
            tokenizerFolder: Transcriber.baseFolder,
            computeOptions: ModelComputeOptions(audioEncoderCompute: encoder, textDecoderCompute: decoder),
            verbose: false, logLevel: .error, prewarm: false, load: true, download: false))
        print(String(format: "Loaded %@ in %.1fs (encoder %@, decoder %@)", modelID, Date().timeIntervalSince(loadStart), value("--encoder") ?? "ane", value("--decoder") ?? "ane"))

        let englishOnly = ModelOption.named(modelID)?.englishOnly ?? modelID.hasSuffix(".en")
        var prompt: [Int]?
        if !vocab.isEmpty, let tokenizer = kit.tokenizer {
            prompt = tokenizer.encode(text: " " + vocab).filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }
        let options = Transcriber.options(language: "en", englishOnly: englishOnly, prompt: prompt)
        _ = try? await kit.transcribe(audioArray: [Float](repeating: 0.01, count: 16_000), decodeOptions: options)

        for file in files {
            let samples = try AudioRecorder.loadFile(URL(fileURLWithPath: file))
            let summary = AudioAnalysis.summarize(samples)
            let start = Date()
            let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
            let elapsed = Date().timeIntervalSince(start)
            let text = TextCleanup.clean(TextCleanup.join(results.map(\.text)))
            print(String(format: "%@\t%.1fs audio\t%.2fs to transcribe\tspeech=%.1fs", (file as NSString).lastPathComponent, summary.duration, elapsed, summary.speechSeconds))
            if let t = results.first?.timings {
                print(String(format: "  mel %.0fms, encode %.0fms x%.0f, decode loop %.0fms (%.0f tokens, %.1fms/token)", t.logmels * 1000, t.encoding * 1000, t.totalEncodingRuns, t.decodingLoop * 1000, t.totalDecodingLoops, t.decodingLoop * 1000 / max(1, t.totalDecodingLoops)))
            }
            print("  → \(text)")
        }
    }

    private static func fileArgs() -> [String] {
        let args = CommandLine.arguments
        let flagsWithValues: Set<String> = ["--model", "--encoder", "--decoder", "--vocab"]
        var files: [String] = []
        var i = 1
        while i < args.count {
            if flagsWithValues.contains(args[i]) { i += 2; continue }
            if !args[i].hasPrefix("--") { files.append(args[i]) }
            i += 1
        }
        return files
    }

    /// Streams each file in real time (as a live microphone would), then measures how long the
    /// final text takes once the audio ends.
    @available(macOS 26.0, *)
    private static func appleMain() async throws {
        guard let locale = await AppleSpeechSession.supportedLocale(for: "en") else { print("no locale"); return }
        if !(await AppleSpeechSession.isInstalled(locale: locale)) {
            print("Installing Apple speech assets for \(locale.identifier)…")
            try await AppleSpeechSession.ensureInstalled(locale: locale)
        }
        let vocab = (value("--vocab") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for file in fileArgs() {
            let samples = try AudioRecorder.loadFile(URL(fileURLWithPath: file))
            let setupStart = Date()
            let session = try await AppleSpeechSession(locale: locale, vocabulary: vocab)
            let setup = Date().timeIntervalSince(setupStart)
            let chunk = 1600 // 100 ms
            var i = 0
            while i < samples.count {
                session.append(Array(samples[i..<min(i + chunk, samples.count)]))
                i += chunk
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            let start = Date()
            let raw = try await session.finish()
            let elapsed = Date().timeIntervalSince(start)
            print(String(format: "%@\t%.1fs audio\tsetup %.2fs\tfinal text %.2fs after audio ended", (file as NSString).lastPathComponent, Double(samples.count) / 16000, setup, elapsed))
            print("  → \(TextCleanup.clean(raw))")
        }
    }
}
