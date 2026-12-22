import XCTest
@testable import WhisperMaxParakeet

final class MissedSpeechTests: XCTestCase {
    /// Pieces of 0.2 s each at the given times.
    private func pieces(_ items: [(String, Double)], confidence: Float = 0.95) -> [MissedSpeech.Piece] {
        items.map { .init(text: $0.0, start: $0.1, end: $0.1 + 0.2, confidence: confidence) }
    }

    /// Steps of sound for a recording of `seconds`, loud only in `ranges`.
    private func sound(_ seconds: Double, loud ranges: [ClosedRange<Double>]) -> [Bool] {
        (0..<Int(seconds / MissedSpeech.step)).map { i in ranges.contains { $0.contains((Double(i) + 0.5) * MissedSpeech.step) } }
    }

    private func words(_ heard: [(String, Double)], in hole: MissedSpeech.Hole, of text: [MissedSpeech.Piece],
                       confidence: Float = 0.95, cutOff: Bool = false) -> String {
        MissedSpeech.words(from: pieces(heard, confidence: confidence), in: hole, of: text, cutOff: cutOff).map(\.text).joined()
    }

    func testFindsLongHoleWithSoundOnly() {
        let text = pieces([(" salary", 1), (",", 1.2), (" nothing", 1.5), (" sorry", 6), (".", 6.2)])
        let holes = MissedSpeech.holes(in: text, sound: sound(6.6, loud: [0.9...1.7, 3...4.2, 6...6.4]))
        XCTAssertEqual(holes.map(\.index), [3])
        XCTAssertEqual(holes[0].start, 1.7, accuracy: 0.001)
        XCTAssertEqual(holes[0].end, 6, accuracy: 0.001)
        XCTAssertEqual(holes[0].soundSeconds, 1.2, accuracy: 0.1)
        XCTAssertEqual(MissedSpeech.tries(for: holes[0], count: 105_600, limit: 240_000).count, 1, "a hesitation gets one more listen")
        XCTAssertEqual(MissedSpeech.holes(in: text, sound: sound(6.6, loud: [0.9...1.7, 6...6.4])), [], "a silent pause is just a pause")
        XCTAssertEqual(MissedSpeech.holes(in: pieces([(" a", 1), (" b", 1.5)]), sound: sound(2, loud: [0...2])), [], "short pauses are left alone")
    }

    func testMuchSoundGetsMoreTries() {
        let text = pieces([(" one", 0), (" two", 6)])
        let holes = MissedSpeech.holes(in: text, sound: sound(6.2, loud: [0...6.2]))
        XCTAssertEqual(holes.count, 1)
        XCTAssertEqual(MissedSpeech.tries(for: holes[0], count: 99_200, limit: 240_000).count, 3)
    }

    func testHolesAtTheEdges() {
        let holes = MissedSpeech.holes(in: pieces([(" middle", 4)]), sound: sound(9, loud: [0...9]))
        XCTAssertEqual(holes.map(\.index), [0, 1])
        XCTAssertEqual(holes[0].start, 0)
        XCTAssertEqual(holes[1].end, 8.96, accuracy: 0.001)
        XCTAssertEqual(MissedSpeech.holes(in: [], sound: sound(9, loud: [0...9])), [])
        // Noise for a second around the words is no reason to listen again, a second between words is.
        let short = pieces([(" a", 1.2), (" b", 2.4), (".", 3.6)])
        XCTAssertEqual(MissedSpeech.holes(in: short, sound: sound(4.8, loud: [0...4.8])).map(\.index), [1])
    }

    /// A 9 second dictation: the model wrote the first sentence and nothing of the second.
    func testLostSecondSentenceOfAShortRecording() {
        let text = pieces([(" while", 1.8), (" we", 2.1), ("'", 2.2), ("re", 2.3), (" gone", 2.5), (".", 2.8)])
        let holes = MissedSpeech.holes(in: text, sound: sound(9.1, loud: [0.4...2.9, 3.7...8.6]))
        XCTAssertEqual(holes.map(\.index), [0, text.count], "before the first word, which is only cut short here, and after the last")
        let lost = holes[1]
        XCTAssertEqual(MissedSpeech.tries(for: lost, count: 145_600, limit: 240_000).count, 3)
        let heard: [(String, Double)] = [(" gone", 2.5), (".", 2.8), (" Keys", 3.8), (" under", 4.2), (" the", 4.4), (" blue", 4.6), (" pot", 4.9), (".", 5.1)]
        XCTAssertEqual(words(heard, in: lost, of: text), " Keys under the blue pot.")
    }

    func testNoHoleInsideAWord() {
        let loud = sound(6, loud: [0...6])
        XCTAssertEqual(MissedSpeech.holes(in: pieces([(" nine", 0), ("teen", 5.6)]), sound: loud), [])
        XCTAssertEqual(MissedSpeech.holes(in: pieces([(" we", 0), ("'", 5.4), ("re", 5.6)]), sound: loud), [])
        XCTAssertEqual(MissedSpeech.holes(in: pieces([(" night", 0), (",", 5.4), (" and", 5.6)]), sound: loud).map(\.index), [1],
                       "a comma after a long hole closes the phrase that was lost")
    }

    func testPieceWithoutLengthDoesNotHideAHole() {
        var text = pieces([(" one", 1), (" two", 6)])
        text[0].end = 6
        XCTAssertEqual(MissedSpeech.holes(in: text, sound: sound(6.4, loud: [0...6.4])).map(\.start), [1.08])
    }

    func testKeepsOnlyWordsInTheHole() {
        let text = pieces([(" percent", 1), (" to", 4), (" 1", 4.3)])
        let hole = MissedSpeech.Hole(index: 1, start: 1.2, end: 4, soundSeconds: 1.2)
        XCTAssertEqual(words([(" percent", 1.0), (" quarter", 1.8), (" over", 2.4), (" quart", 3), ("er", 3.2), (" to", 4.0), (" 1", 4.3)], in: hole, of: text),
                       " quarter over quarter")
        XCTAssertEqual(words([(" Percent", 1.44), (" to", 3.6)], in: hole, of: text), "", "its neighbors heard again add nothing")
        XCTAssertEqual(words([("cent", 1.3), (" over", 2.4)], in: hole, of: text), " over", "no half words at the start")
        XCTAssertEqual(words([(" over", 2.4), (" to", 3.7), ("day", 4.1)], in: hole, of: text), " over", "nor at the end")
        XCTAssertEqual(words([(" over", 2.4), (" quart", 3)], in: hole, of: text, cutOff: true), " over")
    }

    func testUnsureListenAddsNothing() {
        let text = pieces([(" percent", 1), (" to", 4)])
        let hole = MissedSpeech.Hole(index: 1, start: 1.2, end: 4, soundSeconds: 1.2)
        XCTAssertEqual(words([(" yeah", 2)], in: hole, of: text, confidence: 0.4), "")
    }

    func testMarksAreNotDoubled() {
        let text = pieces([(" night", 1), (",", 4), (" and", 4.4)])
        let hole = MissedSpeech.Hole(index: 1, start: 1.2, end: 4, soundSeconds: 1.2)
        XCTAssertEqual(words([(" of", 2), (" May", 2.4), (",", 2.6)], in: hole, of: text), " of May")
    }

    func testTriesStayInsideTheRecording() {
        let hole = MissedSpeech.Hole(index: 0, start: 0, end: 2, soundSeconds: 1)
        XCTAssertEqual(MissedSpeech.tries(for: hole, count: 480_000, limit: 240_000), [0..<44_800])
        XCTAssertEqual(MissedSpeech.tries(for: hole, count: 40_000, limit: 240_000), [0..<40_000])
        // Longer than the model can hear at once: the end of it is tried too.
        let long = MissedSpeech.Hole(index: 1, start: 10, end: 28, soundSeconds: 9)
        let tries = MissedSpeech.tries(for: long, count: 480_000, limit: 240_000)
        XCTAssertEqual(tries.first, 147_200..<387_200)
        XCTAssertEqual(tries.last, 327_680..<460_800)
        XCTAssertEqual(tries.count, 4)
    }

    func testSoundFollowsTheRecordingsLevel() {
        func tone(_ steps: Int, _ level: Float) -> [Float] { (0..<steps * 1280).map { $0 % 2 == 0 ? level : -level } }
        XCTAssertEqual(MissedSpeech.soundSteps(tone(4, 0.1) + tone(1, 0.001)), [true, true, true, true, false])
        XCTAssertEqual(MissedSpeech.soundSteps(tone(4, 0.004) + tone(1, 0.0006)), [true, true, true, true, false], "quiet speech counts")
        XCTAssertEqual(MissedSpeech.soundSteps(tone(3, 0)), [false, false, false])
    }

    func testFoundWordsGetTheRightCapitals() {
        func filled(_ before: [(String, Double)], _ found: [(String, Double)], _ after: [(String, Double)]) -> String {
            var text = pieces(before + after)
            MissedSpeech.insert(pieces(found), at: before.count, into: &text)
            return text.map(\.text).joined()
        }
        XCTAssertEqual(filled([(" gone", 3), (".", 3.3)], [(" un", 4), ("der", 4.1), (" it", 4.3), (",", 4.5)], [(" B", 6.8), ("y", 6.9), (" the", 7)]), " gone. Under it, by the")
        XCTAssertEqual(filled([(" gone", 3), (".", 3.3)], [(" under", 4), (" it", 4.3), (".", 4.5)], [(" By", 6.8)]), " gone. Under it. By")
        XCTAssertEqual(filled([(" to", 3)], [(" node", 4)], [(" and", 6.8)]), " to node and")
        XCTAssertEqual(filled([(" gone", 3), (".", 3.3)], [(" with", 4)], [(" Megan", 6.8)]), " gone. With Megan")
    }

    func testAWordRightAtTheStartOfTheHoleIsKept() {
        let text = pieces([(" contact", 4.96), (" priya", 6.48)])
        let hole = MissedSpeech.Hole(index: 1, start: 5.28, end: 6.48, soundSeconds: 1)
        XCTAssertEqual(words([(" contact", 4.96), (" Priya", 5.28), (" Raman", 5.7), (" at", 6.2)], in: hole, of: text), " Priya Raman at")
        XCTAssertEqual(words([(" contact", 5.28), (" Raman", 5.7)], in: hole, of: text), " Raman")
    }
}
