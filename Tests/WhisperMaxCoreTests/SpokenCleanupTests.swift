import XCTest
@testable import WhisperMaxCore

final class SpokenCleanupTests: XCTestCase {
    private func check(_ said: String, _ typed: String, line: UInt = #line) {
        XCTAssertEqual(SpokenCleanup.clean(said), typed, line: line)
    }

    func testFillersGo() {
        check("So can you send me the budget by Friday? You know, the one from last week.", "Can you send me the budget by Friday? The one from last week.")
        check("Okay, so the meeting moved to 3 PM, and, like, nobody told Dana.", "The meeting moved to 3 PM, and nobody told Dana.")
        check("Write a function that sorts users by age and, you know, handles nulls.", "Write a function that sorts users by age and handles nulls.")
        check("Send it Friday, you know, the short one.", "Send it Friday, the short one.")
        check("Well, I kind of think we should wait, I mean, the data isn't ready.", "I think we should wait, the data isn't ready.")
        check("Oh, and remind Sam to bring the keys.", "Remind Sam to bring the keys.")
        check("The disk was, like, totally full.", "The disk was totally full.")
        check("It broke again, you know?", "It broke again?")
        check("It works but like nobody uses it.", "It works but nobody uses it.")
    }

    func testMeantWordsStay() {
        for text in ["I like the new layout and it looks like the old one.", "Do you know what kind of printer we need?",
                     "I need to get hub caps for the Civic.", "Meet me at the coffee shop, dot your i's.", "It feels like ten years.", "You know the kids love it.",
                     "The well is dry so we need water.", "I'd like to book a table for four, something like seven thirty.",
                     "Tell her I mean it, and that you know the way.", "It was so cold that the pipes froze.",
                     "So far so good with the new build.", "Okay, thanks.", "Well, sure.", "What is the capital of France?",
                     "Fruits, like apples, are on sale.", "You know the answer to this one.", "It is a kind of glue.",
                     "Is this what you would like, or not?", "Sorry, I missed two calls.", "So", "You know,"] {
            check(text, text)
        }
    }

    func testFillersWithoutCommas() {
        check("Can you like send me the file?", "Can you send me the file?")
        check("I'm running like ten minutes late.", "I'm running ten minutes late.")
        check("It was like totally broken.", "It was totally broken.")
        check("We should you know push the launch.", "We should push the launch.")
        check("It broke, but I mean we almost shipped it.", "It broke, but we almost shipped it.")
        check("It like silently returns null.", "It silently returns null.")
    }

    func testWrittenForms() {
        check("Email ops at northwind.io about it.", "Email ops@northwind.io about it.")
        check("Write to jane dot doe at example dot com.", "Write to jane.doe@example.com.")
        check("It is on acme.com slash pricing.", "It is on acme.com/pricing.")
        check("Open config dot yaml and dot env.", "Open config.yaml and .env.")
        check("Give it 512 megs.", "Give it 512 MB.")
        check("The fast API service uses a web socket.", "The FastAPI service uses a WebSocket.")
        XCTAssertEqual(SpokenCleanup.clean(TextCleanup.clean("It is in slash etc slash nginx slash nginx dot conf.")), "It is in /etc/nginx/nginx.conf.")
    }

    func testSpeed() {
        let long = String(repeating: "So I was like thinking we should you know email ops at northwind.io about it. ", count: 40)
        _ = SpokenCleanup.clean(long)
        let start = Date()
        _ = SpokenCleanup.clean(long)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.1, "a 4 minute dictation")
    }

    func testCorrections() {
        check("Let's meet Tuesday, no wait, Wednesday at noon.", "Let's meet Wednesday at noon.")
        check("Let's meet on Tuesday, sorry, on Wednesday.", "Let's meet on Wednesday.")
        check("Please order two boxes, sorry, three boxes of gloves.", "Please order three boxes of gloves.")
        check("The call is at 10 AM, no wait, 11 AM.", "The call is at 11 AM.")
        check("It costs $7,000, wait no, $4,000.", "It costs $4,000.")
        check("Move it to March, I mean April.", "Move it to April.")
        // A different kind of thing is not a correction.
        check("Call me Tuesday, sorry, I was out.", "Call me Tuesday, sorry, I was out.")
        check("I have two dogs, sorry, three cats scared them.", "I have two dogs, sorry, three cats scared them.")
    }
}
