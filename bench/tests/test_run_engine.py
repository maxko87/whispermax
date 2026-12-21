"""Checks that the patterns in engines.json pull the right text out of WhisperMax's output.

The sample outputs below were written from the print statements in Sources/WhisperMax/CLI.swift,
not captured from a real run, so no speech model is needed to run these checks.
"""

import json
import os
import sys
import unittest

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BENCH)

from run_engine import extract_seconds, extract_transcript, fill

WHISPER_OUTPUT = (
    "Loaded openai_whisper-large-v3-v20240930_turbo_632MB in 2.3s (encoder ane, decoder ane)\n"
    "clip.wav\t3.2s audio\t0.45s to transcribe\tspeech=2.9s\n"
    "  mel 12ms, encode 80ms x1, decode loop 200ms (20 tokens, 10.0ms/token)\n"
    "  → Send me the report by 3 PM.\n")
PARAKEET_OUTPUT = (
    "Loaded parakeet-tdt-0.6b-v2 in 1.1s\n"
    "clip.wav\t3.2s audio\t0.08s to transcribe (0.07-0.09)\tspeech=2.9s\n"      # as printed with --runs 3
    "  → Send me the report by 3 PM.\n")
APPLE_OUTPUT = (
    "clip.wav\t3.2s audio\tsetup 0.20s\tfinal text 0.31s after audio ended\n"
    "  → Send me the report by 3 PM.\n")
NOTHING_HEARD = "Loaded parakeet-tdt-0.6b-v2 in 1.1s\nclip.wav\t1.0s audio\t0.05s to transcribe\tspeech=0.0s\n  → \n"


class WhisperMaxPatterns(unittest.TestCase):
    def setUp(self):
        with open(os.path.join(BENCH, "engines.json"), encoding="utf-8") as file:
            self.engines = json.load(file)

    def check(self, engine, printed, text, seconds):
        self.assertEqual(extract_transcript(self.engines[engine]["transcript_regex"], printed), text)
        self.assertEqual(extract_seconds(self.engines[engine]["seconds_regex"], printed), seconds)

    def test_whisper(self):
        self.check("whispermax-whisper-turbo", WHISPER_OUTPUT, "Send me the report by 3 PM.", 0.45)

    def test_parakeet(self):
        self.check("whispermax-parakeet-v2", PARAKEET_OUTPUT, "Send me the report by 3 PM.", 0.08)

    def test_apple_speech(self):
        self.check("whispermax-apple-speech", APPLE_OUTPUT, "Send me the report by 3 PM.", 0.31)

    def test_nothing_heard_is_an_empty_transcript_not_a_failure(self):
        self.check("whispermax-parakeet-v2", NOTHING_HEARD, "", 0.05)

    def test_output_without_the_arrow_line_is_a_failure(self):
        pattern = self.engines["whispermax-parakeet-v2"]["transcript_regex"]
        self.assertIsNone(extract_transcript(pattern, "needs macOS 26\n"))

    def test_every_entry_has_a_command_with_the_audio_placeholder(self):
        for name, engine in self.engines.items():
            self.assertIn("{audio}", engine["command"], name)


class Helpers(unittest.TestCase):
    def test_without_a_pattern_everything_printed_is_the_transcript(self):
        self.assertEqual(extract_transcript(None, "  hello\nworld \n"), "hello world")

    def test_several_matches_are_joined(self):
        printed = "[00:00 --> 00:02] first part\nnoise\n[00:02 --> 00:04] second part\n"
        self.assertEqual(extract_transcript(r"^\[.*?\] (.*)$", printed), "first part second part")

    def test_missing_time_is_none(self):
        self.assertIsNone(extract_seconds("([0-9.]+)s to transcribe", "no time here"))

    def test_placeholders_are_quoted_for_the_shell(self):
        clip = {"id": "my clip", "audio": "clips/my clip.wav", "language": "en"}
        command = fill("tool --lang {language} {audio} # {id}", clip)
        self.assertEqual(command, "tool --lang en '" + os.path.join(BENCH, "clips/my clip.wav") + "' # 'my clip'")


if __name__ == "__main__":
    unittest.main()
