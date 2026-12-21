"""Checks for wer.py. Every expected count was worked out by hand."""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import wer
from normalize import normalize


def counts(reference, hypothesis):
    """(substitutions, deletions, insertions) between two plain texts."""
    score = wer.score_clip(reference, hypothesis)
    return score["substitutions"], score["deletions"], score["insertions"]


class WordErrors(unittest.TestCase):
    def test_identical(self):
        score = wer.score_clip("the cat sat", "the cat sat")
        self.assertEqual(counts("the cat sat", "the cat sat"), (0, 0, 0))
        self.assertEqual(score["wer"], 0.0)
        self.assertEqual(score["cer"], 0.0)

    def test_one_substitution(self):
        self.assertEqual(counts("the cat sat", "the dog sat"), (1, 0, 0))
        self.assertAlmostEqual(wer.score_clip("the cat sat", "the dog sat")["wer"], 1 / 3)

    def test_deletions_only(self):
        # "on" and "the" are missing: two of six reference words.
        self.assertEqual(counts("the cat sat on the mat", "the cat sat mat"), (0, 2, 0))
        self.assertAlmostEqual(wer.score_clip("the cat sat on the mat", "the cat sat mat")["wer"], 2 / 6)

    def test_insertions_only(self):
        # "big" and "fat" were added.
        self.assertEqual(counts("the cat sat", "the big fat cat sat"), (0, 0, 2))
        self.assertAlmostEqual(wer.score_clip("the cat sat", "the big fat cat sat")["wer"], 2 / 3)

    def test_mixed(self):
        # b -> x is a substitution and e is added: 2 mistakes on 4 words.
        self.assertEqual(counts("a b c d", "a x c d e"), (1, 0, 1))
        # b is missing and e -> x is a substitution.
        self.assertEqual(counts("a b c d e", "a c d x"), (1, 1, 0))
        self.assertAlmostEqual(wer.score_clip("a b c d", "a x c d e")["wer"], 0.5)

    def test_rate_can_pass_one(self):
        # One wrong word plus two extra ones against a single reference word.
        score = wer.score_clip("yes", "no not really")
        self.assertEqual(score["word_errors"], 3)
        self.assertEqual(score["wer"], 3.0)

    def test_empty_hypothesis(self):
        score = wer.score_clip("one two three", "")
        self.assertEqual(counts("one two three", ""), (0, 3, 0))
        self.assertEqual(score["wer"], 1.0)
        self.assertEqual(score["cer"], 1.0)

    def test_empty_reference(self):
        # Nothing was said, the engine made up two words: two insertions, no rate for this clip.
        score = wer.score_clip("", "thank you")
        self.assertEqual(counts("", "thank you"), (0, 0, 2))
        self.assertEqual(score["ref_words"], 0)
        self.assertIsNone(score["wer"])
        self.assertIsNone(score["cer"])

    def test_both_empty(self):
        score = wer.score_clip("", "")
        self.assertEqual(score["word_errors"], 0)
        self.assertEqual(score["wer"], 0.0)

    def test_alignment_steps(self):
        steps = wer.align("the cat sat on the mat".split(), "the cat sat mat".split())
        self.assertEqual([kind for kind, _, _ in steps], ["=", "=", "=", "D", "D", "="])
        self.assertEqual(steps[3], ("D", "on", None))
        steps = wer.align("a b".split(), "a x b".split())
        self.assertEqual(steps, [("=", "a", "a"), ("I", None, "x"), ("=", "b", "b")])


class CharacterErrors(unittest.TestCase):
    def test_one_wrong_letter(self):
        score = wer.score_clip("abc", "abd")
        self.assertEqual(score["char_errors"], 1)
        self.assertAlmostEqual(score["cer"], 1 / 3)

    def test_spaces_count_as_characters(self):
        # "hello world" has 11 characters; "word" misses one letter.
        score = wer.score_clip("hello world", "hello word")
        self.assertEqual((score["ref_chars"], score["char_errors"]), (11, 1))
        # Splitting one word in two is one added space, but one wrong word plus one extra word.
        score = wer.score_clip("cannot", "can not")
        self.assertEqual((score["char_errors"], score["word_errors"]), (1, 2))


class WithNormalizer(unittest.TestCase):
    def test_numbers_and_contractions_cost_nothing(self):
        reference = normalize("It's 3 PM, and we don't have $1,000.", "en")
        hypothesis = normalize("it is three p.m. and we do not have one thousand dollars", "en")
        self.assertEqual(wer.score_clip(reference, hypothesis)["word_errors"], 0)

    def test_a_wrong_number_costs_one_word(self):
        reference = normalize("Call me in twenty five minutes.", "en")       # call me in 25 minutes
        hypothesis = normalize("call me in 35 minutes", "en")
        score = wer.score_clip(reference, hypothesis)
        self.assertEqual((score["substitutions"], score["ref_words"]), (1, 5))

    def test_russian(self):
        reference = normalize("Привет, мир! Как дела?", "ru")                # привет мир как дела
        hypothesis = normalize("привет мир как дело", "ru")
        score = wer.score_clip(reference, hypothesis)
        self.assertEqual(counts(reference, hypothesis), (1, 0, 0))
        self.assertAlmostEqual(score["wer"], 1 / 4)
        # 19 characters with spaces; "дела" -> "дело" changes one.
        self.assertEqual((score["ref_chars"], score["char_errors"]), (19, 1))


class ManyClips(unittest.TestCase):
    def test_corpus_rate_is_total_errors_over_total_words(self):
        clips = [wer.score_clip("a b c", "a b x"),                 # 1 mistake, 3 words
                 wer.score_clip("a b c d e f g", "a b c d e f g")]  # 0 mistakes, 7 words
        # 1/10, not the average of 1/3 and 0.
        self.assertAlmostEqual(wer.corpus_rate(clips, "word"), 0.1)
        # Characters: 1 mistake on 5 + 13 = 18.
        self.assertAlmostEqual(wer.corpus_rate(clips, "char"), 1 / 18)

    def test_made_up_words_on_silence_count_in_the_corpus_rate(self):
        clips = [wer.score_clip("a b c d", "a b c d"), wer.score_clip("", "thank you")]
        self.assertAlmostEqual(wer.corpus_rate(clips, "word"), 2 / 4)

    def test_interval_when_all_clips_agree(self):
        # Every clip has 1 mistake in 4 words, so every redraw gives exactly 0.25.
        clips = [wer.score_clip("a b c d", "a b c x")] * 6
        self.assertEqual(wer.bootstrap_ci(clips), (0.25, 0.25))

    def test_interval_for_two_clips(self):
        # Clip A: 1 mistake in 2 words. Clip B: none in 2 words. A redraw is AA (0.5), AB or
        # BA (0.25), or BB (0.0), with chances 1/4, 1/2, 1/4. Far more than 2.5 percent of the
        # redraws sit at each end, so the 95 percent range runs from 0.0 to 0.5.
        clips = [wer.score_clip("a b", "a x"), wer.score_clip("a b", "a b")]
        self.assertEqual(wer.bootstrap_ci(clips), (0.0, 0.5))

    def test_interval_repeats_and_holds_the_rate(self):
        clips = [wer.score_clip("a b c d", hyp) for hyp in ["a b c d", "a x c d", "a b", "a b c d e", "x y c d"]]
        first, second = wer.bootstrap_ci(clips), wer.bootstrap_ci(clips)
        self.assertEqual(first, second)
        low, high = first
        self.assertLessEqual(low, wer.corpus_rate(clips))
        self.assertLessEqual(wer.corpus_rate(clips), high)
        self.assertLess(low, high)

    def test_interval_without_clips(self):
        self.assertIsNone(wer.bootstrap_ci([]))

    def test_percentile(self):
        self.assertEqual(wer.percentile([5, 1, 3, 2, 4], 0.5), 3)
        # Ten values: the 90 percent spot is 0.9 x 9 = 8.1 steps in, a tenth of the way from 9 to 10.
        self.assertAlmostEqual(wer.percentile(range(1, 11), 0.9), 9.1)
        self.assertEqual(wer.percentile([7], 0.9), 7)
        self.assertIsNone(wer.percentile([], 0.5))


if __name__ == "__main__":
    unittest.main()
