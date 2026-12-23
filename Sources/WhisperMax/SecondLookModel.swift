import CoreML
import Foundation
import WhisperMaxCore
import WhisperMaxParakeet

/// The small language model behind the second look (see `SecondLook`): fetched once in the background after
/// the speech model is ready, then kept loaded. Until it is there, dictation works as it always did.
@available(macOS 15, *)
final class SecondLookModel: @unchecked Sendable {
    static let shared = SecondLookModel()
    /// Off until a model clearly fixes more than it breaks on real speech. The switch is here, not in Settings.
    static let isOn = false

    private static let version = "1"
    private static let source = URL(string: "https://github.com/maxko87/whispermax/releases/download/second-look-1/second-look.zip")!
    static var folder: URL { Transcriber.baseFolder.appendingPathComponent("models/second-look-\(version)", isDirectory: true) }
    /// Nobody waits longer than this for a second look; the text is then typed as it was heard.
    private static let patience = 0.5

    private let lock = NSLock()
    private var model: SmallModel?
    private var preparing = false
    /// Answers from a moment ago: while someone talks, the same sentences are looked at again at every pause.
    private var known: [String: String] = [:]

    /// Fetches the model if needed and loads it. Safe to call often.
    func prepare(from folder: URL = folder) async {
        guard lock.withLock({ if preparing || model != nil { return false }; preparing = true; return true }) else { return }
        defer { lock.withLock { preparing = false } }
        do {
            let file = folder.appendingPathComponent("model.mlmodelc")
            if !FileManager.default.fileExists(atPath: file.path) { try await fetch(to: folder) }
            let loaded = try SmallModel(model: file, pieces: Data(contentsOf: folder.appendingPathComponent("pieces.bin")))
            // The first answer after loading is slow; get it over with now.
            _ = try loaded.answer(SecondLook.prompt([.init("Hello", sure: 0.5), .init("there.")]))
            lock.withLock { model = loaded }
            NSLog("WhisperMax: second look ready")
        } catch {
            NSLog("WhisperMax: second look not available: \(error.localizedDescription)")
        }
    }

    /// The model only changes words it was less sure of than this, and is only asked when there is one (or a sign
    /// that something was taken back).
    static let surest: Float = 0.9
    /// Answers being worked out, one after another: the model runs one at a time.
    private var working: [String: Task<String?, Never>] = [:]
    private var queue: Task<Void, Never>?

    /// Starts looking at these words in the background, so the answer is ready when the dictation ends.
    func prefetch(_ words: [SecondLook.Word]) {
        guard let model = lock.withLock({ model }) else { return }
        for stretch in SecondLook.stretches(of: words) {
            let part = words[stretch]
            guard SecondLook.isWorthIt(part, surest: Self.surest) else { continue }
            let prompt = SecondLook.prompt(part)
            lock.withLock {
                guard known[prompt] == nil, working[prompt] == nil else { return }
                let before = queue
                let task = Task<String?, Never>.detached(priority: .utility) { [weak self] in
                    await before?.value
                    let answer = (try? model.answer(prompt, deadline: Date().addingTimeInterval(Self.patience)))?.text
                    self?.lock.withLock { self?.working[prompt] = nil; if let answer { if self?.known.count ?? 0 > 60 { self?.known.removeAll() }; self?.known[prompt] = answer } }
                    return answer
                }
                working[prompt] = task; queue = Task { _ = await task.value }
            }
        }
    }

    /// The words with every answer that is ready, waiting at most `within` seconds for ones still being worked out.
    /// An answer that is not ready by then is left out: the text is typed as it was heard.
    func look(at words: [SecondLook.Word], within: TimeInterval) async -> [SecondLook.Word] {
        guard lock.withLock({ model }) != nil else { return words }
        let until = Date().addingTimeInterval(within)
        var out: [SecondLook.Word] = []
        for stretch in SecondLook.stretches(of: words) {
            let part = words[stretch], prompt = SecondLook.prompt(part)
            var answer: String? = lock.withLock { known[prompt] }
            if answer == nil, SecondLook.isWorthIt(part, surest: Self.surest), let task = lock.withLock({ working[prompt] }) {
                answer = await Self.wait(for: task, until: until)
            }
            out += answer.map { SecondLook.apply($0, to: Array(part), surest: Self.surest) } ?? Array(part)
        }
        return out
    }

    private static func wait(for task: Task<String?, Never>, until: Date) async -> String? {
        let left = until.timeIntervalSinceNow
        guard left > 0 else { return nil }
        return await withTaskGroup(of: String?.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(left * 1e9)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func fetch(to folder: URL) async throws {
        let files = FileManager.default
        let free = try files.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
        guard free > 3_000_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        let how = URLSessionConfiguration.default
        how.allowsExpensiveNetworkAccess = false      // not over a phone
        how.allowsConstrainedNetworkAccess = false
        how.waitsForConnectivity = true
        let (zip, response) = try await URLSession(configuration: how).download(from: Self.source)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let new = folder.appendingPathExtension("new")
        try? files.removeItem(at: new)
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unpack.arguments = ["-x", "-k", zip.path, new.path]
        try unpack.run()
        unpack.waitUntilExit()
        guard unpack.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        try? files.removeItem(at: folder)
        try files.moveItem(at: new, to: folder)
        NSLog("WhisperMax: second look downloaded")
    }
}
