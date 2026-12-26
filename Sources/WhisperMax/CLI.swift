import CoreML
import Foundation
import WhisperKit
import WhisperMaxCore
import WhisperMaxParakeet
import WhisperMaxPolish

/// Command-line harness that runs audio files through exactly the same model, options and cleanup
/// as live dictation, and prints timings. Used to benchmark models.
///
///   WhisperMax --transcribe a.wav b.m4a [--model <id>] [--encoder ane|gpu] [--vocab "Acme, Kubernetes"]
///              [--runs 3] [--gap 30] [--clean-up] [--raw] [--live eager|long [--keep-warm]]
///
/// --raw also prints what the speech model wrote before any tidying.
/// --model takes a Whisper id or parakeet-tdt-0.6b-v2 / parakeet-tdt-0.6b-v3. --runs repeats each
/// file and reports the median. --gap waits that many seconds before each file, to see how much
/// slower the first dictation after a pause is. --live plays each file in real time, as if spoken,
/// transcribes finished stretches during playback the way dictation does (eager: at every pause
/// after a few seconds; long: only after 20 seconds), and times the text from the end of the audio.
///
///   WhisperMax --polish-texts in.json out.json [--model-folder <dir>] [--patience <seconds>]
///
/// Smarter clean-up on texts instead of audio: in.json maps ids to texts already through the rules;
/// out.json gets the model's answer, what would be typed after `Polish.accept`, and the timings.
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

    /// Set for Parakeet: the keep-warm pass dictation runs while recording (--live with --keep-warm).
    nonisolated(unsafe) private static var warmUp: (() async -> Void)?

    /// --clean-up: as if "Clean up what I say" is on.
    private static func tidy(_ raw: String) -> String {
        let text = TextCleanup.clean(raw)
        return CommandLine.arguments.contains("--clean-up") ? SpokenCleanup.clean(text) : text
    }

    private static func value(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private static func main() async throws {
#if DEBUG
        if CommandLine.arguments.contains("--telemetry-test") {
            try await telemetryTest()
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--simulate-switch"), i + 3 < CommandLine.arguments.count {
            let a = CommandLine.arguments
            try await simulateSwitch(from: a[i + 1], to: a[i + 2], audio: URL(fileURLWithPath: a[i + 3]))
            return
        }
#endif
        if let i = CommandLine.arguments.firstIndex(of: "--polish-texts"), i + 2 < CommandLine.arguments.count {
            try await polishTexts(from: CommandLine.arguments[i + 1], to: CommandLine.arguments[i + 2])
            return
        }
        if CommandLine.arguments.contains("--apple") {
            if #available(macOS 26.0, *) { try await appleMain() } else { print("needs macOS 26") }
            return
        }
        let modelID = value("--model") ?? ModelOption.recommendedID(language: "en")
        let vocab = value("--vocab") ?? ""
        let files = fileArgs()
        if let variant = ParakeetEngine.Variant(rawValue: modelID) {
            let loadStart = Date()
            let engine = try await ParakeetEngine.load(variant, base: Transcriber.parakeetFolder) { p in
                let pct = Int(p * 100)
                if pct % 10 == 0 { print("  \(pct)%") }
            }
            print(String(format: "Loaded %@ in %.1fs", modelID, Date().timeIntervalSince(loadStart)))
            engine.mendMadeUpWords()
            warmUp = { await engine.warmUp() }
            try await timeFiles(files) { samples in (try await engine.transcribe(samples), nil) }
            return
        }

        if modelID == ModelOption.cohereID {
            let loadStart = Date()
            // --download-limit 1 lists what would be downloaded and stops before writing anything.
            let limit = value("--download-limit").flatMap(Int64.init) ?? CohereEngine.downloadLimit
            let base = value("--model-folder").map { URL(fileURLWithPath: $0) } ?? Transcriber.parakeetFolder
            let engine = try await CohereEngine.load(base: base, limit: limit) { p in
                let pct = Int(p * 100)
                if pct % 10 == 0 { print("  \(pct)%") }
            }
            print(String(format: "Loaded %@ in %.1fs", modelID, Date().timeIntervalSince(loadStart)))
            try await timeFiles(files) { samples in (try await engine.transcribe(samples), nil) }
            return
        }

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

        try await timeFiles(files) { samples in
            let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
            var detail: String?
            if let t = results.first?.timings {
                detail = String(format: "  mel %.0fms, encode %.0fms x%.0f, decode loop %.0fms (%.0f tokens, %.1fms/token)", t.logmels * 1000, t.encoding * 1000, t.totalEncodingRuns, t.decodingLoop * 1000, t.totalDecodingLoops, t.decodingLoop * 1000 / max(1, t.totalDecodingLoops))
            }
            return (TextCleanup.join(results.map(\.text)), detail)
        }
    }

    /// Runs each file through `transcribe` (raw text plus an optional timing line) and prints the
    /// cleaned text and the median time over --runs runs.
    private static func timeFiles(_ files: [String], _ transcribe: @escaping ([Float]) async throws -> (String, String?)) async throws {
        if let live = value("--live") {
            try await liveFiles(files, policy: live == "long" ? .longOnly : .eager) { try await transcribe($0).0 }
            return
        }
        let runs = max(1, Int(value("--runs") ?? "") ?? 1)
        let gap = Double(value("--gap") ?? "") ?? 0
        for file in files {
            let samples = try AudioRecorder.loadFile(URL(fileURLWithPath: file))
            let summary = AudioAnalysis.summarize(samples)
            var times: [Double] = []
            var raw = ""
            var detail: String?
            for _ in 0..<runs {
                if gap > 0 { try await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000)) }
                let start = Date()
                (raw, detail) = try await transcribe(samples)
                times.append(Date().timeIntervalSince(start))
            }
            times.sort()
            let spread = runs > 1 ? String(format: " (%.3f-%.3f)", times.first!, times.last!) : ""
            print(String(format: "%@\t%.1fs audio\t%.3fs to transcribe%@\tspeech=%.1fs", (file as NSString).lastPathComponent, summary.duration, times[times.count / 2], spread, summary.speechSeconds))
            if let detail { print(detail) }
            if CommandLine.arguments.contains("--raw") { print("  raw \(raw)") }
            print("  → \(tidy(raw))")
        }
    }

    /// Replays each file in real time and transcribes finished pieces in the background, one at a
    /// time, as DictationController does; then times the rest once the audio has ended.
    private static func liveFiles(_ files: [String], policy: PiecePolicy, _ transcribe: @escaping ([Float]) async throws -> String) async throws {
        let rate = AudioAnalysis.sampleRate
        for file in files {
            let samples = try AudioRecorder.loadFile(URL(fileURLWithPath: file))
            var committed = 0
            var pieces = 0
            var chain: Task<[String], Error> = Task { [] }
            let start = Date()
            var nextCheck = 1.0
            let keepWarm = CommandLine.arguments.contains("--keep-warm") ? warmUp : nil
            if let keepWarm { chain = Task { await keepWarm(); return [] } }
            while true {
                let elapsed = Date().timeIntervalSince(start)
                let available = min(samples.count, Int(elapsed * Double(rate)))
                if available >= samples.count { break }
                if elapsed >= nextCheck {
                    nextCheck += 1
                    let pending = Array(samples[committed..<available])
                    if let cut = policy.cut(pending) {
                        let piece = Array(pending[0..<cut])
                        committed += cut
                        pieces += 1
                        let previous = chain
                        chain = Task {
                            var parts = try await previous.value
                            if AudioAnalysis.hasSpeech(AudioAnalysis.summarize(piece)) { parts.append(try await transcribe(piece)) }
                            return parts
                        }
                    } else if let keepWarm {
                        let previous = chain
                        chain = Task { let parts = try await previous.value; await keepWarm(); return parts }
                    }
                }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            // The key is released here.
            let released = Date()
            var parts = try await chain.value
            let waited = Date().timeIntervalSince(released)
            let rest = Array(samples[committed...])
            if AudioAnalysis.hasSpeech(AudioAnalysis.summarize(rest)) { parts.append(try await transcribe(rest)) }
            let total = Date().timeIntervalSince(released)
            print(String(format: "%@\t%.1fs audio\t%.2fs to transcribe after release\t%d pieces during speech, waited %.2fs for them, last piece %.1fs",
                         (file as NSString).lastPathComponent, Double(samples.count) / Double(rate), total, pieces, waited, Double(rest.count) / Double(rate)))
            print("  → \(tidy(TextCleanup.join(parts)))")
        }
    }

    private static func polishTexts(from input: String, to output: String) async throws {
        let folder = value("--model-folder").map { URL(fileURLWithPath: $0) } ?? Polisher.folder
        let patience = value("--patience").flatMap(Double.init) ?? 60
        let texts = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: input)))
        let start = Date()
        let model = try await PolishModel.load(from: folder)
        print(String(format: "Loaded in %.1fs", Date().timeIntervalSince(start)))
        var out: [String: [String: String]] = [:]
        for (n, (id, text)) in texts.sorted(by: { $0.key < $1.key }).enumerated() {
            let answer = Polish.isWorthAsking(text) ? await model.polish(text, deadline: Date().addingTimeInterval(patience)) : nil
            out[id] = ["text": answer.map { Polish.accept($0.text, for: text) } ?? text, "answer": answer?.text ?? "",
                       "reading": String(format: "%.3f", answer?.reading ?? 0), "total": String(format: "%.3f", answer?.total ?? 0),
                       "pieces": String(answer?.pieces ?? 0)]
            if n % 25 == 0 { print(n, out[id]!["total"]!) }
        }
        try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .prettyPrinted]).write(to: URL(fileURLWithPath: output))
        print("done", out.count)
    }

    private static func fileArgs() -> [String] {
        let args = CommandLine.arguments
        let flagsWithValues: Set<String> = ["--model", "--encoder", "--decoder", "--vocab", "--runs", "--gap", "--live", "--download-limit", "--model-folder"]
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
            print("  → \(tidy(raw))")
        }
    }

#if DEBUG
    /// Sends one "test" usage event the way the app does and reports whether PostHog took it.
    @MainActor
    private static func telemetryTest() async throws {
        guard Telemetry.hasKey else { print("No PostHog key set in Telemetry.swift yet."); return }
        Telemetry.shared.allowInDebug = true
        var done = false
        Telemetry.shared.send("test", extra: ["source": "cli"]) { done = true }
        for _ in 0..<100 where !done { try await Task.sleep(nanoseconds: 100_000_000) }
        print(done ? "PostHog accepted the test event." : "Not sent; see the log line above.")
    }

    /// Runs the background model switch existing users get after an update, on the models on disk,
    /// without reading or writing the app's settings and without deleting anything. Prints each
    /// change of state, transcribes `audio` whenever a model is ready, and stops once switched.
    @MainActor
    private static func simulateSwitch(from oldID: String, to newID: String, audio: URL) async throws {
        let samples = try AudioRecorder.loadFile(audio)
        let start = Date()
        func log(_ text: String) { print(String(format: "%6.1fs  %@", Date().timeIntervalSince(start), text)) }
        let transcriber = Transcriber()
        var switched = false
        transcriber.switchInBackground(from: oldID, to: newID, stillWanted: { true }, switched: { switched = true })
        var last = ""
        var transcribedWith: Set<String> = []
        while Date().timeIntervalSince(start) < 1800 {
            let line = "state \(transcriber.state), pending \(transcriber.pendingSwitch.map { "\($0.id) \($0.progress.map { String(format: "%.0f%%", $0 * 100) } ?? "optimizing")" } ?? "none")"
            if line != last { log(line); last = line }
            if let id = transcriber.readyModelID, !transcribedWith.contains(id) {
                transcribedWith.insert(id)
                let t = Date()
                let text = try await transcriber.transcribe(samples, language: "en", vocabulary: "")
                log(String(format: "dictation works with %@ (%.2fs): %@", id, Date().timeIntervalSince(t), text))
            }
            if switched, transcribedWith.contains(newID) { log("switched"); return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        log("gave up after 30 minutes")
    }
#endif
}
