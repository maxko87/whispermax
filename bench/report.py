#!/usr/bin/env python3
"""Turns the saved answers of every engine into one comparison table.

  python3 report.py [--manifest FILE] [--results-dir DIR] [--engines a,b] [--language CODE]
                    [--common] [--by-tag] [--json FILE]

It reads DIR/<engine>.jsonl (written by run_engine.py) and the manifest, cleans the reference
and each answer with normalize.py, and prints a Markdown table with one row per engine:

  clips      clips scored / clips in the manifest
  WER        word error rate over all scored clips: all word mistakes / all reference words
  95% CI     the range that likely holds the true WER (see wer.py); wide with few clips
  CER        character error rate, counted the same way
  median s   the middle processing time per clip
  p90 s      the time nine clips in ten stay under
  RTF        real-time factor: all processing seconds / all audio seconds (0.1 = ten times
             faster than the speech itself)
  timed by   "engine" when every clip has a time the engine reported about itself, otherwise
             "stopwatch": the time of the whole command, which can include loading the model.
             Only compare speed between rows that are timed the same way.

Clips that failed or were never run are not scored; they are listed under the table. With
--common only clips that every listed engine finished are scored, which is the fair way to
compare engines once some of them have gaps.

--by-tag adds one table per tag. --json FILE also writes all the numbers (including the split
by tag) to a file a web page can load. --language keeps only clips in that language.
"""

import argparse
import datetime
import glob
import json
import os
import sys

import wer
from manifest import BENCH, DEFAULT_MANIFEST, load_manifest, read_jsonl
from normalize import normalize

COLUMNS = ["engine", "clips", "WER", "95% CI", "CER", "median s", "p90 s", "RTF", "timed by"]


def good_answer(answers, clip_id):
    """The engine's saved line for a clip, or None if the clip failed or was never run."""
    line = answers.get(clip_id)
    return line if line and not line.get("error") else None


def score_engine(answers, clips):
    """Scores every clip the engine answered. Returns one dictionary per clip."""
    rows = []
    for clip in clips:
        line = good_answer(answers, clip["id"])
        if line:
            row = wer.score_clip(normalize(clip["text"], clip["language"]),
                                 normalize(line["hypothesis"], clip["language"]))
            row.update(clip=clip["id"], tags=clip["tags"], audio_seconds=clip["seconds"],
                       seconds=line["seconds"], engine_seconds=line.get("engine_seconds"))
            rows.append(row)
    return rows


def summarize(rows, samples, seed):
    """Boils the per-clip scores of one engine down to the numbers in one table row."""
    by_engine = bool(rows) and all(row["engine_seconds"] is not None for row in rows)
    times = [row["engine_seconds"] if by_engine else row["seconds"] for row in rows]
    audio = sum(row["audio_seconds"] for row in rows)
    interval = wer.bootstrap_ci(rows, "word", samples, seed)
    return {
        "clips": len(rows),
        "ref_words": sum(row["ref_words"] for row in rows),
        "substitutions": sum(row["substitutions"] for row in rows),
        "deletions": sum(row["deletions"] for row in rows),
        "insertions": sum(row["insertions"] for row in rows),
        "wer": wer.corpus_rate(rows, "word") if rows else None,
        "wer_ci": list(interval) if interval else None,
        "cer": wer.corpus_rate(rows, "char") if rows else None,
        "median_seconds": wer.percentile(times, 0.5),
        "p90_seconds": wer.percentile(times, 0.9),
        "rtf": sum(times) / audio if audio else None,
        "timed_by": "engine" if by_engine else "stopwatch",
    }


def ranked(summaries):
    """Engine names with the lowest WER first; engines without a score go last."""
    return sorted(summaries, key=lambda name: (summaries[name]["wer"] is None, summaries[name]["wer"] or 0, name))


def table(summaries, total):
    """Markdown table for {engine name: summary}, best WER first. `total` is the clip count."""
    def percent(value):
        return "-" if value is None else f"{100 * value:.1f}%"

    def number(value, digits):
        return "-" if value is None else f"{value:.{digits}f}"

    lines = ["| " + " | ".join(COLUMNS) + " |", "|" + " --- |" * len(COLUMNS)]
    for name in ranked(summaries):
        s = summaries[name]
        interval = "-" if not s["wer_ci"] else f"{100 * s['wer_ci'][0]:.1f}-{100 * s['wer_ci'][1]:.1f}%"
        cells = [name, f"{s['clips']}/{total}", percent(s["wer"]), interval, percent(s["cer"]),
                 number(s["median_seconds"], 2), number(s["p90_seconds"], 2), number(s["rtf"], 3), s["timed_by"]]
        lines.append("| " + " | ".join(cells) + " |")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="Print a comparison table from saved engine results.")
    parser.add_argument("--manifest", default=DEFAULT_MANIFEST, help="clip list (default: clips/manifest.jsonl)")
    parser.add_argument("--results-dir", default=os.path.join(BENCH, "results"), help="folder with <engine>.jsonl files")
    parser.add_argument("--engines", help="only these engines, separated by commas (default: all in the folder)")
    parser.add_argument("--language", help="only clips in this language, for example en")
    parser.add_argument("--common", action="store_true", help="only score clips that every engine finished")
    parser.add_argument("--by-tag", action="store_true", help="add one table per tag")
    parser.add_argument("--json", metavar="FILE", help="also write the numbers to this file")
    parser.add_argument("--samples", type=int, default=wer.SAMPLES, help="redraws for the confidence interval")
    parser.add_argument("--seed", type=int, default=wer.SEED, help="start of the random draws")
    args = parser.parse_args()

    clips = load_manifest(args.manifest)
    if args.language:
        clips = [clip for clip in clips if clip["language"] == args.language]

    # {engine name: {clip id: newest saved line}}
    answers = {}
    for path in sorted(glob.glob(os.path.join(args.results_dir, "*.jsonl"))):
        answers[os.path.basename(path)[:-len(".jsonl")]] = {line["clip"]: line for line in read_jsonl(path)}
    if args.engines:
        missing = [name for name in args.engines.split(",") if name not in answers]
        if missing:
            sys.exit(f"No results for: {', '.join(missing)}")
        answers = {name: answers[name] for name in args.engines.split(",")}
    if not answers:
        sys.exit(f"No results files in {args.results_dir}. Run run_engine.py first.")
    if args.common:
        clips = [clip for clip in clips if all(good_answer(a, clip["id"]) for a in answers.values())]

    scores = {name: score_engine(a, clips) for name, a in answers.items()}
    overall = {name: summarize(rows, args.samples, args.seed) for name, rows in scores.items()}
    print(table(overall, len(clips)))

    # Say which clips were left out, so a gap is never mistaken for a good score.
    for name, a in answers.items():
        failed = [c["id"] for c in clips if a.get(c["id"], {}).get("error")]
        not_run = [c["id"] for c in clips if c["id"] not in a]
        if failed or not_run:
            print(f"\n{name}: {len(failed)} failed ({', '.join(failed) or 'none'}), {len(not_run)} not run.")

    tags = sorted({tag for clip in clips for tag in clip["tags"]})
    by_tag = {}                                  # {tag: {engine name: summary}}
    if args.by_tag or args.json:
        for tag in tags:
            by_tag[tag] = {name: summarize([row for row in rows if tag in row["tags"]], args.samples, args.seed)
                           for name, rows in scores.items()}
    if args.by_tag:
        for tag in tags:
            print(f"\n### Tag: {tag}\n")
            print(table(by_tag[tag], sum(tag in clip["tags"] for clip in clips)))

    if args.json:
        data = {
            "generated": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
            "manifest": os.path.relpath(os.path.abspath(args.manifest), BENCH),
            "clips": len(clips),
            "confidence": {"level": 0.95, "samples": args.samples, "seed": args.seed},
            "engines": [dict({"engine": name}, **overall[name], by_tag={tag: by_tag[tag][name] for tag in tags})
                        for name in ranked(overall)],
        }
        with open(args.json, "w", encoding="utf-8") as out:
            json.dump(data, out, ensure_ascii=False, indent=2)
            out.write("\n")


if __name__ == "__main__":
    main()
