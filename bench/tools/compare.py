#!/usr/bin/env python3
"""Compares every finished engine in a results folder on the same clips.

    python3 tools/compare.py [--language en] [--baseline whispermax-parakeet-v3]
                             [--source dictation] [--skip-empty ENGINE] [--results-dir results/v1]

report.py prints one row per engine with its own confidence interval. Two engines whose
intervals overlap can still differ for real, because both were run on the same clips. This
script answers that question: it keeps only the clips every listed engine finished, then

  - prints each engine's word error rate with a 95% interval and its rate per clip source,
  - and the difference to the baseline engine in percentage points, with a 95% interval from
    redrawing the same clips for both engines together (a paired bootstrap, 2000 draws). An
    interval that does not include zero is marked "better" or "worse"; otherwise the two
    cannot be told apart on this clip set.

--source keeps one clip source (dictation, librispeech, fleurs, earnings22, edacc).
--skip-empty ENGINE leaves out the clips for which that engine returned no text at all, for
example to score an app that treats very quiet recordings as silence on the clips it did
transcribe. Engines that did not finish every clip of the language are listed and left out.
"""

import argparse
import json
import os
import random
import sys

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BENCH)
from normalize import normalize  # noqa: E402
from wer import score_clip  # noqa: E402

SOURCES = ["dictation", "librispeech", "fleurs", "earnings22", "edacc"]


def source_of(clip):
    for source in SOURCES:
        if source in clip["tags"] or source in clip["source"].lower() or source in clip["id"]:
            return source
    return "other"


def read_answers(path):
    good = {}
    with open(path, encoding="utf-8") as file:
        for line in file:
            answer = json.loads(line)
            if not answer.get("error"):
                good[answer["clip"]] = answer
    return good


def main():
    parser = argparse.ArgumentParser(description="Paired comparison of all finished engines on the same clips.")
    parser.add_argument("--language", default="en")
    parser.add_argument("--baseline", default="whispermax-parakeet-v3")
    parser.add_argument("--source", choices=SOURCES, help="only clips from this source")
    parser.add_argument("--skip-empty", metavar="ENGINE", help="leave out clips for which this engine wrote nothing")
    parser.add_argument("--results-dir", default=os.path.join(BENCH, "results", "v1"))
    parser.add_argument("--manifest", default=os.path.join(BENCH, "clips", "manifest.jsonl"))
    parser.add_argument("--draws", type=int, default=2000)
    parser.add_argument("--json", metavar="FILE", help="also write the numbers to this file")
    args = parser.parse_args()

    skip = set()
    if args.skip_empty:
        answers = read_answers(os.path.join(args.results_dir, args.skip_empty + ".jsonl"))
        skip = {clip for clip, answer in answers.items() if not answer["hypothesis"].strip()}
    clips = {}
    with open(args.manifest, encoding="utf-8") as file:
        for line in file:
            clip = json.loads(line)
            if clip["language"] != args.language or clip["id"] in skip:
                continue
            if args.source and source_of(clip) != args.source:
                continue
            clips[clip["id"]] = clip
    ids = sorted(clips)

    engines, partial = {}, []
    for name in sorted(os.listdir(args.results_dir)):
        if not name.endswith(".jsonl"):
            continue
        good = {clip: answer for clip, answer in read_answers(os.path.join(args.results_dir, name)).items()
                if clip in clips}
        if len(good) == len(ids):
            engines[name[:-6]] = good
        elif good:
            partial.append(f"{name[:-6]} ({len(good)}/{len(ids)})")
    if not engines:
        sys.exit("No engine finished every clip.")

    scores = {engine: {clip: score_clip(normalize(clips[clip]["text"], args.language),
                                        normalize(good[clip]["hypothesis"], args.language)) for clip in ids}
              for engine, good in engines.items()}

    def wer(engine, subset):
        errors = sum(scores[engine][clip]["word_errors"] for clip in subset)
        words = sum(scores[engine][clip]["ref_words"] for clip in subset)
        return 100.0 * errors / words if words else float("nan")

    def interval(values):
        values = sorted(values)
        return values[int(0.025 * len(values))], values[int(0.975 * len(values)) - 1]

    rng = random.Random(2026)
    draws = [[rng.choice(ids) for _ in ids] for _ in range(args.draws)]
    by_source = {source: [clip for clip in ids if source_of(clips[clip]) == source] for source in SOURCES}
    by_source = {source: subset for source, subset in by_source.items() if subset}
    words = sum(scores[next(iter(scores))][clip]["ref_words"] for clip in ids)
    print(f"{args.language}: {len(ids)} clips, {words} reference words, {len(engines)} engines; baseline {args.baseline}"
          + (f"; without the {len(skip)} clips {args.skip_empty} left empty" if args.skip_empty else ""))
    if partial:
        print("not complete, left out:", ", ".join(partial))
    print(f"{'engine':38s} {'WER':>6s} {'95% interval':>13s} " + " ".join(f"{s[:10]:>10s}" for s in by_source)
          + f"  {'difference to baseline, points':>30s}")
    summary = {"language": args.language, "clips": len(ids), "reference_words": words, "baseline": args.baseline,
               "clips_per_source": {source: len(subset) for source, subset in by_source.items()}, "engines": {}}
    for engine in sorted(engines, key=lambda e: wer(e, ids)):
        low, high = interval([wer(engine, draw) for draw in draws])
        summary["engines"][engine] = {"wer": wer(engine, ids), "interval": [low, high],
                                      "by_source": {source: wer(engine, subset) for source, subset in by_source.items()}}
        row = (f"{engine:38s} {wer(engine, ids):5.1f}% {low:5.1f}-{high:4.1f}% "
               + " ".join(f"{wer(engine, subset):9.1f}%" for subset in by_source.values()))
        if args.baseline in engines and engine != args.baseline:
            low, high = interval([wer(engine, draw) - wer(args.baseline, draw) for draw in draws])
            verdict = "better" if high < 0 else "worse" if low > 0 else "no clear difference"
            row += f"  {wer(engine, ids) - wer(args.baseline, ids):+5.1f} ({low:+.1f} to {high:+.1f}) {verdict}"
            summary["engines"][engine].update(difference=wer(engine, ids) - wer(args.baseline, ids),
                                              difference_interval=[low, high], verdict=verdict)
        print(row)
    print("clips per source:", ", ".join(f"{source} {len(subset)}" for source, subset in by_source.items()))
    if args.json:
        with open(args.json, "w", encoding="utf-8") as file:
            json.dump(summary, file, indent=1)
            file.write("\n")


if __name__ == "__main__":
    main()
