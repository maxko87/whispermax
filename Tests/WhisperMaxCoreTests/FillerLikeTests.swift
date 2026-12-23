import XCTest
@testable import WhisperMaxCore

final class FillerLikeTests: XCTestCase {
    func testFillerGoes() {
        XCTAssertEqual(SpokenCleanup.clean("Just make the button, like, full width on mobile."), "Just make the button full width on mobile.")
        XCTAssertEqual(SpokenCleanup.clean("Like, please don't just let that go."), "Please don't just let that go.")
        XCTAssertEqual(SpokenCleanup.clean("I would like to, like, start over."), "I would like to start over.")
        XCTAssertEqual(SpokenCleanup.clean("Bring some flowers, and, like, a framed photo."), "Bring some flowers, and a framed photo.")
    }

    func testMeaningStays() {
        for s in ["It looks like rain.", "He was like, no way.", "We need tools like Docker on the server.", "My answer like yours accounts for differences.",
                  "We prove that, like the Euclidean case, it holds.", "Do you like it?", "Is it like that?", "Some software providers like to package it.",
                  "The function behaved like an old one.", "Would you like full access?", "Do you like him, or do you like like him?", "like"] {
            XCTAssertEqual(SpokenCleanup.clean(s), s)
        }
    }

    func testTimesSaidWithoutAColon() {
        XCTAssertEqual(TextCleanup.clean("Be there at 630."), "Be there at 6:30.")
        XCTAssertEqual(TextCleanup.clean("Can you get there by 745 tomorrow?"), "Can you get there by 7:45 tomorrow?")
        for s in ["Meet me at 630 Main Street.", "The oven is at 450.", "We're leaving at 500.", "The game ends at 120 points.", "It opens at $450."] { XCTAssertEqual(TextCleanup.clean(s), s) }
    }

    func testNumbersSaidDigitByDigit() {
        XCTAssertEqual(TextCleanup.clean("Our seats are in section 1-0-4."), "Our seats are in section 104.")
        XCTAssertEqual(TextCleanup.clean("The number is 5-5-5-0-1-4-7."), "The number is 555-0147.")
        for s in ["It's as easy as 1-2-3.", "They play a 4-4-2."] { XCTAssertEqual(TextCleanup.clean(s), s) }
    }

    func testCommandNames() {
        for (said, meant) in [("Jit checkout dash B", "git checkout -b"), ("Get status.", "git status"), ("How do I undo my last get commit?", "How do I undo my last git commit?"),
                              ("Cubectil get pods", "kubectl get pods"), ("NPM Rundev", "npm run dev"), ("What does chimod 755 do?", "What does chmod 755 do?"),
                              ("Use npm run test colon run here.", "Use npm run test:run here."), ("Set database underscore URL in all caps before you deploy.", "Set DATABASE_URL before you deploy.")] {
            XCTAssertEqual(SpokenCleanup.clean(said), meant)
        }
        for s in ["Get status from Bob.", "Can I get commit access?", "The NPM registry is down.", "Get push notifications working.", "The cube control panel is broken.", "Write it in all caps."] {
            XCTAssertEqual(SpokenCleanup.clean(s), s)
        }
    }

    func testSmallWordsSaidAgainAfterAPause() {
        for (said, meant) in [("Please book the, the, the small conference room.", "Please book the small conference room."), ("I'll be there in, in about ten minutes.", "I'll be there in about ten minutes."),
                              ("Our goal is, is to cut costs.", "Our goal is to cut costs."), ("It's broken on, on mobile.", "It's broken on mobile."), ("Is is the demo still on?", "Is the demo still on?"),
                              ("So we should wait, er, a bit.", "So we should wait a bit."), ("Yeah, um, that works for me.", "Yeah, that works for me.")] {
            XCTAssertEqual(TextCleanup.clean(said), meant)
        }
        for s in ["I like it, it works.", "I love you, you know.", "You need to log in, in a private window.", "Turn it on, on Friday.", "The question is, is it ready?", "I know what it is, is it broken?",
                  "What's it for, for example?", "What it is is a mess.", "Is is a keyword in Python.", "Take him to the ER, now."] { XCTAssertEqual(TextCleanup.clean(s), s) }
    }

    func testCorrectionsTakeTheirPointingWordAlong() {
        XCTAssertEqual(SpokenCleanup.clean("Send the newsletter this week, actually next week."), "Send the newsletter next week.")
        XCTAssertEqual(SpokenCleanup.clean("Pick me up at 6:15, sorry, 6.50."), "Pick me up at 6:50.")
    }

    func testToolNamesTheSpeechModelMisspells() {
        XCTAssertEqual(SpokenCleanup.clean("We're on date FNS version 3."), "We're on date-fns version 3.")
        XCTAssertEqual(SpokenCleanup.clean("Use postgas for storage."), "Use Postgres for storage.")
        XCTAssertEqual(SpokenCleanup.clean("Put it under budget/slash 2026."), "Put it under budget/2026.")
        XCTAssertEqual(SpokenCleanup.clean("The post gas is empty."), "The post gas is empty.")
    }

    func testAnExampleKeepsItsLike() {
        XCTAssertEqual(SpokenCleanup.clean("Things I wish I knew. Like a boring problem people will pay for."), "Things I wish I knew. Like a boring problem people will pay for.")
    }
}
