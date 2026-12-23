#!/bin/bash
# Says every dictation in three computer voices (straight to files, nothing is played), has WhisperMax
# write each one down, and checks the text. Usage: run.sh PATH/TO/WhisperMax
set -e; cd "$(dirname "$0")"; mkdir -p out; cp cases.json out/
swiftc -O voices.swift -o out/voices; swiftc -O speak.swift -o out/speak
( cd out; ./voices > voices.tsv; python3 ../speak.py 3; ./speak
  "$1" --transcribe wav/*.wav --clean-up --raw 2>/dev/null > typed.txt )
python3 judge.py out/typed.txt
