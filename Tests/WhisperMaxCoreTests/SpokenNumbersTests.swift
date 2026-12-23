import XCTest
@testable import WhisperMaxCore

final class SpokenNumbersTests: XCTestCase {
    func testDigitsSaidOneByOne() {
        for (said, meant) in [("My number's 312 five five five zero one four seven.", "My number's 312-555-0147."), ("It's number eight eight three two, thanks.", "It's number 8832, thanks."),
                              ("Flight one oh one lands soon.", "Flight 101 lands soon."), ("O two one three nine", "02139"), ("Double oh seven", "007"),
                              ("Zero point zero zero five", "0.005"), ("Sales were up two point four percent.", "Sales were up 2.4 percent."), ("Four fifteen pm", "4:15 pm"), ("Noon to 1.30.", "Noon to 1:30."),
                              ("Cut it to 3 16ths of an inch.", "Cut it to 3/16 of an inch.")] { XCTAssertEqual(TextCleanup.clean(said), meant) }
    }

    func testWordsThatAreNotOneNumberStay() {
        for s in ["Count one two three four.", "On the count of three, one, two, three.", "One or two three year olds.", "It's a one two punch.", "I need two four packs.", "We have five or six options.", "One in two people agree."] {
            XCTAssertEqual(TextCleanup.clean(s), s)
        }
    }

    func testHmAloneIsAnAnswer() { XCTAssertEqual(TextCleanup.clean("Hm."), "Hm.") }
}
