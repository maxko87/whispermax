import XCTest
@testable import WhisperMaxCore

final class DictationPiecesTests: XCTestCase {
    private struct Failed: Error {}

    func testFailedPieceIsTriedAgainInItsPlace() async {
        var p = DictationPieces()
        p.add("one")
        p.addFailed([2])
        p.add("three")
        let r = await p.finish(rest: [4]) { $0 == [2] ? "two" : "four" }
        XCTAssertEqual(r.texts, ["one", "two", "three", "four"])
        XCTAssertTrue(r.complete)
    }

    func testOneFailedPassDoesNotLoseTheEnd() async {
        var tries = 0
        let r = await DictationPieces().finish(rest: [1]) { _ in
            tries += 1
            if tries == 1 { throw Failed() }
            return "text"
        }
        XCTAssertEqual(r.texts, ["text"])
        XCTAssertTrue(r.complete)
    }

    func testTextThatIsReadyIsNotTranscribedAgain() async {
        var p = DictationPieces()
        p.add("one")
        let r = await p.finish(ready: "two", rest: [2]) { _ in XCTFail("not needed"); return "" }
        XCTAssertEqual(r.texts, ["one", "two"])
        XCTAssertTrue(r.complete)
    }

    func testTheRestSurvivesAPieceThatKeepsFailing() async {
        var p = DictationPieces()
        p.add("one")
        let r = await p.finish(rest: [2]) { _ in throw Failed() }
        XCTAssertEqual(r.texts, ["one"], "earlier text must not be lost with the end")
        XCTAssertFalse(r.complete)
    }
}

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

    func testEscapeCancelsHandsFreeWithUndo() {
        var m = DictationStateMachine()
        XCTAssertFalse(m.escape().swallow, "escape passes through when idle")
        _ = m.hotkeyDown(at: 0)
        _ = m.hotkeyUp(at: 0.1)
        _ = m.hotkeyDown(at: 0.2)
        let r = m.escape()
        XCTAssertEqual(r.actions, [.cancelWithUndo])
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(m.mode, .idle)
    }

    func testEscapeCancelsHoldWithUndo() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        let r = m.escape()
        XCTAssertEqual(r.actions, [.cancelWithUndo])
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(m.hotkeyUp(at: 3), [], "letting go afterwards does nothing")
        XCTAssertEqual(m.hotkeyDown(at: 4), [.startRecording], "a new dictation can start while Undo is on screen")
    }

    func testSecondEscapeGoesToTheAppInFront() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        _ = m.escape()
        for _ in 0..<2 {
            let again = m.escape()
            XCTAssertEqual(again.actions, [])
            XCTAssertFalse(again.swallow)
            _ = m.hotkeyUp(at: 3)
        }
    }

    func testEscapeAfterShortTapIsSilent() {
        var m = DictationStateMachine()
        _ = m.hotkeyDown(at: 0)
        _ = m.hotkeyUp(at: 0.1)
        let r = m.escape()
        XCTAssertEqual(r.actions, [.cancelRecording], "a tap holds no dictation to bring back")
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

final class CancelledDictationTests: XCTestCase {
    func testWithoutUndoItIsSavedAndNeverTyped() {
        var c = CancelledDictation()
        XCTAssertEqual(c.transcribed(.text("Hello.")), [.save("Hello.")])
    }

    func testUndoOnceTheTextIsReady() {
        var c = CancelledDictation()
        _ = c.transcribed(.text("Hello."))
        XCTAssertEqual(c.undo(), [.type("Hello.")])
        XCTAssertEqual(c.undo(), [], "a double click types it once")
    }

    func testUndoBeforeTheTextIsReady() {
        var c = CancelledDictation()
        XCTAssertEqual(c.undo(), [.showTranscribing])
        XCTAssertEqual(c.undo(), [])
        XCTAssertEqual(c.transcribed(.text("Hello.")), [.save("Hello."), .type("Hello.")])
    }

    func testNothingToType() {
        var silent = CancelledDictation()
        XCTAssertEqual(silent.transcribed(.nothing("Didn't catch that")), [], "says nothing unless asked")
        XCTAssertEqual(silent.undo(), [.say("Didn't catch that")])
        var waiting = CancelledDictation()
        _ = waiting.undo()
        XCTAssertEqual(waiting.transcribed(.nothing("Transcription failed")), [.say("Transcription failed")])
    }

    func testOnlyRealDictationsAreWorthKeeping() {
        func tone(_ seconds: Double) -> AudioAnalysis.Summary {
            AudioAnalysis.summarize([Float](repeating: 0.001, count: 4_800) + (0..<Int(seconds * 16_000)).map { Float(sin(Double($0) * 0.06)) * 0.2 })
        }
        XCTAssertTrue(CancelledDictation.isWorthKeeping(tone(1)))
        XCTAssertFalse(CancelledDictation.isWorthKeeping(tone(0.3)), "0.6 s in all is too short")
        XCTAssertFalse(CancelledDictation.isWorthKeeping(AudioAnalysis.summarize([Float](repeating: 0.0005, count: 80_000))), "no speech")
        XCTAssertFalse(CancelledDictation.isWorthKeeping(AudioAnalysis.summarize([])))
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

    func testRepeatedNumbersStay() {
        for text in ["It's three one two five five five zero one four seven", "It's number eight eight three two, and he said",
                     "number one one two four", "Room two two two.", "in twenty twenty two", "gate 5 5 7", "agent oh oh seven",
                     "one two one two", "code four four, five five."] {
            XCTAssertEqual(TextCleanup.collapseRepeats(text), text)
        }
        XCTAssertEqual(TextCleanup.collapseRepeats("oh oh I see"), "oh I see", "no number near it")
        XCTAssertEqual(TextCleanup.collapseRepeats("meet at five at five thirty"), "meet at five thirty", "a stutter with a number in it")
        XCTAssertEqual(TextCleanup.collapseRepeats("we need we need two two"), "we need two two")
    }

    func testGrammaticalDoublesStay() {
        for text in ["If you log in in a private window", "turn the heat on on Sunday", "I gave her her keys back", "what we do do well is bread",
                     "The point he made made sense", "please please please let it be sunny", "a band called Tomorrow Tomorrow", "many many thanks"] {
            XCTAssertEqual(TextCleanup.collapseRepeats(text), text)
        }
        XCTAssertEqual(TextCleanup.collapseRepeats("it is in in the garage"), "it is in the garage")
        XCTAssertEqual(TextCleanup.collapseRepeats("it is on on the desk"), "it is on the desk")
        XCTAssertEqual(TextCleanup.clean("The filter should drop um or uh."), "The filter should drop um or uh.")
    }

    func testCollapseRepeats() {
        XCTAssertEqual(TextCleanup.collapseRepeats("I I would have it ready"), "I would have it ready")
        XCTAssertEqual(TextCleanup.collapseRepeats("the paper would would come along"), "the paper would come along")
        XCTAssertEqual(TextCleanup.collapseRepeats("but then then then actually"), "but then actually")
        XCTAssertEqual(TextCleanup.collapseRepeats("I would I would have it"), "I would have it")
        XCTAssertEqual(TextCleanup.collapseRepeats("And I I said so."), "And I said so.")
        XCTAssertEqual(TextCleanup.collapseRepeats("ready to go go."), "ready to go go.", "deliberate double")
        XCTAssertEqual(TextCleanup.collapseRepeats("It was very very good"), "It was very very good")
        XCTAssertEqual(TextCleanup.collapseRepeats("I had had enough"), "I had had enough")
        XCTAssertEqual(TextCleanup.collapseRepeats("Bye, bye."), "Bye, bye.")
        XCTAssertEqual(TextCleanup.collapseRepeats("We met, met again"), "We met, met again", "punctuation between copies")
        XCTAssertEqual(TextCleanup.collapseRepeats("Can you send me the slides?"), "Can you send me the slides?")
        XCTAssertEqual(TextCleanup.collapseRepeats("The the cat sat"), "The cat sat")
        XCTAssertEqual(TextCleanup.clean("so I I uh I would have it ready"), "So I would have it ready")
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

    private func tone(_ seconds: Double, amplitude: Float = 0.2) -> [Float] {
        (0..<Int(seconds * 16_000)).map { Float(sin(Double($0) * 0.06)) * amplitude }
    }

    private func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0.0005, count: Int(seconds * 16_000))
    }

    func testEmptyRecordingIsExplained() {
        let rate = AudioAnalysis.sampleRate
        func noise(_ seconds: Double, level: Float) -> [Float] {
            (0..<Int(seconds * Double(rate))).map { i in level * (i % 2 == 0 ? 1 : -1) }
        }
        // The pill was up for 9 seconds but the microphone sent nothing, or next to nothing.
        XCTAssertEqual(AudioAnalysis.emptyReason(AudioAnalysis.summarize([]), heldSeconds: 9), .microphone)
        XCTAssertEqual(AudioAnalysis.emptyReason(AudioAnalysis.summarize(noise(0.3, level: 0.002)), heldSeconds: 9), .microphone)
        // Audio the whole time, but exactly zero: muted or not a real signal.
        XCTAssertEqual(AudioAnalysis.emptyReason(AudioAnalysis.summarize(noise(5, level: 0)), heldSeconds: 5.2), .microphone)
        // A quiet room, recorded in full: the microphone is fine, nobody spoke.
        let room = AudioAnalysis.summarize(noise(5, level: 0.001))
        XCTAssertFalse(AudioAnalysis.hasSpeech(room))
        XCTAssertEqual(AudioAnalysis.emptyReason(room, heldSeconds: 5.2), .noSpeech)
        // A brief press says nothing, whatever was captured.
        XCTAssertEqual(AudioAnalysis.emptyReason(AudioAnalysis.summarize([]), heldSeconds: 0.5), .slip)
        XCTAssertEqual(AudioAnalysis.emptyReason(room, heldSeconds: 0.4), .slip)
    }

    func testQuietTail() {
        XCTAssertEqual(AudioAnalysis.quietTail(silence(0.5) + tone(2) + silence(0.5)), 8_000, accuracy: 480)
        XCTAssertEqual(AudioAnalysis.quietTail(silence(0.5) + tone(2)), 0, "still talking")
        // Whispering after a loud start, or a distant microphone, is not silence.
        let whisper = tone(1).map { $0 * 0.2 }
        XCTAssertEqual(AudioAnalysis.quietTail(silence(0.5) + tone(2) + silence(0.2) + whisper), 0)
        XCTAssertEqual(AudioAnalysis.quietTail(silence(0.5) + tone(2).map { $0 * 0.01 }), 0)
    }

    func testLookAheadTextIsUsedOnlyWhenNothingWasSaidSince() {
        var ahead = LookAhead()
        func due(_ s: [Float], committed: Int = 0) -> Bool { ahead.isDue(committed: committed, recent: s, total: s.count) }
        func current(_ s: [Float], committed: Int = 0) -> Bool { ahead.isCurrent(committed: committed, recent: s, total: s.count) }
        let talk = silence(0.5) + tone(2)
        XCTAssertFalse(due(talk), "talking")
        XCTAssertFalse(due(talk + silence(0.06)), "a gap inside a word")
        let paused = talk + silence(0.21)
        XCTAssertTrue(due(paused))
        ahead.started(committed: 0, recent: paused, total: paused.count)
        XCTAssertTrue(current(paused + silence(0.5)))
        XCTAssertFalse(due(paused + silence(0.5)), "one pass per pause")
        XCTAssertTrue(due(paused + silence(1.2)), "but look again after a second")
        XCTAssertFalse(current(paused + tone(0.5)), "more was said since")
        XCTAssertFalse(current(paused, committed: 16_000), "a piece was cut off since")
        // A last word far below the usual loudness, but above the pause itself.
        let murmur = tone(0.3).map { $0 * 0.012 }
        XCTAssertGreaterThan(AudioAnalysis.quietTail(paused + murmur + silence(0.3)), 8_000, "too soft to count as speech")
        XCTAssertFalse(current(paused + murmur + silence(0.3)), "but not lost")
    }

    func testPiecePolicyCutsAtPause() {
        let audio = tone(4) + silence(0.5) + tone(2)
        XCTAssertNil(PiecePolicy.longOnly.cut(audio), "short recordings are not split")
        let cut = PiecePolicy.eager.cut(audio)
        XCTAssertNotNil(cut)
        if let cut { XCTAssertEqual(Double(cut) / 16_000, 4.25, accuracy: 0.2) }
        XCTAssertNil(PiecePolicy.eager.cut(tone(6)), "no pause and not yet 28 s")
        XCTAssertEqual(PiecePolicy.eager.cut(tone(28.5)), Int(28.5 * 16_000), "forced cut")
    }

    func testVersionCompare() {
        XCTAssertTrue(VersionCompare.isNewer("1.10", than: "1.9"))
        XCTAssertFalse(VersionCompare.isNewer("1.0", than: "1.0.0"))
        XCTAssertTrue(VersionCompare.isNewer("1.0.1", than: "1.0"))
    }

    func testUpdateNeedsANewEnoughMacOS() {
        XCTAssertTrue(VersionCompare.canRun(on: "14.0.0", needing: "14.0"))
        XCTAssertTrue(VersionCompare.canRun(on: "26.5.1", needing: "14.0"))
        XCTAssertFalse(VersionCompare.canRun(on: "14.6.1", needing: "15.0"))
        XCTAssertTrue(VersionCompare.canRun(on: "14.6.1", needing: nil))
    }
}
