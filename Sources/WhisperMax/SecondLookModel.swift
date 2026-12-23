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

    func look(at words: [SecondLook.Word]) async -> [SecondLook.Word] {
        guard let model = lock.withLock({ model }) else { return words }
        let deadline = Date().addingTimeInterval(Self.patience)
        var out: [SecondLook.Word] = []
        for stretch in SecondLook.stretches(of: words) {
            let part = words[stretch]
            guard SecondLook.isWorthIt(part) else { out += part; continue }
            let prompt = SecondLook.prompt(part)
            var answer = lock.withLock { known[prompt] }
            if answer == nil, let new = try? model.answer(prompt, deadline: deadline) {
                answer = new.text
                lock.withLock { if known.count > 40 { known.removeAll() }; known[prompt] = new.text }
            }
            out += answer.map { SecondLook.apply($0, to: Array(part)) } ?? Array(part)
        }
        return out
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
