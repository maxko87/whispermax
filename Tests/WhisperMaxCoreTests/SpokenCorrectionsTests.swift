import XCTest
@testable import WhisperMaxCore

final class SpokenCorrectionsTests: XCTestCase {
    func testKeepsOnlyTheCorrection() {
        for (said, meant) in [
            ("Leave the bikes in the shed, scratch that, in the basement.", "Leave the bikes in the basement."),
            ("The keys are under the mat, I mean under the flower pot.", "The keys are under the flower pot."),
            ("We need 12 chairs, no, 15 chairs.", "We need 15 chairs."),
            ("Drop it off at the front desk, actually the mail room.", "Drop it off at the mail room."),
            ("Send it to Jennifer, sorry, to Jessica.", "Send it to Jessica."),
            ("The party is in June, no, July.", "The party is in July."),
            ("Tell them we accept the offer, wait, no, tell them we need another day.", "Tell them we need another day."),
            ("He's coming out Tuesday the 14th. No, wait, Wednesday the 15th to finish.", "He's coming out Wednesday the 15th to finish."),
        ] { XCTAssertEqual(SpokenCleanup.clean(said), meant) }
    }

    /// The same words, meant.
    func testLeavesTheRestAlone() {
        for text in [
            "You know exactly what I mean.", "Don't scratch that, it'll only get worse.", "If the cat does scratch that chair, move it to the porch.",
            "No, no, no, don't touch it.", "Wait, wait, wait.", "It was, you know who, at the door again.", "Can you send the file? Never mind, I found it.",
            "Sorry I'm late, the train was slow.", "There's no wait at the new ramen place.", "What you actually need is to move deliberately.",
            "Let me try with this approach.", "The code handles encoding, error correction, and decoding.", "I'd rather walk than drive.", "Is it Monday? No, I haven't checked.",
            "He said no, so ask Beth.", "I can't on Monday, sorry, but Tuesday works.",
        ] { XCTAssertEqual(SpokenCleanup.clean(text), text) }
    }

    func testMarksSaidByName() {
        XCTAssertEqual(SpokenCleanup.clean("Dear Grandma, new paragraph, thank you for the scarf."), "Dear Grandma,\n\nThank you for the scarf.")
        XCTAssertEqual(SpokenCleanup.clean("Milk, new line, eggs, new line, bread."), "Milk\nEggs\nBread.")
        XCTAssertEqual(SpokenCleanup.clean("Are we still on for tonight question mark?"), "Are we still on for tonight?")
        for text in ["We launched a new line of shoes.", "Start a new paragraph here.", "That's a big question mark.", "The trial period is over.", "Writing large, newline-free data into a file."] {
            XCTAssertEqual(SpokenCleanup.clean(text), text)
        }
    }

    func testAddressesPathsAndFlags() {
        for (said, meant) in [
            ("Https colon slash slash docs dot example dot com", "https://docs.example.com"), ("Dash dash verbose.", "--verbose"), ("Dot env dot local.", ".env.local"),
            ("Slash users slash sam slash notes dot text.", "/users/sam/notes.txt"), ("Sam at example dot com", "sam@example.com"), ("Feature slash dark dash mode.", "feature/dark-mode"),
            ("Run git commit dash m now.", "Run git commit -m now."), ("Add a column called stripe underscore customer underscore id.", "Add a column called stripe_customer_id."),
            ("We need to underscore the point that latency matters.", "We need to underscore the point that latency matters."), ("He is a dot com millionaire.", "He is a dot com millionaire."),
            ("It's a dash of salt, and a slash command.", "It's a dash of salt, and a slash command."), ("Meet me at example dot com", "Meet me at example.com"),
        ] { XCTAssertEqual(SpokenCleanup.clean(TextCleanup.clean(said)), meant) }
    }

    func testDoublesSaidOnPurpose() {
        for text in ["Testing testing.", "Bora Bora.", "The log prints retry retry retry and then gives up.", "Uh-huh.", "Hmm."] { XCTAssertEqual(SpokenCleanup.clean(TextCleanup.clean(text)), text) }
        XCTAssertEqual(TextCleanup.clean("The the cat sat."), "The cat sat.")
        XCTAssertEqual(TextCleanup.clean("Um."), "")
    }

    func testTimesWrittenWithAFullStop() {
        XCTAssertEqual(TextCleanup.colonTimes("Our train leaves at 10.30 tomorrow, and call me at 5.15 pm.", british: false), "Our train leaves at 10:30 tomorrow, and call me at 5:15 pm.")
        for text in ["We grew 7.25 percent.", "Version 10.30 is out.", "It starts at 3.14 meters."] { XCTAssertEqual(TextCleanup.colonTimes(text, british: false), text) }
        XCTAssertEqual(TextCleanup.colonTimes("It leaves at 10.30 tomorrow.", british: true), "It leaves at 10.30 tomorrow.")
    }
}
