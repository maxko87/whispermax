import XCTest
@testable import WhisperMaxCore

final class ContextTermsTests: XCTestCase {
    /// A stand-in for the bundled word list: these count as everyday words.
    private let everyday: Set<String> = ["thanks", "note", "about", "lease", "renewal", "unit", "street", "will", "sign", "friday",
                                         "heater", "fixed", "great", "news", "meeting", "moved", "thursday", "noon", "please", "bring",
                                         "laptops", "follow", "list", "running", "shows", "ask", "build", "well", "known", "mail", "said", "plan", "fine", "shipped"]
    private func pick(_ before: String, title: String = "", after: String = "") -> [String] {
        ContextTerms.pick(title: title, before: before, after: after, isEveryday: { everyday.contains($0.lowercased()) })
    }

    func testNamesAndTermsButNotEverydayWords() {
        XCTAssertEqual(pick("Thanks for the note about the lease renewal. Ngozi Okafor will sign on Friday."), ["Okafor", "Ngozi"])
        XCTAssertEqual(pick("Great news! The meeting moved to Thursday at noon. Please bring laptops and a follow-up list."), [])
    }

    func testCodeAndFileNames() {
        let terms = pick("useEffect(() => fetchEvents(userId)) in calendar.ts and user_id")
        XCTAssertEqual(Set(terms), ["useEffect", "fetchEvents", "userId", "calendar.ts", "user_id"])
    }

    func testClosestToTheCursorFirstAndTitleBeforeThat() {
        XCTAssertEqual(pick("Priya said Kubernetes", title: "Okafor"), ["Okafor", "Kubernetes", "Priya"])
        XCTAssertEqual(pick("Priya", after: "Castellano"), ["Priya", "Castellano"])
    }

    func testPossessivesContractionsAndShortWords() {
        XCTAssertEqual(pick("Okafor's plan. Don't. It's fine. AWS and CORS."), ["CORS", "Okafor"])
        XCTAssertEqual(pick("O'Brien and well-known e-mail"), ["O'Brien"])
        XCTAssertEqual(pick("It hasn't shipped. Wasn't Okafor's."), ["Okafor"])
        XCTAssertEqual(pick("Thanks. Great news, Priya."), ["Priya"])
    }

    func testEachWordOnceAndAtMostTheLimit() {
        XCTAssertEqual(pick("Okafor okafor OKAFOR"), ["OKAFOR"])
        let many = (0..<100).map { "Zq\($0)x" }.joined(separator: " ")
        XCTAssertEqual(pick(many).count, ContextTerms.limit)
    }
}

final class LearnedWordsTests: XCTestCase {
    private let everyday: Set<String> = ["ticket", "with", "please", "send", "the", "invoice", "and", "tell", "them", "it", "is", "due",
                                         "friday", "meet", "at", "noon", "just", "want", "to", "see", "you", "tomorrow", "about", "lease", "leash"]
    private func fixes(_ typed: String, _ now: String) -> [String] {
        LearnedWords.fixes(typed: typed, now: now, isEveryday: { everyday.contains($0.lowercased()) })
    }

    func testAOneWordFixOfAMisheardName() {
        XCTAssertEqual(fixes("Please send the invoice to Okeforce and tell them it is due Friday.",
                             "Hi,\nPlease send the invoice to Okafor and tell them it is due Friday.\nThanks"), ["Okafor"])
        XCTAssertEqual(fixes("Please send the invoice to Pin danic and tell them it is due Friday.",
                             "Please send the invoice to Pydantic and tell them it is due Friday."), ["Pydantic"])
    }

    func testNothingWhenUnchangedRewrittenOrAnEverydayWord() {
        XCTAssertEqual(fixes("Please send the invoice to Okafor today.", "Please send the invoice to Okafor today."), [])
        XCTAssertEqual(fixes("Please send the invoice to Okafor today.", "Something else entirely was written here instead."), [])
        // "leash" to "lease" is an everyday word: the rules and the model handle those, not this list.
        XCTAssertEqual(fixes("Please send the leash and tell them it is due Friday.", "Please send the lease and tell them it is due Friday."), [])
        // A different word, not a fix of a misheard one.
        XCTAssertEqual(fixes("Please send the invoice to Bob and tell them it is due Friday.", "Please send the invoice to Kubernetes and tell them it is due Friday."), [])
    }
}

final class ScreenWordGuardTests: XCTestCase {
    func testKeepsSwapsThatFitAndUndoesOnesThatLoseWords() {
        XCTAssertEqual(ScreenWordGuard.keep(heard: "the Vyte build and web hook", checked: "the Vite build and webhook"), "the Vite build and webhook")
        XCTAssertEqual(ScreenWordGuard.keep(heard: "email summit.northwind.io. today", checked: "email Northwind. today"), "email summit.northwind.io. today")
        XCTAssertEqual(ScreenWordGuard.keep(heard: "join EastsideHelps and Kiera", checked: "join Eastside and Kiara"), "join EastsideHelps and Kiara")
        XCTAssertEqual(ScreenWordGuard.keep(heard: "same text", checked: "same text"), "same text")
        XCTAssertEqual(ScreenWordGuard.keep(heard: "a 16-week plan", checked: "a two-week plan"), "a 16-week plan")
    }

    func testSkipsTheNamePartOfEmailAddresses() {
        XCTAssertEqual(ContextTerms.pick(before: "write to d.ramirez@acme.co or Okafor", isEveryday: { ["write", "acme"].contains($0) }), ["Okafor"])
    }
}
