import XCTest
@testable import WhisperMaxCore

final class SpokenTakebacksTests: XCTestCase {
    func testWhatIsTakenBackGoes() {
        for (said, meant) in [
            ("Thanks for the update. Please call me tonight. Actually, never mind that last part.", "Thanks for the update."),
            ("I think the problem is the database. Let me rephrase: the problem is how we query the database.", "The problem is how we query the database."),
            ("I'd like the window seat, on second thought, give me the aisle.", "Give me the aisle."),
            ("Hey Marcus, on second thought, don't bother printing the handouts.", "Hey Marcus, don't bother printing the handouts."),
            ("So what I'd, never mind that, just send me the raw file.", "Just send me the raw file."),
            ("Get some red wine, actually, you know what, get sparkling cider instead.", "Get sparkling cider instead."),
            ("The deadline is not Tuesday, I meant to say Wednesday.", "The deadline is Wednesday."),
            ("Park on Elm Street, not Elm, sorry, Oak Street.", "Park on Oak Street."),
            ("I'll need about 20 minutes, actually more like 40.", "I'll need about 40 minutes."),
            ("It'll be $40, no, more like $60 a month.", "It'll be $60 a month."),
            ("The cake should be chocolate, no, let's go with lemon.", "The cake should be lemon."),
            ("The bug is in the checkout page, no, sorry, it's in the login page.", "The bug is in the login page."),
            ("Can we talk tomorrow, or rather the day after tomorrow?", "Can we talk the day after tomorrow?"),
        ] { XCTAssertEqual(SpokenCleanup.clean(said), meant) }
    }

    func testUnfinishedStartsGo() {
        XCTAssertEqual(SpokenCleanup.clean("I was going to actually let's just cancel the whole order."), "Let's just cancel the whole order.")
        XCTAssertEqual(SpokenCleanup.clean("Do you want to how about we just order pizza?"), "How about we just order pizza?")
        XCTAssertEqual(SpokenCleanup.clean("Have you seen the, wait, is that my charger?"), "Wait, is that my charger?")
    }

    func testNothingTakenBackStays() {
        for s in ["Never mind that last part.", "It looks more like 40 than 30.", "We talked about what if we lose the deal.", "I asked what if we moved it.",
                  "Let's meet Monday. On second thought, let's do Tuesday.", "Can you rephrase that for me? Let me rephrase the question.", "It's not Bob, it's Rob.",
                  "Tell her not to worry, I meant it.", "I didn't want to let's say offend him.", "If you want to, let's go tomorrow.", "When you get to the, wait for me at the door.",
                  "If that's what you want to do, let's do it.", "We can go if you want to, let's see.", "I was looking for a, let's say, cheaper option.",
                  "We chose Rust, not Go, sorry about that.", "I like Paris, not Paris Hilton, no offense.", "I gave her the what if speech.",
                  "When you edit the contract, strike that second clause about late fees."] {
            XCTAssertEqual(SpokenCleanup.clean(s), s)
        }
    }
}
