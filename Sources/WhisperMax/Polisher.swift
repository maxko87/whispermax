import Foundation
import WhisperMaxCore
import WhisperMaxPolish

/// "Smarter clean-up" (see `Polish`): fetches the language model once, loads it when a dictation starts,
/// and lets it take one more look at the text before it is typed. Until it is ready, or when it is too
/// slow, the text is typed as the rules left it, so dictation never breaks because of it.
@MainActor
final class Polisher: ObservableObject {
    static let shared = Polisher()

    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case downloaded
        case loading
        case ready
        case failed(String)
    }

    @Published private(set) var state: State
    /// The model is downloading or loading, which quitting would cut short.
    var isPreparing: Bool {
        switch state {
        case .downloading, .loading: return true
        default: return false
        }
    }

    static let folder = Transcriber.baseFolder.appendingPathComponent("models/smarter-cleanup/qwen3.5-9b-5bit", isDirectory: true)
    /// The model takes about 7 GB of memory while loaded.
    static var hasEnoughMemory: Bool { ProcessInfo.processInfo.physicalMemory >= 16 * 1024 * 1024 * 1024 }
    static var sizeLabel: String { ByteCountFormatter.string(fromByteCount: PolishModel.totalBytes, countStyle: .file) }
    /// The model is let go after this long without a dictation, and loaded again at the next one.
    private static let keepLoaded: TimeInterval = 15 * 60

    private var model: PolishModel?
    private var loading: Task<PolishModel?, Never>?
    private var download: Task<Void, Never>?
    private var unloadTimer: Timer?
    /// The answer being worked out for the text as it stood at the last pause, in case nothing more is said.
    private var early: (text: String, answer: Task<String?, Never>)?

    private init() {
        state = Self.isDownloaded ? .downloaded : .notDownloaded
    }

    static var isDownloaded: Bool {
        PolishModel.files.allSatisfy { file in
            let size = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file.name).path)[.size] as? Int64) ?? -1
            return size == file.bytes
        }
    }

    // MARK: Turning it on and off

    /// The setting was turned on, or the app started with it on: fetch the model if it isn't here yet.
    func enable() {
        guard Self.hasEnoughMemory, download == nil else { return }
        if Self.isDownloaded {
            if state == .notDownloaded { state = .downloaded }
            return
        }
        state = .downloading(0)
        download = Task {
            do {
                try await ModelFiles.fetch(to: Self.folder) { [weak self] fraction in
                    Task { @MainActor in if case .downloading = self?.state { self?.state = .downloading(fraction) } }
                }
                state = .downloaded
                NSLog("WhisperMax: smarter clean-up model downloaded")
            } catch is CancellationError {
                state = Self.isDownloaded ? .downloaded : .notDownloaded
            } catch {
                NSLog("WhisperMax: smarter clean-up download failed: \(error.localizedDescription)")
                state = .failed("Download failed. Turn it off and on to try again.")
            }
            download = nil
        }
    }

    /// The setting was turned off: stop downloading (what came already is kept) and let the model go.
    func disable() {
        download?.cancel()
        download = nil
        unload()
        if case .failed = state { state = Self.isDownloaded ? .downloaded : .notDownloaded }
    }

    func deleteModel() {
        disable()
        try? FileManager.default.removeItem(at: Self.folder)
        state = .notDownloaded
    }

    // MARK: Dictation

    /// A dictation started: load the model while they talk, if it isn't loaded.
    func prepare() {
        restartUnloadTimer()
        guard model == nil, loading == nil, Self.isDownloaded else { return }
        state = .loading
        let start = Date()
        loading = Task.detached(priority: .userInitiated) {
            do {
                return try await PolishModel.load(from: Polisher.folder)
            } catch {
                NSLog("WhisperMax: smarter clean-up model did not load: \(error.localizedDescription)")
                return nil
            }
        }
        Task {
            let loaded = await loading?.value
            loading = nil
            model = loaded
            state = loaded == nil ? .failed("The model didn't load. Turn it off and on to try again.") : .ready
            if loaded != nil { NSLog("WhisperMax: smarter clean-up model loaded in \(String(format: "%.1f", Date().timeIntervalSince(start)))s") }
        }
    }

    /// At a pause: start on the text so far, so that if nothing more is said the answer is ready sooner.
    func lookEarly(at text: String) {
        guard let model, Polish.isWorthAsking(text), early?.text != text else { return }
        early?.answer.cancel()
        let deadline = Date().addingTimeInterval(30)
        early = (text, Task.detached(priority: .userInitiated) { await model.polish(text, deadline: deadline)?.text })
    }

    /// The text to type: the model's clean-up of `text` when it passes `Polish.accept` within `seconds`,
    /// otherwise `text` as it is.
    func polish(_ text: String, within seconds: TimeInterval) async -> String {
        restartUnloadTimer()
        guard Polish.isWorthAsking(text) else { return text }
        let start = Date(), deadline = start.addingTimeInterval(seconds)
        if model == nil, let loading { _ = await Self.value(of: loading, before: deadline) }
        guard let model else { return text }
        let answer: Task<String?, Never>
        if let early, early.text == text {
            answer = early.answer
        } else {
            early?.answer.cancel()
            answer = Task.detached(priority: .userInitiated) { await model.polish(text, deadline: deadline)?.text }
        }
        early = nil
        guard let result = await Self.value(of: answer, before: deadline) ?? nil else {
            answer.cancel()
            NSLog("WhisperMax: smarter clean-up took over \(String(format: "%.1f", seconds))s; typed without it")
            return text
        }
        let kept = Polish.accept(result, for: text)
        NSLog("WhisperMax: smarter clean-up in \(String(format: "%.2f", Date().timeIntervalSince(start)))s: \(kept == text ? (result == text ? "no change" : "answer not used") : "changed")")
        return kept
    }

    private func unload() {
        early?.answer.cancel()
        early = nil
        loading?.cancel()
        unloadTimer?.invalidate()
        if model != nil {
            model = nil
            PolishModel.releaseMemory()
            NSLog("WhisperMax: smarter clean-up model let go")
        }
        if state == .ready || state == .loading { state = .downloaded }
    }

    private func restartUnloadTimer() {
        unloadTimer?.invalidate()
        unloadTimer = Timer.scheduledTimer(withTimeInterval: Self.keepLoaded, repeats: false) { _ in
            Task { @MainActor in Polisher.shared.unload() }
        }
    }

    /// A task's value, or nil when `deadline` comes first. The task keeps running either way.
    private static func value<T: Sendable>(of task: Task<T, Never>, before deadline: Date) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

/// Fetches the model's files from Hugging Face, one at a time, picking up where it left off if the
/// app quit or the connection dropped.
enum ModelFiles {
    static func fetch(to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let total = Double(PolishModel.totalBytes)
        var before: Int64 = 0
        for file in PolishModel.files {
            let target = folder.appendingPathComponent(file.name)
            if size(of: target) != file.bytes {
                let url = URL(string: "https://huggingface.co/\(PolishModel.repository)/resolve/\(PolishModel.revision)/\(file.name)")!
                let partial = folder.appendingPathComponent(file.name + ".part")
                var tries = 0
                while size(of: partial) < file.bytes {
                    try Task.checkCancellation()
                    do {
                        try await append(url, to: partial, total: file.bytes)
                        progress(Double(before + size(of: partial)) / total)
                        tries = 0
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        tries += 1
                        if tries >= 5 { throw error }
                        try await Task.sleep(nanoseconds: 3_000_000_000)
                    }
                }
                guard size(of: partial) == file.bytes else { throw CocoaError(.fileReadCorruptFile) }
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: partial, to: target)
            }
            before += file.bytes
            progress(Double(before) / total)
        }
    }

    private static func size(of url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    /// Downloads the next 64 MB of `url` onto the end of `file`, so a dropped connection loses little.
    private static func append(_ url: URL, to file: URL, total: Int64) async throws {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let have = size(of: file)
        var request = URLRequest(url: url)
        request.setValue("bytes=\(have)-\(min(total, have + 64 << 20) - 1)", forHTTPHeaderField: "Range")
        let (part, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: part) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 206 || (status == 200 && have == 0) else { throw URLError(.badServerResponse) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(contentsOf: part, options: .alwaysMapped))
    }
}
