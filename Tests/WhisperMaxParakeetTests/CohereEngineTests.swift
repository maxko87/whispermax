import XCTest
@testable import WhisperMaxParakeet

final class CohereEngineTests: XCTestCase {
    func testLivesNextToTheParakeetModels() {
        let base = URL(fileURLWithPath: "/tmp/models/FluidInference")
        XCTAssertEqual(CohereEngine.folder(base: base).path, "/tmp/models/FluidInference/cohere-transcribe-2.0/f16")
    }

    func testAFolderWithoutTheMarkerIsNotDownloaded() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = CohereEngine.folder(base: base)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        // A half-finished download leaves files but no marker.
        FileManager.default.createFile(atPath: folder.appendingPathComponent("vocab.json").path, contents: Data("{}".utf8))
        XCTAssertFalse(CohereEngine.isDownloaded(base: base))
        FileManager.default.createFile(atPath: folder.appendingPathComponent(".whispermax-complete").path, contents: Data())
        XCTAssertTrue(CohereEngine.isDownloaded(base: base))
        CohereEngine.delete(base: base)
        XCTAssertFalse(CohereEngine.isDownloaded(base: base))
    }
}
