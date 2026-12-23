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
}
