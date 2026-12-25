import XCTest
@testable import WhisperMaxCore

final class LivePreviewTests: XCTestCase {
    func testJoinsFinishedPiecesWithTheNewestPass() {
        XCTAssertEqual(LivePreview.text(pieces: [], piecesPending: 0, latest: "Hello there"), "Hello there")
        XCTAssertEqual(LivePreview.text(pieces: ["First part of it."], piecesPending: 0, latest: "and then more"), "First part of it and then more")
    }

    func testWaitsWhileAPieceIsMissing() {
        // A piece still being transcribed, or one that failed and will be tried again at the end.
        XCTAssertNil(LivePreview.text(pieces: ["First part."], piecesPending: 1, latest: "Later words"))
        XCTAssertNil(LivePreview.text(pieces: nil, piecesPending: 0, latest: "Later words"))
    }

    func testNothingToShow() {
        XCTAssertNil(LivePreview.text(pieces: [], piecesPending: 0, latest: "  "))
    }

    func testTailKeepsTheNewestWords() {
        XCTAssertEqual(LivePreview.tail("Short text", limit: 20), "Short text")
        let long = "one two three four five six seven eight nine ten"
        let tail = LivePreview.tail(long, limit: 20)
        XCTAssertTrue(tail.hasPrefix("…"))
        XCTAssertTrue(tail.hasSuffix("nine ten"))
        XCTAssertFalse(tail.dropFirst().hasPrefix(" "))
        // It starts at a whole word.
        XCTAssertEqual(tail, "…seven eight nine ten")
    }

    func testTailWithoutSpaces() {
        XCTAssertEqual(LivePreview.tail(String(repeating: "a", count: 30), limit: 10), "…" + String(repeating: "a", count: 10))
    }
}
