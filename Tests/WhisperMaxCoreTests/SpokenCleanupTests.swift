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

    func testFalseStartsGo() {
        check("Did you, did you lock the back door?", "Did you lock the back door?")
        check("Did you? Did you lock the back door?", "Did you lock the back door?")
        check("I need to, I need to call the bank today.", "I need to call the bank today.")
        check("Please keep your foot, keep your foot raised tonight.", "Please keep your foot raised tonight.")
        check("Could we do Wednesday, could we do Wednesday afternoon?", "Could we do Wednesday afternoon?")
        check("Make it sound less? less defensive please.", "Make it sound less defensive please.")
        check("Then give me... give me three examples.", "Then give me three examples.")
        check("The total was three hundred, three hundred and twelve dollars.", "The total was three hundred and twelve dollars.")
        check("The rash is, you know, is getting better.", "The rash is getting better.")
        check("I was going to, what if we just wait until Monday?", "What if we just wait until Monday?")
        check("I was gonna, do you want me to pick her up?", "Do you want me to pick her up?")
    }

    func testRepeatsOnPurposeStay() {
        for text in ["If you can, you can join us at six.", "I know, I know, it is late.", "Thank you, thank you so much for the ride.",
                     "Don't worry about it, it probably works.", "And as you know, as the memo says, we close at five.", "If it breaks, it breaks.",
                     "He had, you know, had enough.", "No, no, leave it there.", "Did you? Really?", "It is what it is, it is fine.",
                     "Mark the urgent ones as red on the chart.", "Did you get commit access for Dana?"] {
            XCTAssertEqual(SpokenCleanup.clean(text).replacingOccurrences(of: ", you know,", with: ""), text.replacingOccurrences(of: ", you know,", with: ""))
        }
    }

    func testWordsTheModelMixesUp() {
        check("How do I undo my last get commit?", "How do I undo my last git commit?")
        check("Open billing.t's and fix the total.", "Open billing.ts and fix the total.")
        check("When I open the messages, mark them as red.", "When I open the messages, mark them as read.")
        check("The endpoint returns Jason but the date is wrong.", "The endpoint returns JSON but the date is wrong.")
        check("Send the file to Jason before lunch.", "Send the file to Jason before lunch.")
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
        check("Stop the emails to max at zinc.com and max at dover.io.", "Stop the emails to max@zinc.com and max@dover.io.")
        check("Reach out to sarah at acme.co or john at acme.co.", "Reach out to sarah@acme.co or john@acme.co.")
        check("Send emails to everyone at acme.com.", "Send emails to everyone at acme.com.")
        check("She works at google.com now and he works at meta.com.", "She works at google.com now and he works at meta.com.")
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
        // The words in front, or the unit, are said only once or twice.
        check("Upgrade the project to Node 20, sorry, Node 22, and update the config.", "Upgrade the project to Node 22, and update the config.")
        check("It goes to review November 2nd. Sorry, November 3rd, because Monday is a holiday.", "It goes to review November 3rd, because Monday is a holiday.")
        check("It's Saturday, starting at 9, sorry, starting at 10, at the garden.", "It's Saturday, starting at 10, at the garden.")
        check("Bump the timeout to 15 seconds. Actually, make it 20. Then add a retry.", "Bump the timeout to 20 seconds. Then add a retry.")
        check("Tuesday at 10 a.m. Sorry, ten thirty. The electrician is late.", "Tuesday at ten thirty a.m. The electrician is late.")
        check("Limit it to 10 requests a minute. Make that 5 per user.", "Limit it to 5 requests a minute per user.")
        check("It started with release 2.14, wait 2.15. Find the commit.", "It started with release 2.15. Find the commit.")
        check("Want to grab brunch Sunday? No, wait, Saturday?", "Want to grab brunch Saturday?")
        // Not corrections.
        check("Cook it for 10 minutes, wait 5, and serve.", "Cook it for 10 minutes, wait 5, and serve.")
        check("I was 10 minutes late. Sorry, 5 people were ahead of me.", "I was 10 minutes late. Sorry, 5 people were ahead of me.")
        check("We need 20 chairs. Make it 2 rows of 10.", "We need 20 chairs. Make it 2 rows of 10.")
        // A different kind of thing is not a correction.
        check("Call me Tuesday, sorry, I was out.", "Call me Tuesday, sorry, I was out.")
        check("I have two dogs, sorry about the noise.", "I have two dogs, sorry about the noise.")
    }

    func testShortFalseStarts() {
        check("I keep, I keep seeing it come up in interviews.", "I keep seeing it come up in interviews.")
        check("It's still, it's still dripping all day.", "It's still dripping all day.")
        check("Move the, move the budget section up.", "Move the budget section up.")
        check("I'm so, I'm so proud of you.", "I'm so proud of you.")
        check("We found out how large files get, get handled.", "We found out how large files get handled.")
        check("It's next week, but we've we're actually out of town.", "It's next week, but we're actually out of town.")
        check("It leaks a lot. Could you could someone take a look?", "It leaks a lot. Could someone take a look?")
        check("It's Megan. I kind of. I wanted to ask about the bike.", "It's Megan. I wanted to ask about the bike.")
        check("They bought library books, and you know, the rest went to the playground.", "They bought library books, and the rest went to the playground.")
        check("Is it true that if we go is it true that if we go early the line is short?", "Is it true that if we go early the line is short?")
        check("So I was going to say that, I was going to say that we could wait.", "I was going to say that we could wait.")
        // Meant.
        check("We are not going back. We are not going back there.", "We are not going back. We are not going back there.")
        check("Dial one two three four one two three four five.", "Dial one two three four one two three four five.")
        check("I know, I know it's late.", "I know, I know it's late.")
        check("It works, it works really well.", "It works, it works really well.")
        check("I love it so, so much.", "I love it so, so much.")
        check("Do what you can, can you?", "Do what you can, can you?")
        check("If you could, would you help?", "If you could, would you help?")
        check("That's what they get, get over it.", "That's what they get, get over it.")
        check("Let it be, be patient.", "Let it be, be patient.")
    }

    func testSpokenEllipsis() {
        XCTAssertEqual(TextCleanup.clean("I was thinking, dot dot dot, maybe we should wait."), "I was thinking... maybe we should wait.")
        XCTAssertEqual(TextCleanup.clean("Well, dot, dot, dot."), "Well...")
        XCTAssertEqual(TextCleanup.clean("Dot dot dot and then nothing."), "...and then nothing.")
        XCTAssertEqual(TextCleanup.clean("Loading dot dot dot"), "Loading...")
        XCTAssertEqual(TextCleanup.clean("Put a dot. Then another dot."), "Put a dot. Then another dot.")
        XCTAssertEqual(SpokenCleanup.clean(TextCleanup.clean("I was thinking dot dot dot maybe we wait.")), "I was thinking... maybe we wait.")
        XCTAssertEqual(SpokenCleanup.clean(TextCleanup.clean("Run cd dot dot slash dot dot slash assets.")), "Run cd ../../assets.")
    }

    func testPoundsOfWeight() {
        XCTAssertEqual(SpokenCleanup.spellOutPounds("We're aiming for £5,000."), "We're aiming for 5,000 pounds.")
        XCTAssertEqual(SpokenCleanup.spellOutPounds("It weighs £2.5 million, not £3"), "It weighs 2.5 million pounds, not 3 pounds")
        XCTAssertEqual(SpokenCleanup.spellOutPounds("about £40 pounds of rice"), "about 40 pounds of rice")
        XCTAssertEqual(SpokenCleanup.spellOutPounds("The £ sign costs $5."), "The £ sign costs $5.")
    }

    /// Thousands said with a K are typed as money when the dictation is about money.
    func testThousandsWithAK() {
        check("Can you find any work I can offset against the income? I bet I could find twenty or thirty K to lower it by.",
              "Can you find any work I can offset against the income? I bet I could find $20-30k to lower it by.")
        check("Salary is somewhere around one fifty K.", "Salary is somewhere around $150k.")
        check("Rent is three K a month.", "Rent is $3k a month.")
        check("Budget is twenty to thirty K.", "Budget is $20-30k.")
        check("He makes a hundred and twenty K.", "He makes $120k.")
        check("Somewhere between fifty and sixty K a year.", "Somewhere between $50k and $60k a year.")
        check("It came to $14,200, about $3K over budget.", "It came to $14,200, about $3K over budget.")
        // Not money: a run, a screen, things counted.
        check("I ran a five K this morning.", "I ran a five K this morning.")
        check("The 4K monitor costs too much.", "The 4K monitor costs too much.")
        check("We charge five bucks and have ten K users.", "We charge five bucks and have ten K users.")
        check("Maybe twenty, thirty K.", "Maybe twenty, thirty K.")
    }

    /// Text without a single letter used to be taken for noise, so "2025" on its own was never typed.
    func testNumbersOnTheirOwnAreTyped() {
        for (heard, typed) in [("2025", "2025"), ("2025.", "2025."), ("12:30", "12:30"), ("415-555-0147", "415-555-0147"), ("$20", "$20"), ("7", "7"), ("50%.", "50%."), ("dot dot dot", "...")] {
            let text = SpokenCleanup.clean(TextCleanup.clean(heard))
            XCTAssertEqual(text, typed)
            XCTAssertFalse(TextCleanup.isLikelyHallucination(text, speechSeconds: 0.5), heard)
        }
        for noise in ["", ".", "?", " - ", "you", "Thank you."] {
            XCTAssertTrue(TextCleanup.isLikelyHallucination(noise, speechSeconds: 0.3), noise)
        }
    }
}
