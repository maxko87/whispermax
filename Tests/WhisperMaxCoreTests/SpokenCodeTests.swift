import XCTest
@testable import WhisperMaxCore

final class SpokenCodeTests: XCTestCase {
    private func check(_ pairs: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (said, meant) in pairs { XCTAssertEqual(SpokenCleanup.clean(TextCleanup.clean(said)), meant, file: file, line: line) }
    }

    func testAddressesAndPaths() {
        check([
            ("Please contact Priya Rahman at priya. Raman at northwind.io for anything urgent.", "Please contact Priya Rahman at priya.raman@northwind.io for anything urgent."),
            ("Look in superbase slash functions slash send dash email slash index dot ts for the bug.", "Look in supabase/functions/send-email/index.ts for the bug."),
            ("Create a branch called chore slash bump dash deps and push it.", "Create a branch called chore/bump-deps and push it."),
            ("Put the secret in.env.local and make sure.jitignore covers it.", "Put the secret in .env.local and make sure .gitignore covers it."),
            ("Point the button at slash signup question mark ref equals newsletter.", "Point the button at /signup?ref=newsletter."),
            ("Open the file at slash var slash log slash system dot log.", "Open the file at /var/log/system.log."),
        ])
    }

    func testBracketsAndOperators() {
        check([
            ("Add a retry to fetchUser open paren ID close paren.", "Add a retry to fetchUser(id)."),
            ("Call handle submit open paren close paren when the form is valid.", "Call handleSubmit() when the form is valid."),
            ("Change it to if open paren count triple equals zero close paren.", "Change it to if (count === 0)."),
            ("The type is array open angle bracket string close angle bracket.", "The type is array<string>."),
            ("Write const x equals 5 semicolon on the first line.", "Write const x = 5; on the first line."),
            ("Commit it as fix open paren auth close paren colon refresh expired tokens.", "Commit it as fix(auth): refresh expired tokens."),
        ])
    }

    func testNamesInCode() {
        check([
            ("Move the fetch into a use effect hook.", "Move the fetch into a useEffect hook."),
            ("In billing.ts, the calculate prorated amount function returns NAND.", "In billing.ts, the calculateProratedAmount function returns NaN."),
            ("Okay, so in billing.t's, the calculate prorated amount function returns NAND.", "Okay, so in billing.ts, the calculateProratedAmount function returns NaN."),
            ("In billing dot ts, the calculate prorated amount function uses plan dot start date.", "In billing.ts, the calculateProratedAmount function uses plan.startDate."),
            ("Geek push to the main branch.", "git push to the main branch."),
            ("Run git log dash dash one line.", "Run git log --oneline."),
            ("Do a git reset dash dash hard head tilde one.", "Do a git reset --hard HEAD~1."),
            ("Tag the release V2 dot 3 dot 1.", "Tag the release v2.3.1."),
            ("Can someone review my dock today?", "Can someone review my doc today?"),
        ])
    }

    func testOrdinaryWordsStay() {
        check(["Open the bracket on the shelf.", "The dock needs a new coat of paint.", "Can you review my dock reservation for Saturday?", "Slash prices by half.", "The geek push for better laptops.",
               "Use state funds for the road.", "Two plus two equals four.", "The function was at the hotel.", "Put the pipe under the sink.", "He gave the head tilt of a dog.", "We were at Priya's. Raman called.",
               "CpWER (individual headsets) was 10%.", "Add a dash of salt.", "The calculate button does nothing.", "The colon is part of the gut.", "Use context when you judge people.",
               "Nobody remembers what our conference hashtag was.", "The underscore in the film was beautiful.", "Use form letters for the replies."].map { ($0, $0) })
    }

    func testGreetings() {
        check([("Hi Tom, so I know we talked about the kitchen last week.", "Hi Tom, I know we talked about the kitchen last week."), ("It's still is still dripping.", "It's still dripping."), ("Hey Sam, so far so good on my side.", "Hey Sam, so far so good on my side.")])
    }
}
