#!/usr/bin/env python3
"""Works out typical waits from Wispr Flow's own history on this Mac.

Wispr Flow saves its end-to-end latency with every dictation. This reads three columns of that
history (the latency, the length of the dictation and when it was), never the text or the audio, and
writes only medians per dictation length and how many dictations they cover to
results/summary/wispr-flow-history.json. The history is opened read-only.

    python3 tools/flow_history.py --until 2026-12-21
"""

import argparse
import datetime
import json
import os
import sqlite3
import statistics
import sys
import urllib.parse

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HISTORY = "~/Library/Application Support/Wispr Flow/flow.sqlite"

# Dictations counted for each length of the benchmark, in seconds: from the first number up to the second.
SPANS = {"5": (4, 7), "10": (8, 15), "20": (15, 25), "30": (25, 40), "60": (45, 75)}


def medians(rows):
    """rows: [(latency in ms, length in seconds)]. Returns {length: {"median": seconds, "dictations": n}}."""
    groups = {}
    for group, (low, high) in SPANS.items():
        waits = [latency / 1000 for latency, length in rows if low <= length < high]
        if waits:
            groups[group] = {"median": round(statistics.median(waits), 4), "dictations": len(waits)}
    return groups


def summarize(recent, everything):
    groups = medians(recent)
    if set(groups) != set(SPANS):
        sys.exit("Not enough dictations: some lengths have none.")
    return {
        "groups": groups,
        "dictations": sum(entry["dictations"] for entry in groups.values()),
        # Every length counts the same, as in the average of the timed recordings.
        "average": round(statistics.mean(entry["median"] for entry in groups.values()), 4),
        "whole_history_ten_seconds": medians(everything)["10"]["median"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--history", default=HISTORY)
    parser.add_argument("--until", default=datetime.date.today().isoformat(), help="first day (UTC) left out")
    parser.add_argument("--days", type=int, default=30)
    args = parser.parse_args()
    until = datetime.date.fromisoformat(args.until)
    since = until - datetime.timedelta(days=args.days)
    path = urllib.parse.quote(os.path.expanduser(args.history))
    history = sqlite3.connect(f"file:{path}?mode=ro&immutable=1", uri=True)
    query = ("select e2eLatency, duration from History where e2eLatency > 0 and duration > 0 "
             "and status in ('formatted', 'raw_transcript') and timestamp < ? and timestamp >= ?")
    recent = history.execute(query, (until.isoformat(), since.isoformat())).fetchall()
    everything = history.execute(query, (until.isoformat(), "")).fetchall()
    result = {"note": "Medians from Wispr Flow's own history on the test Mac, written by tools/flow_history.py. "
                      "Everyday dictations, not the benchmark's recordings. Seconds.",
              "since": since.isoformat(), "until": until.isoformat(), "spans": SPANS}
    result.update(summarize(recent, everything))
    out = os.path.join(BENCH, "results", "summary", "wispr-flow-history.json")
    with open(out, "w", encoding="utf-8") as handle:
        json.dump(result, handle, indent=1)
        handle.write("\n")
    print(json.dumps(result, indent=1))


if __name__ == "__main__":
    main()
