#!/usr/bin/env python3
"""Turns the JSON that Handy's file mode prints into the lines the benchmark patterns read.

  /Applications/Handy.app/Contents/MacOS/handy --transcribe-file clip.wav --model ID --json | python3 tools/handy_cli_json.py

Handy (0.10.3) prints one JSON object with these keys: model, requested_device, bound_backend,
audio_secs, load_ms, transcribe_ms (a list, one time per --repeat), best_ms, rtf, text.
Its times are in milliseconds and run_engine.py reads seconds, and its text is written with
JSON escapes, so a pattern cannot read either directly. This prints, in the same shape as
tools/handy_worker.py and WhisperMax:

  Loaded parakeet-unified-en-0.6b in 1.23s (metal)
  2.50s audio<TAB>0.087s to transcribe
    → The text.

"to transcribe" is the middle value of transcribe_ms: Handy's own stopwatch around the
transcription, model loading not included.
"""

import json
import statistics
import sys


def main():
    printed = sys.stdin.read()
    try:
        answer = json.loads(printed)
        seconds = statistics.median(answer["transcribe_ms"]) / 1000
        text = " ".join(answer["text"].split())
        print(f"Loaded {answer['model']} in {answer['load_ms'] / 1000:.2f}s ({answer.get('bound_backend')})")
        print(f"{answer['audio_secs']:.2f}s audio\t{seconds:.3f}s to transcribe")
        print(f"  → {text}")
    except (ValueError, KeyError, TypeError, statistics.StatisticsError) as problem:
        sys.exit(f"Handy did not print the JSON expected from --transcribe-file --json ({problem}). It printed: {printed[:300]!r}")


if __name__ == "__main__":
    main()
