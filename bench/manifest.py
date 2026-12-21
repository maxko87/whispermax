"""Reads the list of clips (the manifest) and other files that hold one JSON object per line.

A manifest line looks like this:

  {"id": "note-01", "audio": "clips/note-01.wav", "text": "What was said.", "language": "en",
   "tags": ["quiet room"], "seconds": 4.2}

  id        a short name, different for every clip
  audio     the recording, as a path that starts at the bench/ folder
  text      the reference: exactly what was said, written the way you would want it typed
  language  a language code such as "en" or "ru"; it decides how the text is cleaned for scoring
  tags      any labels you want results split by; may be an empty list
  seconds   how long the recording is
"""

import json
import os

BENCH = os.path.dirname(os.path.abspath(__file__))                 # the bench/ folder
DEFAULT_MANIFEST = os.path.join(BENCH, "clips", "manifest.jsonl")

FIELDS = {"id": str, "audio": str, "text": str, "language": str, "tags": list, "seconds": (int, float)}


def read_jsonl(path):
    """Returns the objects in a file with one JSON object per line. Blank lines are skipped."""
    rows = []
    with open(path, encoding="utf-8") as lines:
        for number, line in enumerate(lines, 1):
            if line.strip():
                try:
                    rows.append(json.loads(line))
                except ValueError as problem:
                    raise ValueError(f"{path}, line {number}: not valid JSON ({problem})")
    return rows


def load_manifest(path):
    """Returns the clips in a manifest, after checking every clip has all six fields."""
    clips = read_jsonl(path)
    seen = set()
    for number, clip in enumerate(clips, 1):
        for field, kind in FIELDS.items():
            if not isinstance(clip.get(field), kind):
                raise ValueError(f"{path}, clip {number}: \"{field}\" is missing or of the wrong kind")
        if clip["id"] in seen:
            raise ValueError(f"{path}: the id \"{clip['id']}\" is used twice")
        seen.add(clip["id"])
    return clips
