import XCTest
@testable import WhisperMaxCore

final class DictationStateMachineTests: XCTestCase {
    func testHoldIsPushToTalk() {
        var m = DictationStateMachine()
        XCTAssertEqual(m.hotkeyDown(at: 0), [.startRecording])
        XCTAssertEqual(m.hotkeyUp(at: 1.2), [.finishRecording])
        XCTAssertEqual(m.mode, .idle)
    }

    func testSingleShortTapIsDiscarded() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        XCTAssertEqual(m.hotkeyUp(at: 0.1), [.scheduleTapTimeout(0.4)])
        XCTAssertEqual(m.mode, .awaitingSecondTap)
        XCTAssertEqual(m.tapTimeout(at: 0.2), [], "early timer must not fire")
        XCTAssertEqual(m.tapTimeout(at: 0.5), [.cancelRecording])
        XCTAssertEqual(m.mode, .idle)
    }

    func testDoubleTapLocksAndNextPressFinishes() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        _ = m.hotkeyUp(at: 0.1)
        XCTAssertEqual(m.hotkeyDown(at: 0.25), [.enterHandsFree])
        XCTAssertEqual(m.hotkeyUp(at: 0.3), [])
        XCTAssertEqual(m.tapTimeout(at: 0.6), [], "timer from the first tap is stale")
        XCTAssertEqual(m.mode, .handsFree)
        XCTAssertEqual(m.hotkeyDown(at: 20), [.finishRecording])
        XCTAssertEqual(m.hotkeyUp(at: 20.1), [])
        XCTAssertEqual(m.mode, .idle)
    }

    func testFnComboCancelsAndIsNotSwallowed() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        let r = m.otherKeyDown(isSpace: false, at: 0.15)
        XCTAssertEqual(r.actions, [.cancelRecording])
        XCTAssertFalse(r.swallow)
        XCTAssertEqual(m.hotkeyUp(at: 0.5), [], "releasing after a combo does nothing")
        XCTAssertEqual(m.mode, .idle)
    }

    func testHotkeyPlusSpaceLocks() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        let r = m.otherKeyDown(isSpace: true, at: 0.2)
        XCTAssertEqual(r.actions, [.enterHandsFree])
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(m.hotkeyUp(at: 0.4), [])
        XCTAssertEqual(m.hotkeyDown(at: 5), [.finishRecording])
    }

    func testEscapeCancels() {
        var m = DictationStateMachine()
        XCTAssertFalse(m.escape().swallow, "escape passes through when idle")
        _ = m.hotkeyDown(at: 0)
        _ = m.hotkeyUp(at: 0.1)
        _ = m.hotkeyDown(at: 0.2)
        let r = m.escape()
        XCTAssertEqual(r.actions, [.cancelRecording])
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(m.mode, .idle)
    }

    func testTypingAfterSingleTapCancels() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        _ = m.hotkeyUp(at: 0.1)
        XCTAssertEqual(m.otherKeyDown(isSpace: false, at: 0.2).actions, [.cancelRecording])
        XCTAssertEqual(m.mode, .idle)
    }
}

final class TextCleanupTests: XCTestCase {
    func testTrimsAndCapitalizes() {
        XCTAssertEqual(TextCleanup.clean("  hello there.  "), "Hello there.")
        XCTAssertEqual(TextCleanup.clean(" iPhone sales are up."), "iPhone sales are up.")
    }

    func testRemovesFillers() {
        XCTAssertEqual(TextCleanup.clean("Um, so I think we should ship it."), "So I think we should ship it.")
        XCTAssertEqual(TextCleanup.clean("I was, uh, thinking about it."), "I was thinking about it.")
        XCTAssertEqual(TextCleanup.clean("That works. Uh, let's go."), "That works. Let's go.")
        XCTAssertEqual(TextCleanup.clean("The umbrella is here."), "The umbrella is here.")
    }

    func testRemovesTags() {
        XCTAssertEqual(TextCleanup.clean("[BLANK_AUDIO] Send it now."), "Send it now.")
        XCTAssertEqual(TextCleanup.clean("(music) hi"), "Hi")
        XCTAssertEqual(TextCleanup.clean("...and then we left."), "And then we left.")
    }

    func testKeepsNewlinesAndPunctuation() {
        XCTAssertEqual(TextCleanup.clean("First line ,\nsecond line ."), "First line,\nsecond line.")
    }

    func testJoinDropsPeriodAtMidSentenceSplit() {
        XCTAssertEqual(TextCleanup.join(["we're hiring two engineers.", "one for mobile."]), "we're hiring two engineers one for mobile.")
        XCTAssertEqual(TextCleanup.join(["First point.", "Second point."]), "First point. Second point.")
        XCTAssertEqual(TextCleanup.join(["", " Hi. "]), "Hi.")
    }

    func testHallucinationFilter() {
        XCTAssertTrue(TextCleanup.isLikelyHallucination("Thank you.", speechSeconds: 0.1))
        XCTAssertFalse(TextCleanup.isLikelyHallucination("Thank you.", speechSeconds: 1.2))
        XCTAssertFalse(TextCleanup.isLikelyHallucination("Ship it.", speechSeconds: 0.1))
        XCTAssertTrue(TextCleanup.isLikelyHallucination(" ", speechSeconds: 2))
    }
}

final class AudioAnalysisTests: XCTestCase {
    func testSilenceHasNoSpeech() {
        let silence = [Float](repeating: 0.0005, count: 16_000)
        XCTAssertFalse(AudioAnalysis.hasSpeech(AudioAnalysis.summarize(silence)))
    }

    func testToneCountsAsSpeech() {
        var samples = [Float](repeating: 0.001, count: 8_000)
        samples += (0..<16_000).map { Float(sin(Double($0) * 0.1)) * 0.2 }
        let s = AudioAnalysis.summarize(samples)
        XCTAssertTrue(AudioAnalysis.hasSpeech(s))
        XCTAssertGreaterThan(s.speechSeconds, 0.8)
    }

    func testQuietCutPointFindsGap() {
        let loud = (0..<(16_000 * 10)).map { Float(sin(Double($0) * 0.1)) * 0.2 }
        let gap = [Float](repeating: 0.0005, count: 16_000)
        let samples = loud + gap + loud
        let cut = AudioAnalysis.quietCutPoint(samples, searchSeconds: 15)
        XCTAssertNotNil(cut)
        XCTAssertTrue((160_000...176_000).contains(cut!), "cut \(cut!) should be inside the gap")
    }

    func testVersionCompare() {
        XCTAssertTrue(VersionCompare.isNewer("1.10", than: "1.9"))
        XCTAssertFalse(VersionCompare.isNewer("1.0", than: "1.0.0"))
        XCTAssertTrue(VersionCompare.isNewer("1.0.1", than: "1.0"))
    }
}
