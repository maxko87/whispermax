#!/usr/bin/env python3
"""Checks the real clip set (clips/manifest.jsonl) and prints a summary per source.

    python3 tools/check_clips.py

Checked for every clip: the manifest line passes manifest.py, the audio file exists and is
16 kHz mono 16-bit WAV, its length matches "seconds", the reference is not empty, and the
fields source, license and original_id are there. Also: no WAV lies in a clip folder without
being listed. Exits with an error if anything is wrong.

"words" in the summary are reference words after the scorer's clean-up (normalize.py), which
is the number the word error rate is divided by.
"""

import os
import sys
import wave

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BENCH)

from manifest import DEFAULT_MANIFEST, load_manifest      # noqa: E402
from normalize import normalize                           # noqa: E402


def table(title, groups):
    print(f"\n| {title} | clips | minutes | words |")
    print("| --- | --- | --- | --- |")
    for name, clips in groups:
        minutes = sum(clip["seconds"] for clip in clips) / 60
        words = sum(len(normalize(clip["text"], clip["language"]).split()) for clip in clips)
        print(f"| {name} | {len(clips)} | {minutes:.1f} | {words} |")


def main():
    clips = load_manifest(DEFAULT_MANIFEST)
    problems, listed = [], set()
    for clip in clips:
        path = os.path.join(BENCH, clip["audio"])
        listed.add(os.path.normpath(path))
        for field in ("source", "license", "original_id"):
            if not isinstance(clip.get(field), str) or not clip[field]:
                problems.append(f"{clip['id']}: \"{field}\" is missing")
        if not clip["text"].strip():
            problems.append(f"{clip['id']}: empty reference")
        if not all(isinstance(tag, str) for tag in clip["tags"]):
            problems.append(f"{clip['id']}: a tag is not text")
        if not os.path.exists(path):
            problems.append(f"{clip['id']}: no audio file at {clip['audio']}")
            continue
        with wave.open(path) as sound:
            shape = (sound.getframerate(), sound.getnchannels(), sound.getsampwidth())
            seconds = sound.getnframes() / sound.getframerate()
        if shape != (16000, 1, 2):
            problems.append(f"{clip['id']}: audio is {shape[0]} Hz, {shape[1]} channel(s), {shape[2] * 8} bit")
        if abs(seconds - clip["seconds"]) > 0.01:
            problems.append(f"{clip['id']}: audio is {seconds:.2f} s, the manifest says {clip['seconds']}")

    folders = {os.path.dirname(path) for path in listed}
    for folder in sorted(folders):
        if os.path.isdir(folder):
            for name in sorted(os.listdir(folder)):
                if name.endswith(".wav") and os.path.normpath(os.path.join(folder, name)) not in listed:
                    problems.append(f"{os.path.relpath(os.path.join(folder, name), BENCH)}: not in the manifest")

    def grouped(key):
        names = []
        for clip in clips:
            for name in key(clip):
                if name not in names:
                    names.append(name)
        return [(name, [clip for clip in clips if name in key(clip)]) for name in names]

    table("source", grouped(lambda clip: [clip["source"]]) + [("all", clips)])
    table("language", grouped(lambda clip: [clip["language"]]))
    table("tag", grouped(lambda clip: clip["tags"]))

    print()
    if problems:
        print(f"{len(problems)} problem(s):")
        for problem in problems:
            print("  " + problem)
        sys.exit(1)
    print(f"All {len(clips)} clips are fine: every audio file is there, 16 kHz mono 16-bit, and as long as the manifest says.")


if __name__ == "__main__":
    main()
