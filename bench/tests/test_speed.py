"""Checks the speed run's bookkeeping: reading times out of what an app prints, the turn order,
and the fastest/middle summary. No speech model is needed; the sample outputs are the shapes the
wrappers in tools/ really print.
"""

import os
import sys
import unittest

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(BENCH, "tools"))

from speed import loading_times, order_for_round, parse  # noqa: E402
from speed_report import summarize, wait_text  # noqa: E402

WHISPERMAX = (
    "  50%\n"
    "Loaded parakeet-tdt-0.6b-v2 in 0.7s\n"
    "warm.wav\t7.5s audio\t0.171s to transcribe\tspeech=6.9s\n"
    "  → But your power is so superior.\n"
    "note.wav\t10.6s audio\t0.106s to transcribe\tspeech=9.8s\n"
    "  → Create a new page for the sprint retrospective.\n"
    "quiet.wav\t5.0s audio\t0.003s to transcribe\tspeech=0.0s\n"
    "  → \n"
)

APPLE = (
    "note.wav\t10.6s audio\tsetup 0.12s\tfinal text 0.35s after audio ended\n"
    "  → Create a new page.\n"
)

HEX = (
    "Hex 3.9.1  model parakeet_unified_en  language en  clean-up on\n"
    "Loaded parakeet_unified_en in 0.68s\n"
    "Loaded clean-up model in 1.30s\n"
    "note.wav\t10.58s audio\t0.094s to transcribe\tspeech 0.088s + clean-up 0.006s\n"
    "  raw → um send me the report by three pm\n"
    "  → Send me the report by 3 pm.\n"
)


class ParseTest(unittest.TestCase):
    def test_reads_time_length_and_word_count(self):
        rows = parse(WHISPERMAX, r"([0-9.]+)s to transcribe")
        self.assertEqual([row["file"] for row in rows], ["warm.wav", "note.wav", "quiet.wav"])
        self.assertEqual(rows[1], {"file": "note.wav", "audio_seconds": 10.6, "seconds": 0.106, "words": 8})

    def test_a_recording_without_text_has_no_words(self):
        self.assertEqual(parse(WHISPERMAX, r"([0-9.]+)s to transcribe")[2]["words"], 0)

    def test_apple_speech_line(self):
        rows = parse(APPLE, r"final text ([0-9.]+)s after audio ended")
        self.assertEqual((rows[0]["seconds"], rows[0]["words"]), (0.35, 4))

    def test_the_raw_line_of_a_clean_up_is_not_the_text(self):
        rows = parse(HEX, r"([0-9.]+)s to transcribe")
        self.assertEqual((rows[0]["seconds"], rows[0]["words"]), (0.094, 7))

    def test_loading_times(self):
        self.assertEqual(loading_times(HEX), [["parakeet_unified_en", 0.68], ["clean-up model", 1.3]])
        self.assertEqual(loading_times(WHISPERMAX), [["parakeet-tdt-0.6b-v2", 0.7]])


class OrderTest(unittest.TestCase):
    def test_every_app_goes_first_once(self):
        names = ["a", "b", "c"]
        self.assertEqual(order_for_round(names, 1), ["a", "b", "c"])
        self.assertEqual(order_for_round(names, 2), ["b", "c", "a"])
        self.assertEqual(order_for_round(names, 4), ["a", "b", "c"])
        self.assertEqual({order_for_round(names, number)[0] for number in (1, 2, 3)}, set(names))


class SummaryTest(unittest.TestCase):
    CONFIG = {"groups": {"10": ["x", "y"], "60": ["z"]},
              "engines": {"fast": {"app": "Fast", "model": "M", "as_shipped": True},
                          "half": {"app": "Half", "model": "M"}}}

    def rows(self):
        rows = [{"kind": "command", "engine": "fast", "round": 1, "load": 3.0, "loaded": [["M", 0.5]]},
                {"kind": "command", "engine": "fast", "round": 2, "load": 9.0, "loaded": [["M", 0.7]]}]
        for number, scale in ((1, 1.0), (2, 3.0), (3, 2.0)):
            for clip, audio, seconds in (("x", 10.0, 0.1), ("y", 12.0, 0.2), ("z", 60.0, 0.6)):
                rows.append({"engine": "fast", "round": number, "clip": clip, "audio_seconds": audio,
                             "seconds": seconds * scale, "words": 9})
        # An app that returned no text for one recording has no complete set and is left out.
        rows.append({"engine": "half", "round": 1, "clip": "x", "audio_seconds": 10.0, "seconds": 0.1, "words": 9})
        rows.append({"engine": "half", "round": 1, "clip": "y", "audio_seconds": 12.0, "seconds": 0.0, "words": 0})
        rows.append({"engine": "half", "round": 1, "clip": "z", "audio_seconds": 60.0, "seconds": 0.6, "words": 9})
        return rows

    def test_fastest_and_middle_per_group(self):
        summary = summarize(self.rows(), self.CONFIG)
        self.assertEqual(list(summary), ["fast"])
        fast = summary["fast"]
        self.assertEqual(fast["rounds"], 3)
        self.assertAlmostEqual(fast["groups"]["10"]["best"], 0.15)
        self.assertAlmostEqual(fast["groups"]["10"]["median"], 0.30)
        self.assertAlmostEqual(fast["groups"]["10"]["audio_seconds"], 11.0)
        self.assertAlmostEqual(fast["groups"]["60"]["best"], 0.6)
        self.assertAlmostEqual(fast["times_real_time"], 82.0 / 1.8)
        self.assertEqual(fast["loading"], {"M": 0.6})
        self.assertEqual(fast["load"], [3.0, 9.0])

    def test_waiting_times_read_naturally(self):
        self.assertEqual(wait_text(0.1064), "106 ms")
        self.assertEqual(wait_text(0.9996), "1.00 s")
        self.assertEqual(wait_text(3.2), "3.20 s")


if __name__ == "__main__":
    unittest.main()
