"""Checks for normalize.py. Every expected value was worked out by hand from the rules in that file."""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from normalize import normalize, normalize_basic, normalize_english


class EnglishBasics(unittest.TestCase):
    def test_case_and_punctuation(self):
        self.assertEqual(normalize_english("Hello, World!"), "hello world")
        self.assertEqual(normalize_english("I’m “quoted” — yes…"), "i am quoted yes")
        self.assertEqual(normalize_english("well-known café"), "well known cafe")

    def test_empty(self):
        self.assertEqual(normalize_english(""), "")
        self.assertEqual(normalize_english("  ...  "), "")

    def test_fillers_are_dropped(self):
        self.assertEqual(normalize_english("Um, I think, uh, it works. Hmm."), "i think it works")
        self.assertEqual(normalize_english("ummm erm mhm mm okay"), "okay")

    def test_sound_notes_are_dropped(self):
        self.assertEqual(normalize_english("[BLANK_AUDIO] hello (laughs) there"), "hello there")
        # Ordinary text in round brackets is kept.
        self.assertEqual(normalize_english("call me (after lunch)"), "call me after lunch")

    def test_spelling_variants(self):
        self.assertEqual(normalize_english("OK"), normalize_english("okay"))
        self.assertEqual(normalize_english("O.K. Dr. Who vs. Mr. X"), "okay doctor who versus mister x")
        self.assertEqual(normalize_english("R&D"), "r and d")
        self.assertEqual(normalize_english("the U.S.A. is big"), "the usa is big")

    def test_running_it_twice_changes_nothing(self):
        for text in ["It's 3:30 PM.", "$3.50 and one dollar", "the 2nd of twenty one", "Um, we'll see 1,000."]:
            once = normalize_english(text)
            self.assertEqual(normalize_english(once), once)


class EnglishContractions(unittest.TestCase):
    def test_not(self):
        self.assertEqual(normalize_english("I don't know"), "i do not know")
        self.assertEqual(normalize_english("isn't wasn't couldn't"), "is not was not could not")
        self.assertEqual(normalize_english("can't cannot won't shan't"), "can not can not will not shall not")

    def test_written_out_form_matches(self):
        self.assertEqual(normalize_english("We'll see, they're here."), normalize_english("we will see they are here"))
        self.assertEqual(normalize_english("I've said I'm done"), "i have said i am done")
        self.assertEqual(normalize_english("shouldn't've"), "should not have")

    def test_would_or_had(self):
        self.assertEqual(normalize_english("you'd like it"), "you would like it")
        self.assertEqual(normalize_english("she'd been there"), "she had been there")

    def test_is_or_has_or_ownership(self):
        self.assertEqual(normalize_english("it's fine"), "it is fine")
        self.assertEqual(normalize_english("it's been fun"), "it has been fun")
        self.assertEqual(normalize_english("the dog's bowl"), "the dogs bowl")

    def test_casual_forms(self):
        self.assertEqual(normalize_english("gonna wanna gotta"), "going to want to got to")
        self.assertEqual(normalize_english("let's go, y'all"), "let us go you all")


class EnglishNumbers(unittest.TestCase):
    def same(self, *texts):
        """All texts must clean up to the same thing; returns it."""
        results = {normalize_english(text) for text in texts}
        self.assertEqual(len(results), 1, results)
        return results.pop()

    def test_small_numbers(self):
        self.assertEqual(self.same("3", "three"), "3")
        self.assertEqual(self.same("25", "twenty five", "twenty-five"), "25")
        self.assertEqual(normalize_english("I have three cats and eleven fish"), "i have 3 cats and 11 fish")

    def test_hundreds_and_thousands(self):
        self.assertEqual(self.same("1,000", "1000", "one thousand", "a thousand"), "1000")
        self.assertEqual(self.same("105", "one hundred and five", "one hundred five", "a hundred and five"), "105")
        self.assertEqual(self.same("2,345", "two thousand three hundred forty five"), "2345")
        self.assertEqual(self.same("1,200", "twelve hundred", "one thousand two hundred"), "1200")
        self.assertEqual(self.same("1,200,000", "one million two hundred thousand", "1.2 million"), "1200000")

    def test_decimals(self):
        self.assertEqual(self.same("3.14", "three point one four"), "3.14")
        self.assertEqual(self.same("0.5", "zero point five", "0.50"), "0.5")
        self.assertEqual(self.same("2", "2.0", "two point zero"), "2")

    def test_years(self):
        self.assertEqual(self.same("1999", "nineteen ninety nine", "nineteen ninety-nine"), "1999")
        self.assertEqual(self.same("2026", "twenty twenty six", "two thousand twenty six", "two thousand and twenty six"), "2026")
        self.assertEqual(self.same("1905", "nineteen oh five"), "1905")
        self.assertEqual(self.same("2010", "twenty ten", "two thousand ten"), "2010")

    def test_ordinals(self):
        self.assertEqual(self.same("1st", "first"), "1st")
        self.assertEqual(self.same("3rd", "third"), "3rd")
        self.assertEqual(self.same("12th", "twelfth"), "12th")
        self.assertEqual(self.same("21st", "twenty first", "twenty-first"), "21st")
        self.assertEqual(self.same("May 30th", "may thirtieth"), "may 30th")
        self.assertEqual(self.same("101st", "one hundred and first"), "101st")

    def test_second_is_special(self):
        # On its own "second" stays a word, and "2nd" is turned into it.
        self.assertEqual(self.same("the second time", "the 2nd time"), "the second time")
        self.assertEqual(normalize_english("wait one second"), "wait 1 second")
        # Right after twenty..ninety it is read as an ordinal.
        self.assertEqual(self.same("the 22nd", "the twenty second"), "the 22nd")

    def test_money(self):
        self.assertEqual(self.same("$5", "five dollars", "5 dollars"), "5 dollars")
        self.assertEqual(self.same("$1", "one dollar"), "1 dollars")
        self.assertEqual(self.same("$3.50", "three dollars and fifty cents", "3 dollars 50 cents"), "3 dollars 50 cents")
        self.assertEqual(self.same("$1,234.56", "$1234.56"), "1234 dollars 56 cents")
        self.assertEqual(self.same("$3.5 million", "three point five million dollars"), "3500000 dollars")
        self.assertEqual(self.same("€20", "20€", "twenty euros"), "20 euros")
        self.assertEqual(self.same("£8", "eight pounds"), "8 pounds")

    def test_percent(self):
        self.assertEqual(self.same("50%", "fifty percent", "50 percent"), "50 percent")

    def test_clock_times(self):
        self.assertEqual(self.same("3:30 PM", "3:30pm", "three thirty p.m.", "3:30 p.m."), "330 pm")
        self.assertEqual(self.same("5:05", "five oh five"), "505")

    def test_digit_strings(self):
        self.assertEqual(self.same("one two three", "1 2 3", "123"), "123")
        self.assertEqual(self.same("911", "nine one one"), "911")
        self.assertEqual(self.same("007", "zero zero seven"), "007")

    def test_words_that_only_look_like_numbers(self):
        self.assertEqual(normalize_english("oh no, a point for someone"), "oh no a point for someone")
        self.assertEqual(normalize_english("an hour and a half"), "an hour and a half")

    def test_things_that_are_not_handled_stay_different(self):
        # Written down so a change in behaviour is noticed; see "does NOT handle" in normalize.py.
        self.assertNotEqual(normalize_english("1/2"), normalize_english("one half"))
        self.assertNotEqual(normalize_english("the 90s"), normalize_english("the nineties"))
        self.assertNotEqual(normalize_english("a 20 second pause"), normalize_english("a twenty second pause"))
        self.assertNotEqual(normalize_english("5k"), normalize_english("five thousand"))


class OtherLanguages(unittest.TestCase):
    def test_russian(self):
        self.assertEqual(normalize_basic("Привет, мир!"), "привет мир")
        self.assertEqual(normalize("Ёлка — это ДЕРЕВО.", "ru"), "елка это дерево")
        self.assertEqual(normalize("Кто-то сказал: «Да».", "ru"), "кто то сказал да")
        # The short "й" is one letter and must survive the clean-up.
        self.assertEqual(normalize("Мой чай", "ru"), "мой чай")

    def test_numbers_and_fillers_are_left_alone(self):
        self.assertEqual(normalize("Три, 3.", "ru"), "три 3")

    def test_other_scripts_and_forms(self):
        self.assertEqual(normalize_basic("Straße"), "strasse")
        self.assertEqual(normalize_basic("l'homme"), "lhomme")
        self.assertEqual(normalize_basic("ＡＢＣ　１２３"), "abc 123")
        self.assertEqual(normalize_basic("  many   spaces\n here "), "many spaces here")
        self.assertEqual(normalize_basic(""), "")

    def test_language_picks_the_normalizer(self):
        self.assertEqual(normalize("It's three", "en"), "it is 3")
        self.assertEqual(normalize("It's three", "en-US"), "it is 3")
        self.assertEqual(normalize("It's three", "de"), "its three")


if __name__ == "__main__":
    unittest.main()
