import XCTest
@testable import WhisperMaxCore

final class MadeUpWordsTests: XCTestCase {
    private static let words: MadeUpWords? = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return (try? Data(contentsOf: root.appendingPathComponent("Resources/words.lzma"))).flatMap { MadeUpWords(compressed: $0) }
    }()

    private func mend(_ text: String, doubting words: String...) throws -> String {
        try XCTUnwrap(Self.words).repair(text, doubted: Set(words))
    }

    func testMadeUpWordsBecomeTheClosestRealOnes() throws {
        XCTAssertEqual(try mend("Save the idipotency key.", doubting: "idipotency"), "Save the idempotency key.")
        XCTAssertEqual(try mend("Mr. Okefore's estimate, and O'Caffar.", doubting: "okefore's", "o'caffar"), "Mr. Okafor's estimate, and Okafor.")
        XCTAssertEqual(try mend("The atavastatin dose went up.", doubting: "atavastatin"), "The atorvastatin dose went up.")
    }

    func testRealWordsStay() throws {
        for text in ["Ask Priya and Nakamura.", "Northwind and Clearpath signed.", "The subkey and the threefolds.", "Deploy it with kubectl.", "Mail billing@northwynde.com or see northwynde.ts.", "A refactoring of NATOish code."] {
            let all = Set(text.lowercased().split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) })
            XCTAssertEqual(try XCTUnwrap(Self.words).repair(text, doubted: all), text)
        }
    }

    func testOnlyDoubtedWordsChange() throws {
        XCTAssertEqual(try mend("Save the idipotency key.", doubting: "save"), "Save the idipotency key.")
    }
}
