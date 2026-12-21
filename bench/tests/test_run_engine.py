"""Checks that the patterns in engines.json pull the right text out of WhisperMax's output,
and that several clips can share one command (--batch).

The sample outputs below are what the release build really printed for the test clips on
2026-12-21 (macOS 26.7, M1 Max), copied character for character, so no speech model is needed
to run these checks. The batch checks use a small stand-in tool that prints lines of the same shape.
"""

import contextlib
import io
import json
import os
import shlex
import subprocess
import sys
import tempfile
import unittest

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BENCH)

from run_engine import extract_seconds, extract_transcript, fill, fill_batch, run_batch, run_command, split_batch

# Parakeet prints progress lines while loading, and macOS adds a complaint of its own in the
# middle of them, without a line break after it. None of that may end up in the transcript.
PARAKEET_LOADING = (
    "  50%\n"
    "E5RT encountered an STL exception. msg = Failed to PropagateInputTensorShapes: std::runtime_error "
    "during type inference for ios17.slice_by_index: zero shape error.  50%\n"
    "  50%\n"
    "  50%\n")
PARAKEET_OUTPUT = (
    PARAKEET_LOADING +
    "Loaded parakeet-tdt-0.6b-v2 in 0.8s\n"
    "smoke-02.wav\t2.0s audio\t0.18s to transcribe\tspeech=1.6s\n"
    "  → Send me the report by 3 p.m.\n")
WHISPER_OUTPUT = (
    "Loaded openai_whisper-large-v3-v20240930_turbo_632MB in 5.7s (encoder ane, decoder ane)\n"
    "smoke-02.wav\t2.0s audio\t1.12s to transcribe\tspeech=1.6s\n"
    "  mel 3ms, encode 700ms x1, decode loop 1119ms (14 tokens, 79.9ms/token)\n"
    "  → Send me the report by 3 p.m.\n")
APPLE_OUTPUT = (
    "smoke-02.wav\t2.0s audio\tsetup 0.11s\tfinal text 0.15s after audio ended\n"
    "  → Send me the report by 3 p.m.\n")
# Two seconds of silence: the arrow line is there, with nothing after it.
NOTHING_HEARD = (
    PARAKEET_LOADING +
    "Loaded parakeet-tdt-0.6b-v2 in 0.8s\n"
    "silence.wav\t2.0s audio\t0.10s to transcribe\tspeech=0.0s\n"
    "  → \n")

# Several recordings in one command: the same lines once per recording, after one "Loaded" line.
PARAKEET_BATCH = (
    PARAKEET_LOADING +
    "Loaded parakeet-tdt-0.6b-v2 in 0.5s\n"
    "smoke-01.wav\t2.5s audio\t0.09s to transcribe\tspeech=1.8s\n"
    "  → The quick brown fox jumps over the lazy dog.\n"
    "smoke-02.wav\t2.0s audio\t0.10s to transcribe\tspeech=1.6s\n"
    "  → Send me the report by 3 p.m.\n"
    "smoke-03.wav\t2.2s audio\t0.09s to transcribe\tspeech=1.9s\n"
    "  → I don't think we'll need $1,000.\n")
PARAKEET_BATCH_RUNS_3 = (                                               # with --runs 3 in the command
    PARAKEET_LOADING +
    "Loaded parakeet-tdt-0.6b-v2 in 0.3s\n"
    "smoke-01.wav\t2.5s audio\t0.10s to transcribe (0.09-0.12)\tspeech=1.8s\n"
    "  → The quick brown fox jumps over the lazy dog.\n"
    "smoke-02.wav\t2.0s audio\t0.11s to transcribe (0.09-0.12)\tspeech=1.6s\n"
    "  → Send me the report by 3 p.m.\n")
WHISPER_BATCH = (
    "Loaded openai_whisper-large-v3-v20240930_turbo_632MB in 3.1s (encoder ane, decoder ane)\n"
    "smoke-01.wav\t2.5s audio\t1.00s to transcribe\tspeech=1.8s\n"
    "  mel 3ms, encode 722ms x1, decode loop 999ms (14 tokens, 71.4ms/token)\n"
    "  → The quick brown fox jumps over the lazy dog.\n"
    "smoke-02.wav\t2.0s audio\t1.00s to transcribe\tspeech=1.6s\n"
    "  mel 3ms, encode 703ms x1, decode loop 998ms (14 tokens, 71.3ms/token)\n"
    "  → Send me the report by 3 p.m.\n"
    "smoke-03.wav\t2.2s audio\t1.03s to transcribe\tspeech=1.9s\n"
    "  mel 2ms, encode 695ms x1, decode loop 1033ms (16 tokens, 64.6ms/token)\n"
    "  → I don't think we'll need $1,000.\n")
APPLE_BATCH = (
    "smoke-01.wav\t2.5s audio\tsetup 0.07s\tfinal text 0.17s after audio ended\n"
    "  → The quick brown fox jumps over the lazy dog.\n"
    "smoke-02.wav\t2.0s audio\tsetup 0.06s\tfinal text 0.08s after audio ended\n"
    "  → Send me the report by 3 p.m.\n")
# The second of three recordings could not be read: the command stops there with exit code 1.
PARAKEET_BATCH_STOPPED = (
    PARAKEET_LOADING +
    "Loaded parakeet-tdt-0.6b-v2 in 0.4s\n"
    "smoke-01.wav\t2.5s audio\t0.10s to transcribe\tspeech=1.8s\n"
    "  → The quick brown fox jumps over the lazy dog.\n")

SMOKE_TEXTS = ["The quick brown fox jumps over the lazy dog.", "Send me the report by 3 p.m.",
               "I don't think we'll need $1,000."]


def smoke_clips(count):
    return [{"id": f"smoke-0{n}", "audio": f"clips/smoke/smoke-0{n}.wav", "language": "en", "seconds": 2.0}
            for n in range(1, count + 1)]


class WhisperMaxPatterns(unittest.TestCase):
    def setUp(self):
        with open(os.path.join(BENCH, "engines.json"), encoding="utf-8") as file:
            self.engines = json.load(file)

    def check(self, engine, printed, text, seconds):
        self.assertEqual(extract_transcript(self.engines[engine]["transcript_regex"], printed), text)
        self.assertEqual(extract_seconds(self.engines[engine]["seconds_regex"], printed), seconds)

    def check_batch(self, engine, printed, texts, seconds):
        """Cuts a batch output into pieces and reads each piece like the output of one clip."""
        pieces = split_batch(self.engines[engine]["batch_start"], printed, smoke_clips(len(texts)))
        for piece, text, time in zip(pieces, texts, seconds):
            self.check(engine, piece, text, time)

    def test_whisper(self):
        self.check("whispermax-whisper-turbo", WHISPER_OUTPUT, "Send me the report by 3 p.m.", 1.12)

    def test_parakeet(self):
        self.check("whispermax-parakeet-v2", PARAKEET_OUTPUT, "Send me the report by 3 p.m.", 0.18)

    def test_apple_speech(self):
        self.check("whispermax-apple-speech", APPLE_OUTPUT, "Send me the report by 3 p.m.", 0.15)

    def test_nothing_heard_is_an_empty_transcript_not_a_failure(self):
        self.check("whispermax-parakeet-v2", NOTHING_HEARD, "", 0.10)

    def test_output_without_the_arrow_line_is_a_failure(self):
        pattern = self.engines["whispermax-parakeet-v2"]["transcript_regex"]
        self.assertIsNone(extract_transcript(pattern, "needs macOS 26\n"))
        self.assertIsNone(extract_transcript(pattern, PARAKEET_LOADING + "Loaded parakeet-tdt-0.6b-v2 in 0.4s\n"))

    def test_every_entry_has_a_command_with_the_audio_placeholder(self):
        for name, engine in self.engines.items():
            self.assertIn("{audio}", engine["command"], name)

    def test_every_entry_has_batch_settings_that_match_its_command(self):
        for name, engine in self.engines.items():
            self.assertEqual(engine["batch_command"], engine["command"].replace("{audio}", "{audios}"), name)
            self.assertIn("{name}", engine["batch_start"], name)

    def test_parakeet_batch(self):
        self.check_batch("whispermax-parakeet-v2", PARAKEET_BATCH, SMOKE_TEXTS, [0.09, 0.10, 0.09])

    def test_parakeet_batch_with_runs_reads_the_median_not_the_range(self):
        self.check_batch("whispermax-parakeet-v2", PARAKEET_BATCH_RUNS_3, SMOKE_TEXTS[:2], [0.10, 0.11])

    def test_whisper_batch(self):
        self.check_batch("whispermax-whisper-turbo", WHISPER_BATCH, SMOKE_TEXTS, [1.00, 1.00, 1.03])

    def test_apple_speech_batch(self):
        self.check_batch("whispermax-apple-speech", APPLE_BATCH, SMOKE_TEXTS[:2], [0.17, 0.08])

    def test_batch_that_stopped_early_gives_no_piece_for_the_clips_it_did_not_reach(self):
        pieces = split_batch(self.engines["whispermax-parakeet-v2"]["batch_start"], PARAKEET_BATCH_STOPPED, smoke_clips(3))
        self.assertEqual(extract_transcript(self.engines["whispermax-parakeet-v2"]["transcript_regex"], pieces[0]),
                         SMOKE_TEXTS[0])
        self.assertEqual(pieces[1:], [None, None])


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

    def test_batch_placeholder_lists_every_recording_quoted(self):
        clips = [{"audio": "clips/a.wav"}, {"audio": "clips/my clip.wav"}]
        self.assertEqual(fill_batch("tool {audios} --fast", clips),
                         "tool " + os.path.join(BENCH, "clips/a.wav") + " '" + os.path.join(BENCH, "clips/my clip.wav") + "' --fast")

    def test_a_command_stopped_for_taking_too_long_still_gives_what_it_had_printed(self):
        printed, seconds, problem = run_command("echo first; sleep 30", 1)
        self.assertEqual((printed, problem), ("first\n", "no answer within 1 seconds"))

    def test_pieces_follow_the_order_of_the_clips_even_when_two_files_share_a_name(self):
        clips = [{"audio": "one/note.wav"}, {"audio": "two/note.wav"}]
        printed = "note.wav\t1.0s audio\n  → first\nnote.wav\t1.0s audio\n  → second\n"
        self.assertEqual(split_batch(r"^{name}\t", printed, clips),
                         ["note.wav\t1.0s audio\n  → first\n", "note.wav\t1.0s audio\n  → second\n"])

    def test_a_file_name_inside_a_transcript_does_not_start_a_piece(self):
        clips = [{"audio": "a.wav"}, {"audio": "b.wav"}]
        printed = "a.wav\t1.0s audio\n  → please open b.wav\tnow\nb.wav\t1.0s audio\n  → second\n"
        self.assertEqual(split_batch(r"^{name}\t", printed, clips)[1], "b.wav\t1.0s audio\n  → second\n")


# A stand-in for a speech tool that takes several recordings: it prints the kind of lines
# WhisperMax prints, notes every time it is started, and stops with an error at a recording
# whose name starts with "broken", the way WhisperMax stops at a file it cannot read.
FAKE_TOOL = r'''
import os, sys
sys.stdout.reconfigure(encoding="utf-8")
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "started.txt"), "a") as log:
    log.write(" ".join(os.path.basename(path) for path in sys.argv[1:]) + "\n")
print("Loaded fake-model in 0.1s")
for path in sys.argv[1:]:
    name = os.path.basename(path)
    if name.startswith("broken"):
        sys.exit("error: cannot read " + name)
    print(name + "\t1.0s audio\t0.05s to transcribe\tspeech=0.9s")
    print("  \u2192 Text of " + name[:-4] + ".")
'''


class Batch(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        tool = os.path.join(self.folder, "tool.py")
        with open(tool, "w", encoding="utf-8") as file:
            file.write(FAKE_TOOL)
        start = shlex.quote(sys.executable) + " " + shlex.quote(tool)
        self.engine = {"command": start + " {audio}", "batch_command": start + " {audios}",
                       "batch_start": r"^{name}\t[0-9.]+s audio\t",
                       "transcript_regex": r"^\s*→ ?(.*)$", "seconds_regex": "([0-9.]+)s to transcribe"}

    def clips(self, *names, missing=()):
        clips = []
        for name in names:
            path = os.path.join(self.folder, name + ".wav")
            if name not in missing:
                open(path, "w").close()
            clips.append({"id": name, "audio": path, "text": "", "language": "en", "tags": [], "seconds": 1.0})
        return clips

    def started(self):
        """What the tool was given each time it was started, one entry per start."""
        with open(os.path.join(self.folder, "started.txt"), encoding="utf-8") as log:
            return log.read().splitlines()

    def test_all_clips_share_one_command(self):
        lines = run_batch("fake", self.engine, self.clips("a", "b", "c"), 30)
        self.assertEqual([line["clip"] for line in lines], ["a", "b", "c"])
        self.assertEqual([line["hypothesis"] for line in lines], ["Text of a.", "Text of b.", "Text of c."])
        self.assertEqual([line["engine_seconds"] for line in lines], [0.05, 0.05, 0.05])
        self.assertEqual([line["batch"] for line in lines], [3, 3, 3])
        self.assertEqual(len({line["seconds"] for line in lines}), 1)       # an even share of the stopwatch
        self.assertEqual(self.started(), ["a.wav b.wav c.wav"])

    def test_when_the_command_stops_early_the_remaining_clips_are_run_on_their_own(self):
        with contextlib.redirect_stderr(io.StringIO()):     # the tool's error text is shown on screen; not here
            lines = run_batch("fake", self.engine, self.clips("a", "b", "broken", "d"), 30)
        self.assertEqual([line["hypothesis"] for line in lines], ["Text of a.", "Text of b.", None, "Text of d."])
        self.assertEqual(lines[2]["error"], "exit code 1")
        self.assertEqual(lines[0]["batch"], 1)                              # the only one kept from the batch
        self.assertNotIn("batch", lines[1])                                 # last before the stop: run again
        self.assertNotIn("batch", lines[3])
        self.assertEqual(self.started(), ["a.wav b.wav broken.wav d.wav", "b.wav", "broken.wav", "d.wav"])

    def test_a_missing_recording_is_not_given_to_the_command(self):
        lines = run_batch("fake", self.engine, self.clips("a", "gone", "c", missing=("gone",)), 30)
        self.assertEqual([line.get("error") for line in lines], [None, "recording not found", None])
        self.assertEqual([line["hypothesis"] for line in lines], ["Text of a.", None, "Text of c."])
        self.assertEqual(self.started(), ["a.wav c.wav"])

    def test_batch_option_groups_the_clips_and_saves_one_line_each(self):
        clips = self.clips("a", "b", "c")
        with open(os.path.join(self.folder, "manifest.jsonl"), "w", encoding="utf-8") as file:
            file.write("".join(json.dumps(clip) + "\n" for clip in clips))
        with open(os.path.join(self.folder, "engines.json"), "w", encoding="utf-8") as file:
            json.dump({"fake": self.engine}, file)
        results = os.path.join(self.folder, "results")
        subprocess.run([sys.executable, os.path.join(BENCH, "run_engine.py"), "fake", "--batch", "2",
                        "--engines", os.path.join(self.folder, "engines.json"),
                        "--manifest", os.path.join(self.folder, "manifest.jsonl"), "--results-dir", results],
                       check=True, stdout=subprocess.DEVNULL)
        with open(os.path.join(results, "fake.jsonl"), encoding="utf-8") as file:
            saved = [json.loads(line) for line in file]
        self.assertEqual([(line["clip"], line["hypothesis"], line["batch"]) for line in saved],
                         [("a", "Text of a.", 2), ("b", "Text of b.", 2), ("c", "Text of c.", 1)])
        self.assertEqual(self.started(), ["a.wav b.wav", "c.wav"])


if __name__ == "__main__":
    unittest.main()
