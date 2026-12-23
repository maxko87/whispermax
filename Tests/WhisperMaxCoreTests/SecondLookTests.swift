import XCTest
@testable import WhisperMaxCore

final class SecondLookTests: XCTestCase {
    private func words(_ text: String, unsure: [String] = []) -> [SecondLook.Word] {
        text.split(separator: " ").map { w in .init(String(w), sure: unsure.contains { w.hasPrefix($0) } ? 0.5 : 1) }
    }
    private func applied(_ answer: String, to text: String, unsure: [String] = []) -> String {
        SecondLook.apply(answer, to: words(text, unsure: unsure)).map(\.text).joined(separator: " ")
    }

    func testPromptMarksDoubtedWords() {
        XCTAssertEqual(SecondLook.prompt(words("Can someone review my dock, today?", unsure: ["dock"])[...]), "Misheard? Can someone review my dock{?}, today?\n->")
        XCTAssertFalse(SecondLook.isWorthIt(words("Can someone review my doc today?")[...]))
        XCTAssertTrue(SecondLook.isWorthIt(words("Meet me at noon, no wait, at one.")[...]))
    }

    func testMisheardWordsChange() {
        XCTAssertEqual(applied("dock = doc", to: "Can someone review my dock, today?", unsure: ["dock"]), "Can someone review my doc, today?")
        XCTAssertEqual(applied("composed = compost; higher = hire", to: "Composed bins. We should higher her.", unsure: ["Comp", "higher"]), "Compost bins. We should hire her.")
        XCTAssertEqual(applied("ok", to: "All good."), "All good.")
    }

    func testWhatIsTakenBackGoes() {
        XCTAssertEqual(applied("at noon, no wait, = ", to: "Meet me at noon, no wait, at one."), "Meet me at one.")
        XCTAssertEqual(applied("I think we should ... no, scratch that, = ", to: "I think we should wait for the next one, no, scratch that, let's go."), "Let's go.")
        XCTAssertEqual(applied("3 pm = 4 pm; Actually, change 3 pm to 4 pm. = ", to: "See you at 3 pm. Actually, change 3 pm to 4 pm."), "See you at 4 pm.")
    }

    func testUnsafeChangesDoNotHappen() {
        for (answer, text) in [("dog = house", "I have a dog."), ("15 = 50", "I need 15 chairs."), ("They are = They're", "They are here."), ("the red one = ", "I want the red one."),
                               ("cat = hat", "I have a dog."), ("nonsense", "I have a dog."), ("= x", "I have a dog."), ("I have = ", "I have a dog.")] {
            XCTAssertEqual(applied(answer, to: text, unsure: ["dog", "15", "They"]), text)
        }
    }

    func testLongTextIsReadInWholeSentences() {
        let text = String(repeating: "This is a sentence that goes on for a while. ", count: 20).trimmingCharacters(in: .whitespaces), w = words(text)
        let parts = SecondLook.stretches(of: w)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.flatMap { Array($0) }, Array(w.indices))
        XCTAssertTrue(parts.allSatisfy { w[$0.upperBound - 1].text.hasSuffix(".") && w[$0].reduce(0) { $0 + $1.text.count + 1 } <= 400 })
    }
}
