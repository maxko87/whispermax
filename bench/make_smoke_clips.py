#!/usr/bin/env python3
"""Makes the five tiny test clips in clips/smoke/, their manifest, and the fake engines' answers.

These clips only exist to try the tools from end to end without real recordings or a real
speech engine. Run it again any time; it overwrites its own files.

macOS only. `say -o file` writes computer speech to a file and plays nothing; `afconvert`
turns that into the 16 kHz mono WAV that speech engines expect. The voice is whatever this
Mac's system voice is, so the clips differ a little from Mac to Mac. That does not matter
here: the fake engines never listen to them.
"""

import json
import os
import subprocess
import wave

from manifest import BENCH

FOLDER = os.path.join(BENCH, "clips", "smoke")

# id, what is said (the reference), tags, the answer of the engine "fake", the answer of "fake-noisy".
# The comments give the mistakes that should be counted once both texts are cleaned.
CLIPS = [
    ("smoke-01", "The quick brown fox jumps over the lazy dog.", ["plain"],
     "the quick brown fox jumped over the lazy dog",                    # 1 wrong word
     "The quick brown fox jumps over the lazy dog."),                   # none
    ("smoke-02", "Send me the report by 3 PM.", ["numbers"],
     "Send me the report by three p.m.",                                # none: only written differently
     "Send me a report by 3 PM."),                                      # 1 wrong word
    ("smoke-03", "I don't think we'll need 1,000 dollars.", ["numbers", "contractions"],
     "Um, I do not think we need a thousand dollars.",                  # 1 missing word ("will")
     "I don't think we'll need $2,000."),                               # 1 wrong word (the number)
    ("smoke-04", "Testing dictation on a short sentence.", ["plain"],
     "Testing dictation on on a short sentence.",                       # 1 extra word
     "Testing on a short sentence."),                                   # 1 missing word
    ("smoke-05", "The second meeting starts at 9:30 on May 21st.", ["numbers"],
     "the second meeting starts at nine thirty on May twenty first",    # none: only written differently
     "The 2nd meeting started at 9:30 on May 21."),                     # 2 wrong words
]
# The references clean up to 9 + 7 + 9 + 6 + 9 = 40 words, so the report should show
# fake: 3 mistakes = 7.5%, and fake-noisy: 5 mistakes = 12.5%.


def main():
    for answers in ("fake", "fake-noisy"):
        os.makedirs(os.path.join(FOLDER, answers), exist_ok=True)
    lines = []
    for clip_id, text, tags, fake, noisy in CLIPS:
        aiff = os.path.join(FOLDER, clip_id + ".aiff")
        wav = os.path.join(FOLDER, clip_id + ".wav")
        subprocess.run(["say", "-o", aiff, text], check=True)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff, wav], check=True)
        os.remove(aiff)
        with wave.open(wav) as sound:
            seconds = round(sound.getnframes() / sound.getframerate(), 2)
        lines.append(json.dumps({"id": clip_id, "audio": f"clips/smoke/{clip_id}.wav", "text": text,
                                 "language": "en", "tags": tags, "seconds": seconds}))
        for folder, answer in (("fake", fake), ("fake-noisy", noisy)):
            with open(os.path.join(FOLDER, folder, clip_id + ".txt"), "w", encoding="utf-8") as out:
                out.write(answer + "\n")
        print(f"{clip_id}.wav  {seconds:.2f}s  {os.path.getsize(wav) / 1000:.0f} kB")
    with open(os.path.join(FOLDER, "manifest.jsonl"), "w", encoding="utf-8") as out:
        out.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
