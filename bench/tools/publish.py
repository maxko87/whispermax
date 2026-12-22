#!/usr/bin/env python3
"""Writes the published results from the measured numbers: the page on whispermax.app, the
Markdown write-up for GitHub and the chart pictures it shows.

    python3 tools/publish.py

It measures nothing. It reads

    speed.json, results/speed-v2/runs.jsonl    the timed run (tools/speed.py)
    results/summary/accuracy-en*.json          word error rates (tools/compare.py --json)
    apps.json                                  versions, sizes and licenses of the six apps

and writes

    ../docs/benchmark.html                     the page at https://whispermax.app/benchmark
    ../docs/benchmark.css, ../docs/benchmark.js  its styles and bar tooltips, shared with the home page
    ../docs/index.html                         only the part between the two "benchmark:" comments
    ../README.md                               only the part between the two "benchmark:" comments
    RESULTS.md                                 the same results as text and tables
    charts/*.svg                               the bar charts in RESULTS.md and the README,
                                               one for light and one for dark backgrounds
    results/summary/speed.json                 the speed numbers behind all of the above

Run it again after a new speed run; nothing in the outputs is typed by hand except the
sentences in this file.
"""

import datetime
import html
import json
import os
import sys

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(BENCH, "tools"))

from speed_report import read_rows, summarize, wait_text as wait  # noqa: E402

REPO = "https://github.com/maxko87/whispermax"
SITE = "https://whispermax.app/micdrop"
NAME = "MicDrop Bench"
ASK = "Which Mac dictation app is the best?"
HOW = "Seven apps, ranked on speed and accuracy."
GROUP_NAMES = {"5": "5 seconds", "10": "10 seconds", "20": "20 seconds", "30": "30 seconds", "60": "1 minute"}
GROUP_SHORT = {"5": "5 s", "10": "10 s", "20": "20 s", "30": "30 s", "60": "1 min"}
GROUP_HYPHEN = {"5": "5-second", "10": "10-second", "20": "20-second", "30": "30-second", "60": "1-minute"}

# The summary table shows three dictation lengths. Every length that was timed
# is in the full table further down the page, and "Average" in the summary covers all of them.
HEADLINE = ["10", "20", "60"]
RACE = "10"  # the length the main chart shows; the only one with a figure for every app

# How long a human eye blink takes, the yardstick in the main chart, in milliseconds.
BLINK = (100, 400)
BLINK_SOURCE = "https://bionumbers.hms.harvard.edu/bionumber.aspx?id=100706"

WORDS = {1: "one", 2: "two", 3: "three", 4: "four", 5: "five", 6: "six", 7: "seven"}


def read_json(*parts):
    with open(os.path.join(BENCH, *parts), encoding="utf-8") as handle:
        return json.load(handle)


def megabytes(value):
    return f"{value:.1f} MB" if value < 10 else f"{value:,.0f} MB"


def long_date(iso):
    day = datetime.date.fromisoformat(iso)
    return f"{day.strftime('%B')} {day.day}, {day.year}"


def gather():
    """Everything the outputs need, in one dictionary."""
    config = read_json("speed.json")
    facts = read_json("apps.json")
    speed = summarize(read_rows(os.path.join(BENCH, "results", "speed-v2", "runs.jsonl")), config)
    accuracy = read_json("results", "summary", "accuracy-en.json")
    accuracy_heard = read_json("results", "summary", "accuracy-en-openwhispr-clips.json")
    apps = []
    for app in facts["apps"]:
        if app["speed"] not in speed:
            sys.exit(f"No complete speed numbers for {app['speed']} yet.")
        apps.append(dict(app, timing=speed[app["speed"]], words_wrong=accuracy["engines"][app["accuracy"]]))
    lengths = {}
    for group, clips in config["groups"].items():
        seconds = [speed[apps[0]["speed"]]["clips"][clip]["audio_seconds"] for clip in clips]
        lengths[group] = (min(seconds), max(seconds))
    return {"config": config, "facts": facts, "speed": speed, "accuracy": accuracy,
            "accuracy_heard": accuracy_heard, "apps": apps, "lengths": lengths,
            "published": read_json("published.json"),
            "history": read_json("results", "summary", "wispr-flow-history.json"),
            "rounds": min(app["timing"]["rounds"] for app in apps)}


# ---------------------------------------------------------------- pictures for GitHub

THEMES = {
    "light": {"text": "#16152b", "muted": "#5d5b75", "ours": "#4b3ce0", "free": "#b4b2c5", "paid": "#b4b2c5",
              "blink": "#e6e4f0", "axis": "#d6d3e4"},
    "dark": {"text": "#e6edf3", "muted": "#9198a1", "ours": "#8f85f7", "free": "#5d5b78", "paid": "#5d5b78",
             "blink": "#2b3038", "axis": "#30363d"},
}


# Follows our own number in the charts.
OURS = "  \u2190 our app"


def svg_bars(rows, theme):
    """A horizontal bar chart. rows: [(name, detail, value, label, kind)], drawn in the order given."""
    colors = THEMES[theme]
    width, left, right, row_height, bar_height = 760, 214, 96, 44, 18
    longest = max(value for _, _, value, _, _ in rows)
    room = width - left - right
    height = row_height * len(rows) + 8
    font = "-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif"
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}" '
           f'font-family="{font}" role="img">',
           f'<line x1="{left}" y1="2" x2="{left}" y2="{height - 6}" stroke="{colors["axis"]}" stroke-width="1"/>']
    for index, (name, detail, value, label, kind) in enumerate(rows):
        middle = 4 + row_height * index + row_height / 2
        length = max(2.0, room * value / longest)
        top = middle - bar_height / 2
        fill = colors[kind]
        weight = "700" if kind == "ours" else "600"
        out.append(f'<text x="{left - 12}" y="{middle - 2:.1f}" text-anchor="end" font-size="14" font-weight="{weight}" '
                   f'fill="{colors["text"]}">{html.escape(name)}</text>')
        out.append(f'<text x="{left - 12}" y="{middle + 13:.1f}" text-anchor="end" font-size="11" '
                   f'fill="{colors["muted"]}">{html.escape(detail)}</text>')
        # Square at the baseline, rounded at the end that carries the value.
        radius = min(4.0, length)
        out.append(f'<path d="M{left} {top:.1f} h{length - radius:.1f} a{radius} {radius} 0 0 1 {radius} {radius} '
                   f'v{bar_height - 2 * radius:.1f} a{radius} {radius} 0 0 1 -{radius} {radius} h-{length - radius:.1f} z" '
                   f'fill="{fill}"/>')
        out.append(f'<text x="{left + length + 8:.1f}" y="{middle + 5:.1f}" font-size="14" font-weight="{weight}" '
                   f'fill="{colors["text"]}">{html.escape(label)}{OURS if kind == "ours" else ""}</text>')
    out.append("</svg>")
    return "\n".join(out) + "\n"


def race_rows(data):
    """The main chart: [(name, detail, milliseconds, label, kind, tooltip)], shortest wait first, with a
    blink between them as the yardstick. kind is ours, free, paid or blink. A star marks the two paid
    apps, whose numbers the footnote explains."""
    rows = []
    for app in data["apps"]:
        timing = app["timing"]["groups"][RACE]
        rows.append((app["name"], "free", timing["median"] * 1000, wait(timing["median"]), "ours" if app.get("ours") else "free",
                     f"Version {app['version']}, {app['model']}, on the Mac. Middle of {app['timing']['rounds']} rounds; "
                     f"the fastest took {wait(timing['best'])}."))
    for app in data["published"]["paid"]:
        if app.get("history"):
            entry = data["history"]["groups"][RACE]
            value, tip = entry["median"], f"In the cloud. The median of {entry['dictations']} of our own dictations on the same Mac."
        else:
            value, tip = app["ten_seconds_value"], "In the cloud. The number on its website."
        rows.append((app["name"], app["price"], value * 1000, wait(value) + "*", "paid", tip))
    rows.append(("One blink", "of an eye", BLINK[1], f"{BLINK[0]} to {BLINK[1]} ms", "blink",
                 "A human eye blink takes 100 to 400 milliseconds."))
    return sorted(rows, key=lambda row: row[2])


def write_charts(data):
    """The picture RESULTS.md and the README show, for light and dark backgrounds."""
    folder = os.path.join(BENCH, "charts")
    os.makedirs(folder, exist_ok=True)
    wanted = set()
    for theme in THEMES:
        wanted.add(f"micdrop-{theme}.svg")
        write(os.path.join(folder, f"micdrop-{theme}.svg"), svg_bars([row[:5] for row in race_rows(data)], theme))
    for old in os.listdir(folder):
        if old.endswith(".svg") and old not in wanted:
            os.remove(os.path.join(folder, old))


# ---------------------------------------------------------------- shared sentences

def sentences(data):
    """The findings, worked out from the numbers so that they cannot drift from the tables."""
    apps = data["apps"]
    ours = next(app for app in apps if app.get("ours"))
    others = [app for app in apps if not app.get("ours")]

    def best(app, group):
        return app["timing"]["groups"][group]["median"]

    ten = sorted(apps, key=lambda app: best(app, "10"))
    slowest_ten = ten[-1]
    minute = sorted(apps, key=lambda app: best(app, "60"))
    # Say plainly at which lengths WhisperMax is not the fastest.
    ordinals = {2: "second", 3: "third", 4: "fourth", 5: "fifth", 6: "last"}
    words = WORDS
    lost = []
    for group in data["config"]["groups"]:
        ranked = sorted(apps, key=lambda app: best(app, group))
        if ranked[0] is not ours:
            place = ranked.index(ours) + 1
            lost.append(f"at {GROUP_NAMES[group]} it is {'last' if place == len(apps) else ordinals[place]} of {words.get(len(apps), len(apps))} "
                        f"({wait(best(ours, group))}, against {wait(best(ranked[0], group))} for {ranked[0]['name']})")
    if lost:
        behind = "WhisperMax is not the fastest at every length: " + "; ".join(lost) + "."
    else:
        behind = "WhisperMax is the fastest at every length tested."

    def lead(group):
        ranked = sorted(apps, key=lambda app: best(app, group))
        if ranked[0] is ours:
            return (f"After a {GROUP_HYPHEN[group]} dictation, WhisperMax has the text ready in {wait(best(ours, group))}; "
                    f"the other {words.get(len(others), len(others))} take {wait(best(ranked[1], group))} to "
                    f"{wait(best(ranked[-1], group))}.")
        return (f"After a {GROUP_HYPHEN[group]} dictation, the apps have the text ready in {wait(best(ranked[0], group))} "
                f"to {wait(best(ranked[-1], group))}; WhisperMax takes {wait(best(ours, group))}.")

    found = {
        "lead": lead("20"),
        "close": (f"Short dictations are close: after 10 seconds all {words.get(len(apps), len(apps))} apps have the text ready in "
                  f"{wait(best(ten[0], '10'))} to {wait(best(slowest_ten, '10'))}, a gap of "
                  f"{(best(slowest_ten, '10') - best(ten[0], '10')) * 1000:.0f} ms, less than a blink."),
        "minute": (f"The apps spread out on long dictations. After a minute of speech the wait runs from "
                   f"{wait(best(minute[0], '60'))} ({minute[0]['name']}) to {wait(best(minute[-1], '60'))} "
                   f"({minute[-1]['name']}). " + behind),
    }
    return found


def takeaways(data):
    """The three findings shown as headlines, one per thing measured: [(measure, big text, headline, sentence)]."""
    apps = data["apps"]
    ours = next(app for app in apps if app.get("ours"))

    def at(app, group):
        return app["timing"]["groups"][group]["median"]

    def wrong(app):
        return app["words_wrong"]["by_source"]["dictation"]

    flow = data["history"]["groups"][RACE]["median"]
    if at(ours, RACE) > min(at(app, RACE) for app in apps) or flow <= max(at(app, RACE) for app in apps):
        sys.exit("WhisperMax is no longer the fastest, or Wispr Flow no longer the slowest: rewrite the finding about speed.")
    groups = list(data["config"]["groups"])
    ranks = {group: sorted(apps, key=lambda app: at(app, group)).index(ours) + 1 for group in groups}
    won = [group for group in groups if ranks[group] == 1]
    won_text = ("every length we timed" if len(won) == len(groups)
                else f"{WORDS[len(won)]} of the {WORDS[len(groups)]} lengths we timed")
    count = WORDS.get(len(apps), len(apps))
    price = next(app["price"] for app in data["published"]["paid"] if app.get("history"))
    total = scores(data)
    order = sorted(total, key=lambda name: -total[name][2])
    if order[0] != ours["name"]:
        sys.exit("WhisperMax no longer has the best score: rewrite the findings.")
    paid = [app["name"] for app in data["published"]["paid"]]
    paid_scores = " and ".join(f"{name} {total[name][2]:.0f}" for name in sorted(paid, key=lambda name: -total[name][2]))
    return [
        ("Score", f"{total[ours['name']][2]:.0f}", "out of 100: WhisperMax comes first",
         f"Half speed, half accuracy. {order[1]} is next with {total[order[1]][2]:.0f}. The paid apps: {paid_scores}."),
        ("Speed", f"{flow / at(ours, RACE):.0f}x", f"faster than the {price} app",
         f"WhisperMax has your text ready in {wait(at(ours, RACE))}, Wispr Flow in {wait(flow)} in our own daily use. WhisperMax is the "
         f"fastest free app at {won_text}."),
        ("Accuracy", f"{wrong(ours):.1f}%", "of words wrong with WhisperMax",
         f"The {count} free apps here are close, at {min(wrong(app) for app in apps):.1f}% to {max(wrong(app) for app in apps):.1f}%."),
    ]


def verdict(data):
    """The result in one line."""
    total = scores(data)
    first = max(total, key=lambda name: total[name][2])
    return f"{first} has the best score, {total[first][2]:.0f} out of 100."


def scores(data):
    """{app name: (speed, accuracy, score)}, each out of 100. The score is the average of the other two.

    The best app at something gets 100 for it, and one that needs twice as long, or gets twice as many
    words wrong, gets 50. Speed is the average wait; a paid app with a published figure for ten seconds
    only is compared at that length. The paid apps' accuracy is put on our scale through the one
    published test that has them and WhisperMax's speech model (the anchor in published.json)."""
    apps = data["apps"]
    published = data.get("published", {})

    def wrong(app):
        return app["words_wrong"]["by_source"]["dictation"]

    ours = next(app for app in apps if app.get("ours"))
    average = min(app["timing"]["average"] for app in apps)
    ten = min(app["timing"]["groups"][RACE]["median"] for app in apps)
    speed = {app["name"]: average / app["timing"]["average"] for app in apps}
    errors = {app["name"]: wrong(app) for app in apps}
    for app in published.get("paid", []):
        speed[app["name"]] = (average / data["history"]["average"] if app.get("history") else ten / app["ten_seconds_value"])
        errors[app["name"]] = wrong(ours) * app["same_test_wrong"] / float(published["anchor"]["wrong"].rstrip("%"))
    fastest, fewest = max(speed.values()), min(errors.values())
    result = {}
    for name in speed:
        quick, right = 100 * speed[name] / fastest, 100 * fewest / errors[name]
        result[name] = (quick, right, (quick + right) / 2)
    return result


def weight_limit(data):
    """The largest share of the score, in whole percent, that accuracy can have with WhisperMax still first."""
    ours = next(app["name"] for app in data["apps"] if app.get("ours"))
    parts = scores(data)

    def first(share):
        return max(parts, key=lambda name: (100 - share) * parts[name][0] + share * parts[name][1])

    return max(share for share in range(101) if first(share) == ours)


def score_points(data):
    """The paragraphs that explain the score."""
    published = data["published"]
    theirs = " and ".join(f"{app['name']} {app['same_test_wrong']}%" for app in published["paid"])
    return [
        "The score is the average of two numbers, speed and accuracy, each out of 100. The best app at something gets 100 for "
        "it. An app that takes twice as long, or gets twice as many words wrong, gets 50.",
        "Speed is the average latency. Superwhisper publishes a figure for about 10 seconds only, so it is compared at that "
        "length. Accuracy is the share of words wrong in the dictated messages. The paid apps are scored by how they did "
        f"against WhisperMax's speech model in Superwhisper's test: {theirs}, against {published['anchor']['wrong']}.",
        f"We make WhisperMax and picked the half-and-half split. WhisperMax stays first as long as accuracy counts for no more "
        f"than {weight_limit(data)}% of the score.",
    ]


def score_parts(data):
    """[(app name, is ours, speed, accuracy, score)], best score first."""
    ours = next(app["name"] for app in data["apps"] if app.get("ours"))
    return sorted(((name, name == ours) + parts for name, parts in scores(data).items()), key=lambda row: -row[4])


OVERALL = "Overall"
LATENCY = "Latency after a dictation of"
ACCURACY = "Accuracy"


def starred(app):
    """OpenWhispr's overall accuracy figure carries a note: it returned nothing for very quiet recordings."""
    return app["name"] == "OpenWhispr"


def scorecard(data):
    """The leaderboard: one row per app, the few numbers that matter, and which app is best at each.

    Returns (columns, rows). columns: [(group, title lines, plain title)]. rows: [(app, [(text, is best)])],
    best score first. The free apps only; ranking() adds the paid ones."""
    apps = data["apps"]
    total = scores(data)

    def percent(value):
        return f"{value:.1f}%"

    measures = [(OVERALL, ["Score"], "Score", lambda app: -total[app["name"]][2], lambda value: f"{-value:.0f}")]
    for group in HEADLINE:
        measures.append((LATENCY, [GROUP_SHORT[group]], f"{GROUP_SHORT[group]} latency",
                         lambda app, group=group: app["timing"]["groups"][group]["median"], wait))
    measures.append((LATENCY, ["Average"], "Average latency", lambda app: app["timing"]["average"], wait))
    measures.append((ACCURACY, ["Words wrong"], "Words wrong",
                     lambda app: app["words_wrong"]["by_source"]["dictation"], percent))
    ordered = sorted(apps, key=measures[0][3])
    # Lower is better in every column (the score counts as its negative). Best is judged on the number as printed, so that two apps
    # showing the same figure share it.
    winners = [show(min(read(app) for app in apps)) for _, _, _, read, show in measures]
    rows = [(app, [(show(read(app)), show(read(app)) == winner)
                   for (_, _, _, read, show), winner in zip(measures, winners)]) for app in ordered]
    return [(group, lines, title) for group, lines, title, _, _ in measures], rows


def paid_rows(data):
    """The paid apps of the leaderboard: [(app, [text per column])]. Accuracy is what
    the companies publish, and none is marked best. Latency comes from Wispr Flow's
    own history on the test Mac, or is a published figure for clips of about ten seconds."""
    columns, _ = scorecard(data)
    history = data.get("history", {})
    waits = {f"{GROUP_SHORT[group]} latency": entry["median"] for group, entry in history.get("groups", {}).items()}
    waits["Average latency"] = history.get("average")
    total = scores(data)
    rows = []
    for app in data.get("published", {}).get("paid", []):
        cells = []
        for _, _, title in columns:
            if title == "Score":
                cells.append(f"{total[app['name']][2]:.0f}*")
            elif title == "Words wrong":
                cells.append(app["wrong"] + "*")
            elif app.get("history") and title in waits:
                cells.append(wait(waits[title]) + "*")
            elif title == "10 s latency" and "ten_seconds_value" in app:
                cells.append(wait(app["ten_seconds_value"]) + "*")
            else:
                cells.append("\u2013")
        rows.append((app, cells))
    return rows


def ranking(data):
    """Every app of the leaderboard, best score first: [(app, [(text, is best)], is paid)]."""
    total = scores(data)
    rows = [(app, cells, False) for app, cells in scorecard(data)[1]]
    rows += [(app, [(text, False) for text in cells], True) for app, cells in paid_rows(data)]
    return sorted(rows, key=lambda row: -total[row[0]["name"]][2])


def paid_note(data):
    """What the star on the paid apps stands for. With the star."""
    return (f"* Speed: Wispr Flow from {data['history']['dictations']} of our own dictations on the same Mac, Superwhisper from its website "
            "(cloud model; its on-Mac model is faster).")


def paid_accuracy_note(data):
    """Where the paid apps' accuracy comes from, with WhisperMax's model in the same published test."""
    anchor = data["published"]["anchor"]
    return ("Words wrong: Wispr Flow is 2.7% in Wispr's test and 8.7% in Superwhisper's. Superwhisper is "
            f"{data['published']['paid'][1]['wrong']} in its own, where WhisperMax's speech model gets {anchor['wrong']}.")


def paid_points(data):
    """The paragraphs of the section on paid apps."""
    history = data["history"]
    last = datetime.date.fromisoformat(history["until"]) - datetime.timedelta(days=1)
    days = (datetime.date.fromisoformat(history["until"]) - datetime.date.fromisoformat(history["since"])).days
    groups = list(history["groups"])
    ours = [f"{wait(history['groups'][group]['median'])} for about {GROUP_NAMES[group]}" for group in groups]
    prices = " and ".join(f"{app['name']} {app['price_long']}" for app in data["published"]["paid"])
    return [
        "Their numbers come from two places: the waits Wispr Flow saved while we used it every day on the same Mac, and the "
        f"published tests linked below. Prices: {prices}; both also have a limited free plan.",
        f"Our own waits with Wispr Flow (median): {', '.join(ours[:-1])} and {ours[-1]}. These are {history['dictations']} real "
        f"dictations from the {days} days to {long_date(last.isoformat())}, not test recordings, and the wait is the one Wispr "
        "Flow records itself, with the trip to its servers and its clean-up of the text. Over our whole history since October "
        f"the figure for about 10 seconds was lower, {wait(history['whole_history_ten_seconds'])}.",
        "Each group below is one published test.",
        "In Superwhisper's test, both paid cloud services got fewer words wrong than Parakeet v2, the speech model "
        "WhisperMax uses: 6.6% and 8.7% against 10.4%. In return your audio goes to a server, and the wait includes the "
        "trip over the network. Superwhisper can also run Parakeet on the Mac, and is then about as fast as the free apps.",
        "The sources disagree about Wispr Flow. Its own 2.7% is for English with Canto-2, its newest speech model; the 8.7% is from before that model, on harder recordings. The 1.28 s was measured in late August 2026; Wispr Flow switched to a "
        "new speech model on September 3 and says it aims for under 0.7 s. The 0.63 s and our own waits fit that better.",
    ]


def score_note(data, best="highlighted"):
    """What the leaderboard's columns mean, in one line."""
    count = WORDS.get(len(data["apps"]), len(data["apps"]))
    return (f"Score: half speed, half accuracy, out of 100. In the other columns lower is better. The best of the {count} free apps "
            f"here is {best}. Words wrong is on {data['accuracy']['clips_per_source']['dictation']} dictated messages.")


def star_note(data):
    """Why OpenWhispr's overall accuracy figure carries a star. Without the leading star."""
    heard = data["accuracy_heard"]
    theirs = heard["engines"]["openwhispr-ribbon-1"]["wer"]
    ours = heard["engines"]["whispermax-parakeet-v2"]["wer"]
    level = (f"the same as WhisperMax on those recordings ({ours:.1f}%)" if f"{theirs:.1f}" == f"{ours:.1f}"
             else f"against {ours:.1f}% for WhisperMax on those recordings")
    return (f"OpenWhispr returned no text for ten very quiet recordings, which count as all words wrong. On the "
            f"{heard['clips']} recordings it did transcribe it gets {theirs:.1f}% wrong, {level}.")


def accuracy_note(data):
    """Which gaps to WhisperMax are larger than chance, from the paired comparison in the summary file."""
    others = [app for app in data["apps"] if not app.get("ours")]

    def listed(verdict):
        names = [app["name"] for app in others if app["words_wrong"].get("verdict") == verdict]
        return names, (names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]) if names else ""

    better, better_text = listed("better")
    worse, worse_text = listed("worse")
    level = [app["name"] for app in others if app["name"] not in better + worse]
    parts = []
    if level:
        level_text = level[0] if len(level) == 1 else ", ".join(level[:-1]) + " and " + level[-1]
        parts.append(f"{level_text} {'is' if len(level) == 1 else 'are'} within chance of WhisperMax")
    if better:
        parts.append(f"{better_text} {'is' if len(better) == 1 else 'are'} clearly more accurate")
    if worse:
        parts.append(f"{worse_text} {'is' if len(worse) == 1 else 'are'} clearly less accurate")
    return "On all recordings, " + "; ".join(parts) + "."


def group_spans(columns):
    """[[group title, how many columns it covers]] in column order."""
    spans = []
    for group, _, _ in columns:
        if spans and spans[-1][0] == group:
            spans[-1][1] += 1
        else:
            spans.append([group, 1])
    return spans


def score_github(data):
    """The summary table for GitHub. An HTML table, because Markdown tables cannot group columns under
    one heading; GitHub shows it without our styles, so the best numbers are in bold. It has no blank
    lines, which would end the HTML block."""
    columns, rows = scorecard(data)

    def whole(text):
        """Keeps a number and its unit on one line in GitHub's narrow tables."""
        return html.escape(text).replace(" ", "&nbsp;")

    lines = ["<table>", "<thead>",
             '<tr><th rowspan="2" align="left">App</th>'
             + "".join(f'<th colspan="{count}">{html.escape(group)}</th>' for group, count in group_spans(columns)) + "</tr>",
             "<tr>" + "".join(f'<th align="right">{whole(" ".join(lines))}</th>' for _, lines, _ in columns) + "</tr>",
             "</thead>", "<tbody>"]
    for app, cells, paid in ranking(data):
        name = f"<b>{html.escape(app['name'])}</b>" if app.get("ours") else html.escape(app["name"])
        values = "".join(f'<td align="right">{"<b>" + whole(text) + "</b>" if best else whole(text)}</td>'
                         for text, best in cells)
        if paid:
            first = f"{whole(app['name'])}&nbsp;({html.escape(app['price'])})<br><sub>{html.escape(app['version'])}, {html.escape(app['where'])}</sub>"
        else:
            first = f"{name}&nbsp;{html.escape(app['version'])}<br><sub>{html.escape(app['model'])}</sub>"
        lines.append(f"<tr><td>{first}</td>{values}</tr>")
    lines += ["</tbody>", "</table>"]
    return "\n".join(lines)


def accuracy_rows(data):
    """[(app name, model, words wrong %, dictation %, carries the star)], most accurate first."""
    rows = []
    for app in sorted(data["apps"], key=lambda app: app["words_wrong"]["wer"]):
        score = app["words_wrong"]
        rows.append((app["name"], app["model"], score["wer"], score["by_source"]["dictation"], starred(app)))
    return rows


def other_model_rows(data):
    """Speed and accuracy of the settings that are not an app's default: [(app, model, timing, words wrong or None)]."""
    defaults = {app["speed"] for app in data["apps"]}
    pairs = {"whispermax-parakeet-v3": "whispermax-parakeet-v3", "whispermax-whisper-turbo": "whispermax-whisper-turbo",
             "whispermax-apple-speech": "whispermax-apple-speech", "hex-whisper-turbo": "hex-whisper-turbo"}
    rows = []
    for name, timing in data["speed"].items():
        if name in defaults or timing["as_shipped"]:
            continue
        score = data["accuracy"]["engines"].get(pairs.get(name, ""))
        rows.append((timing["app"], timing["model"], timing, score))
    return sorted(rows, key=lambda row: row[2]["groups"]["10"]["median"])


def other_models_note(data):
    note = ("Whisper models are slower than Parakeet models in both apps that offer them. On our 20 Russian recordings "
            "Whisper Turbo got about 3% of words wrong and Parakeet v3 5.6%.")
    if "whispermax-apple-speech" in data["speed"]:
        note += (" Apple Speech, built into macOS, works while you talk, so little is left to do when you stop; "
                 "it was the least accurate option in the accuracy test.")
    return note


def method_points(data):
    """The method, as plain sentences shared by the page and RESULTS.md."""
    facts, rounds, lengths = data["facts"], data["rounds"], data["lengths"]
    spans = ", ".join(f"{low:.1f} to {high:.1f} s" for low, high in lengths.values())
    return [
        ("Machine", f"{facts['machine']}, {facts['system']}, on mains power, {long_date(facts['measured_on'])}. "
                    "One Mac only; a newer chip is faster for every app."),
        ("Apps", "The version of each app that Homebrew installed on December 21, 2026, which comes from the project's own download, "
                 "and WhisperMax's newest release. Each app runs the speech model it picks or recommends on first run, "
                 "with its default settings. Versions and models are in the tables."),
        ("Recordings", "Fifteen public recordings of English speech: three each of about 5, 10, 20 and 30 seconds and one "
                       f"minute ({spans}). The 10-second and longer ones are people dictating messages for apps such as "
                       "Slack, Notion and Mail, some whispered or with fan noise. All are 16 kHz mono files, the same "
                       "files for every app."),
        ("What the clock measures", "From handing an app a finished recording to getting its text back, with the speech "
                                    "model already loaded, as it is while a dictation app sits in the menu bar. Loading "
                                    "the model and the first, slower recognition after loading are left out for every app."),
        ("Rounds", f"{rounds} rounds. In each round every app gets all fifteen recordings, and the apps take turns in an "
                   "order that shifts by one place per round, so that whatever else the Mac is doing falls on all of "
                   f"them. The number shown for a recording is the middle (median) of its {rounds} times, and the three "
                   "recordings of a length are then averaged. Times barely moved between rounds; every single time "
                   "is in the raw data. The Whisper models got 5 rounds and Apple Speech one, because they take longer."),
        ("How each app was run", "Without its microphone, through the most direct route to its own speech engine: "
                                 "WhisperMax through its file mode; Hex through its windowless helper, "
                                 "including its default clean-up step; MacParakeet through the command-line tool inside the "
                                 "app; FluidVoice and OpenWhispr through the local interface of the running app. For those "
                                 "last two the time includes the app reading the audio file, which their interface does "
                                 "not report separately. macOS slows FluidVoice about thirty-fold once it has idled in "
                                 "the background for a minute (App Nap); that does not happen while an app records, so "
                                 "it was switched off for FluidVoice during the run."),
        ("Accuracy", f"Word error rate on {data['accuracy']['clips']} English recordings "
                     f"({data['accuracy']['reference_words']:,} words) from five public sets: dictated messages, read "
                     "books, read sentences, earnings calls and accented conversation. Text is normalized in the style of "
                     "OpenAI's Whisper evaluation, so punctuation and capital letters do not count. "
                     "Whether an app's gap to WhisperMax is larger than chance was checked with a paired bootstrap "
                     "over the recordings."),
    ]


def limits():
    return [
        "This is not the whole trip from key press to pasted text. Starting the microphone, catching the last syllable "
        "and typing into the front app are not timed, and they differ between apps. No app's microphone path was used.",
        "Start-up time, memory use and battery use are not measured.",
        "The recordings are transcribed one right after another, so every app's speech engine stays warm. In real use "
        "the chip idles between dictations and the first moments of the next one are slower, for every app.",
        "WhisperMax also transcribes at each pause while you are still talking, so after a long dictation there is less "
        "left to do when you stop. Other apps may do similar things. This benchmark gives every app the whole recording "
        "at once.",
        "Hex cuts recordings longer than 30 seconds into pieces, and in the accuracy run it lost parts of three long ones.",
        "OpenWhispr returned no text for the ten quietest accuracy recordings (it treats very quiet audio as silence), "
        "which is where its higher error rate comes from. A real microphone is louder than those recordings.",
        "This is a selection of dictation apps, not every one there is for the Mac.",
        "Fifteen recordings and one Mac. Differences of a few dozen milliseconds between apps are smaller than you can feel.",
    ]


# ---------------------------------------------------------------- the page

CSS = """/* Written by bench/tools/publish.py. Styles of MicDrop Bench: its page, its part of the home page and its pictures. */
.md-body { margin: 0; background: #fff; }
.md-stage { --md-ink: #f6f4ff; --md-soft: #a9a4c6; --md-ours: #9187ff; --md-free: #5a5677; background: radial-gradient(ellipse 60% 85% at 76% -12%, rgba(145,135,255,0.34), rgba(145,135,255,0) 70%), #100e1e; color: var(--md-ink); font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif; line-height: 1.5; }
.md-wrap { max-width: 860px; margin: 0 auto; padding: 24px 24px 56px; }
.md-top { display: flex; align-items: center; gap: 22px; font-size: 14.5px; font-weight: 600; }
.md-top a { white-space: nowrap; color: var(--md-ink); text-decoration: none; display: inline-flex; align-items: center; gap: 9px; }
.md-top a:first-child { margin-right: auto; }
.md-top img { width: 28px; height: 28px; }
.md-top .md-get { background: var(--md-ink); color: #100e1e; padding: 7px 14px; border-radius: 9px; }
.md-hero { position: relative; padding: 74px 0 34px; }
.md-hero h1 { font-size: 84px; font-weight: 800; letter-spacing: -0.045em; line-height: 0.95; margin: 0 0 20px; }
.md-hero h1 span { color: var(--md-ours); }
.md-ask { font-size: 23px; line-height: 1.4; letter-spacing: -0.01em; margin: 0; max-width: 560px; color: var(--md-ink); }
.md-ask span { color: var(--md-soft); }
.md-mic { position: absolute; right: 30px; bottom: 0; width: 176px; height: auto; transform-origin: 50% 60%; }
.md-race { margin: 0; padding: 22px 26px 20px; border-radius: 18px; background: rgba(255,255,255,0.055); box-shadow: inset 0 0 0 1px rgba(255,255,255,0.08); }
.md-race figcaption { display: flex; align-items: center; gap: 14px; margin: 0 0 14px; font-size: 16px; font-weight: 650; }
.md-row { display: grid; grid-template-columns: 168px 1fr; gap: 14px; align-items: center; outline-offset: 2px; border-radius: 6px; }
.md-name { display: flex; justify-content: flex-end; align-items: baseline; gap: 8px; font-size: 15.5px; font-weight: 600; white-space: nowrap; }
.md-name small { font-size: 12px; font-weight: 500; color: var(--md-soft); }
.md-track { display: flex; align-items: center; gap: 10px; padding: 7px 0; border-left: 1px solid rgba(255,255,255,0.18); min-width: 0; }
.md-bar { flex: none; height: 20px; width: calc(var(--w) * 1%); border-radius: 0 5px 5px 0; background: var(--md-free); }
.md-ms { font-size: 15px; font-weight: 650; white-space: nowrap; font-variant-numeric: tabular-nums; }
.md-row.md-ours { margin: 0 -12px 6px; padding: 5px 12px; border-radius: 12px; background: rgba(145,135,255,0.2); box-shadow: inset 0 0 0 1px rgba(145,135,255,0.5); }
.md-ours .md-bar { height: 26px; background: linear-gradient(to right, #7a6dff, #b3abff); }
.md-ours .md-name { align-items: center; }
.md-ours .md-name, .md-ours .md-ms { font-size: 18px; font-weight: 800; }
.md-ours .md-name img { width: 26px; height: 26px; }
.md-ours .md-track { border-left-color: transparent; }
.md-tag { margin-left: 8px; padding: 4px 10px; border-radius: 20px; background: #fff; color: #2a2190; font-size: 12.5px; font-weight: 700; }
.md-paid .md-name small { color: var(--md-ink); font-weight: 650; }
.md-blink .md-bar { height: 10px; background: linear-gradient(to right, rgba(255,255,255,0.4) 25%, rgba(255,255,255,0.09)); }
.md-blink .md-name, .md-blink .md-ms { font-weight: 500; color: var(--md-soft); }
.md-race .md-foot { font-size: 12.5px; line-height: 1.5; color: var(--md-soft); margin: 14px 0 0; }
.md-foot a { color: inherit; }
.md-main { max-width: 860px; padding-top: 56px; }
.md-finds { display: grid; grid-template-columns: repeat(3, 1fr); gap: 34px; margin: 0 0 58px; }
.md-finds h2 { font-size: 17px; font-weight: 650; line-height: 1.3; margin: 0 0 8px; }
.md-finds h2 small { display: block; font-size: 14px; font-weight: 600; color: var(--wm-muted); margin: 0 0 4px; }
.md-finds h2 b { display: block; font-size: 42px; font-weight: 800; letter-spacing: -0.04em; line-height: 1.1; color: var(--wm-accent); }
.md-finds p { font-size: 15px; color: var(--wm-muted); margin: 0; }
.md-main > h2, .md-fine h2 { font-size: 26px; font-weight: 750; letter-spacing: -0.02em; margin: 0 0 14px; }
.md-fine { margin-top: 58px; }
.md-fine > p { margin: 0 0 18px; max-width: 640px; }
.md-fine details { border-top: 1px solid var(--wm-line); }
.md-fine details:last-of-type { border-bottom: 1px solid var(--wm-line); }
.md-fine summary { cursor: pointer; font-weight: 600; padding: 15px 0; list-style: none; display: flex; justify-content: space-between; }
.md-fine summary::-webkit-details-marker { display: none; }
.md-fine summary::after { content: "+"; color: var(--wm-muted); font-weight: 400; font-size: 20px; line-height: 1.2; }
.md-fine details[open] summary::after { content: "−"; }
.md-fine details > div { padding: 2px 0 26px; }
.md-home { border-radius: 18px; margin: 18px 0 26px; }
.md-home .md-race { background: none; box-shadow: none; }
.md-home + .bm-table-wrap { margin-top: 0; }
.md-home .md-row { grid-template-columns: 170px 1fr; }
@keyframes md-grow { from { width: 0; } }
@keyframes md-show { from { opacity: 0; } to { opacity: 1; } }
@keyframes md-fall { 0% { transform: translateY(-420px) rotate(-74deg); } 62% { transform: translateY(0) rotate(5deg); } 76% { transform: translateY(-26px) rotate(-5deg); } 90% { transform: translateY(0) rotate(1.5deg); } 100% { transform: none; } }
.md-run .md-mic { animation: md-fall 0.62s cubic-bezier(0.5, 0, 0.75, 0.6) both; }
.md-run .md-bar { animation: md-grow calc(var(--t) * 5ms) linear 0.42s both; }
.md-run .md-ms { animation: md-show 0.12s linear calc(0.42s + var(--t) * 5ms) both; }
@media (prefers-reduced-motion: reduce) { .md-run .md-mic, .md-run .md-bar, .md-run .md-ms { animation: none; } }
.bm-caption { color: var(--wm-muted); font-size: 13.5px; margin: 0 0 14px; }
.bm-table-wrap { overflow-x: auto; margin: 0 0 12px; background: linear-gradient(to right, #fff 30%, rgba(255,255,255,0)) left center, linear-gradient(to left, #fff 30%, rgba(255,255,255,0)) right center, radial-gradient(farthest-side at 0 50%, rgba(22,21,43,0.16), rgba(22,21,43,0)) left center, radial-gradient(farthest-side at 100% 50%, rgba(22,21,43,0.16), rgba(22,21,43,0)) right center; background-repeat: no-repeat; background-size: 36px 100%, 36px 100%, 12px 100%, 12px 100%; background-attachment: local, local, scroll, scroll; }
.bm-table { width: 100%; border-collapse: separate; border-spacing: 0; font-size: 14px; }
.bm-table th, .bm-table td { text-align: left; padding: 9px 22px 9px 0; border-bottom: 1px solid var(--wm-line); vertical-align: top; }
.bm-table th:last-child, .bm-table td:last-child { padding-right: 0; }
.bm-table th { font-size: 12.5px; font-weight: 600; color: var(--wm-muted); white-space: nowrap; }
.bm-table td.bm-num, .bm-table th.bm-num { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
.bm-table tr.bm-ours td { font-weight: 600; }
.bm-table td small { display: block; color: var(--wm-muted); font-weight: 400; }
.bm-score td small { font-size: 12px; white-space: nowrap; }
.bm-narrow { width: auto; }
.bm-narrow th, .bm-narrow td { padding-right: 36px; }
.bm-about td { color: var(--wm-muted); font-size: 12.5px; padding-bottom: 20px; border-bottom: 0; white-space: normal; }
.bm-score { font-size: 15px; }
.bm-score th, .bm-score td { padding: 10px 16px 10px 0; vertical-align: middle; }
.bm-score thead th { vertical-align: bottom; line-height: 1.3; }
.bm-score th.bm-span { text-align: center; color: var(--wm-ink); font-size: 13px; padding-bottom: 6px; }
.bm-score th.bm-split, .bm-score td.bm-split { padding-left: 16px; border-left: 1px solid var(--wm-line); }
.bm-score tr.bm-ours td, .bm-score tr.bm-ours td:first-child { font-weight: 400; background: #f3f1ff; }
.bm-score tr.bm-ours td:first-child { box-shadow: inset 4px 0 0 var(--wm-accent); padding-left: 12px; }
.bm-score tr.bm-ours td:first-child { font-weight: 700; }
.bm-score tbody tr:last-child td { border-bottom: 0; }
.bm-score th:last-child, .bm-score td:last-child { padding-right: 8px; }
.bm-score thead tr:first-child th:first-child { border-bottom: 0; }
.bm-score td.bm-total { font-size: 17px; font-weight: 700; }
.bm-paid { color: var(--wm-muted); white-space: nowrap; font-size: 13px; }
.bm-best { display: inline-block; margin: -3px -5px; padding: 3px 5px; border-radius: 6px; background: rgba(75, 60, 224, 0.12); color: var(--wm-accent-dark); font-weight: 700; }
.bm-more a { font-weight: 600; }
.bm-list { padding-left: 20px; margin: 0; display: grid; gap: 8px; font-size: 15px; }
.bm-method { display: grid; gap: 12px; font-size: 15px; margin: 0; }
.bm-method div { display: grid; grid-template-columns: 150px 1fr; gap: 16px; }
.bm-method dt { font-weight: 600; }
.bm-method dd { margin: 0; color: var(--wm-muted); }
.bm-code { background: #15142a; color: #e9e7ff; border-radius: 10px; padding: 14px 16px; margin: 0 0 14px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 13.5px; line-height: 1.75; overflow-x: auto; }
.bm-tip { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif; position: fixed; z-index: 10; pointer-events: none; max-width: 280px; background: #fff; color: #16152b; font-size: 12.5px; line-height: 1.4; padding: 8px 10px; border-radius: 8px; box-shadow: 0 6px 22px rgba(0, 0, 0, 0.35); }
.bm-tip b { display: block; font-size: 14px; }
@media (max-width: 700px) {
  .md-hero { padding: 46px 0 26px; }
  .md-hero h1 { font-size: 58px; }
  .md-ask { font-size: 19px; max-width: 230px; }
  .md-mic { width: 104px; right: 6px; }
  .md-top { gap: 14px; }
  .md-top a:nth-child(2) { display: none; }
  .md-race { padding: 18px 14px 16px; }
  .md-row, .md-home .md-row { grid-template-columns: 104px 1fr; gap: 10px; }
  .md-name { flex-direction: column; align-items: flex-end; gap: 0; font-size: 14px; line-height: 1.2; }
  .md-name small { font-size: 11px; }
  .md-bar { width: calc(var(--w) * 0.74%); }
  .md-ms { font-size: 13.5px; }
  .md-row.md-ours { margin: 0 -8px 6px; padding: 5px 8px; }
  .md-ours .md-name, .md-ours .md-ms { font-size: 15px; }
  .md-ours .md-name img { display: none; }
  .md-tag { font-size: 11.5px; padding: 3px 8px; }
  .md-finds { grid-template-columns: 1fr; gap: 28px; margin-bottom: 44px; }
  .bm-method div { grid-template-columns: 1fr; gap: 2px; }
  .md-main .wm-footer { font-size: 13px; }
  .md-main .wm-footer a { white-space: nowrap; }
  .bm-table { font-size: 12.5px; }
  .bm-table th, .bm-table td { padding-right: 8px; }
  .bm-table td a { white-space: nowrap; }
  .bm-table th, .bm-table th.bm-num { white-space: normal; vertical-align: bottom; }
  .bm-table td small { white-space: normal; }
  .bm-score td:first-child small { display: none; }
  .bm-table th:first-child, .bm-table td:first-child { position: sticky; left: 0; background: #fff; }
  .bm-table tr.bm-about td:first-child { position: static; }
  .bm-narrow th, .bm-narrow td { padding-right: 14px; }
  .bm-score { min-width: 600px; }
  .bm-score th, .bm-score td { padding-right: 12px; }
}
"""

SCRIPT = """// Written by bench/tools/publish.py. Runs the race when it comes into view, shows a bar's details, opens the section a link points to.
(function () {
  var stage = document.querySelector('.md-stage');
  function run() {
    stage.classList.remove('md-run');
    void stage.offsetWidth; // restarts the animations
    stage.classList.add('md-run');
  }
  if (stage) {
    var race = stage.querySelector('.md-race');
    if ('IntersectionObserver' in window) {
      var seen = new IntersectionObserver(function (entries) {
        if (entries[0].isIntersecting) { seen.disconnect(); run(); }
      }, { threshold: 0.35 });
      seen.observe(race);
    }
  }
  var target = location.hash && document.getElementById(location.hash.slice(1));
  if (target && target.tagName === 'DETAILS') { target.open = true; target.scrollIntoView(); }
  document.querySelectorAll('a[href^="#"]').forEach(function (link) {
    link.addEventListener('click', function () {
      var section = document.getElementById(link.getAttribute('href').slice(1));
      if (section && section.tagName === 'DETAILS') section.open = true;
    });
  });
  var rows = document.querySelectorAll('.md-row');
  if (!rows.length) return;
  var tip = document.createElement('div');
  tip.className = 'bm-tip';
  tip.hidden = true;
  document.body.appendChild(tip);
  function show(row, x, y) {
    tip.textContent = '';
    var value = document.createElement('b');
    value.textContent = row.getAttribute('data-value');
    tip.appendChild(value);
    tip.appendChild(document.createTextNode(row.getAttribute('data-tip')));
    tip.hidden = false;
    var box = tip.getBoundingClientRect();
    tip.style.left = Math.max(8, Math.min(x + 14, window.innerWidth - box.width - 8)) + 'px';
    tip.style.top = Math.max(8, Math.min(y + 16, window.innerHeight - box.height - 8)) + 'px';
  }
  rows.forEach(function (row) {
    row.addEventListener('pointermove', function (event) { show(row, event.clientX, event.clientY); });
    row.addEventListener('pointerleave', function () { tip.hidden = true; });
    row.addEventListener('focus', function () {
      var box = row.getBoundingClientRect();
      show(row, box.left + 110, box.top + 10);
    });
    row.addEventListener('blur', function () { tip.hidden = true; });
  });
})();
"""

# A handheld microphone lying where it fell.
MIC = """<svg class="md-mic" viewBox="0 20 220 77" aria-hidden="true"><defs><linearGradient id="md-body" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8f8ab0"/><stop offset="0.45" stop-color="#4d4870"/><stop offset="1" stop-color="#262340"/></linearGradient><radialGradient id="md-head" cx="0.4" cy="0.3" r="0.8"><stop offset="0" stop-color="#f2f0ff"/><stop offset="0.5" stop-color="#a7a1cf"/><stop offset="1" stop-color="#4a4570"/></radialGradient><pattern id="md-mesh" width="7" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><path d="M0 0H7M0 0V7" stroke="#2c2847" stroke-width="1.5" opacity="0.55"/></pattern></defs><g transform="rotate(8.46 110 70)"><path d="M78 47 L204 58 Q212 59 212 66 L212 74 Q212 81 204 82 L78 93 Z" fill="url(#md-body)"/><rect x="118" y="60" width="22" height="9" rx="4.5" fill="#9187ff"/><rect x="66" y="42" width="16" height="56" rx="5" fill="#d9d6ee"/><circle cx="42" cy="70" r="37" fill="url(#md-head)"/><circle cx="42" cy="70" r="37" fill="url(#md-mesh)"/></g></svg>"""


def e(text):
    return html.escape(str(text), quote=True)


def row_class(ours):
    return ' class="bm-ours"' if ours else ""


def race(rows, title, foot=""):
    """The race: one bar per row on one shared clock. rows as race_rows() gives them."""
    longest = max(row[2] for row in rows)
    out = []
    for name, detail, value, label, kind, tip in rows:
        small = f" <small>{e(detail)}</small>" if detail and kind != "ours" else ""
        logo = '<img src="/icon.png" alt="">' if kind == "ours" else ""
        tag = '<span class="md-tag">our app, free</span>' if kind == "ours" else ""
        out.append(f'<div class="md-row md-{kind}" tabindex="0" style="--w:{80 * value / longest:.2f};--t:{value:.0f}" '
                   f'data-value="{e(name)}: {e(label)}" data-tip="{e(tip)}"><div class="md-name">{logo}{e(name)}{small}</div>'
                   f'<div class="md-track"><i class="md-bar"></i><b class="md-ms">{e(label)}{tag}</b></div></div>')
    return (f'<figure class="md-race"><figcaption>{e(title)}</figcaption>\n' + "\n".join(out)
            + (f'\n<p class="md-foot">{foot}</p>' if foot else "") + "</figure>")


RACE_TITLE = f"Speed: the wait after a {GROUP_HYPHEN[RACE]} dictation"


def main_race(data, more="#paid"):
    foot = (e(paid_note(data)) + f' <a href="{more}">More on both</a>. Shown five times slower than real life.')
    return race(race_rows(data), RACE_TITLE, foot)


def score_table(data):
    """The summary table as HTML: apps down the side, the numbers across, the best of each column marked."""
    columns, _ = scorecard(data)
    spans = group_spans(columns)
    split, at = set(), 0
    for _, count in spans[:-1]:
        at += count
        split.add(at)

    def mark(index):
        return " bm-split" if index in split else ""

    top, at = "<th></th>", 0
    for group, count in spans:
        top += f'<th colspan="{count}" class="bm-span{mark(at)}">{e(group)}</th>'
        at += count
    second = "<th>App</th>" + "".join(f'<th class="bm-num{mark(index)}">{"<br>".join(e(line) for line in lines)}</th>'
                     for index, (_, lines, _) in enumerate(columns))
    body = ""
    for app, cells, paid in ranking(data):
        price = f' <span class="bm-paid">({e(app["price"])})</span>' if paid else ""
        body += (f'<tr{row_class(app.get("ours"))}><td>{e(app["name"])}{price} '
                 f'<small>{e(app["version"])} · {e(app["where"] if paid else app["model"])}</small></td>')
        for index, (text, best) in enumerate(cells):
            shown = f'<strong class="bm-best">{e(text)}</strong>' if best else e(text)
            body += f'<td class="bm-num{" bm-total" if index == 0 else ""}{mark(index)}">{shown}</td>'
        body += "</tr>"
    return (f'<div class="bm-table-wrap"><table class="bm-table bm-score">\n'
            f'        <thead><tr>{top}</tr><tr>{second}</tr></thead>\n        <tbody>{body}</tbody>\n      </table></div>')


def home_section(data):
    """The part of the home page between the two "benchmark:" comments."""
    return f"""    <section class="wm-section" id="compare">
      <h2>How it compares</h2>
      <p>{e(ASK)} <a href="/micdrop">{e(NAME)}</a> ranks seven on speed and accuracy.</p>
      <div class="md-stage md-home">
{main_race(data, "/micdrop#paid")}
      </div>
      {score_table(data)}
      <p class="bm-caption">{e(score_note(data))} {e(paid_accuracy_note(data))}</p>
      <p class="bm-more"><a href="/micdrop">See {e(NAME)}</a>: the findings, the method, and where other apps do better.</p>
    </section>
"""


def head(title, description):
    return f"""  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{e(title)}</title>
  <meta name="description" content="{e(description)}">
  <link rel="canonical" href="{SITE}">
  <link rel="icon" type="image/png" href="/favicon.png">
  <link rel="apple-touch-icon" href="/icon.png">
  <meta property="og:type" content="article">
  <meta property="og:url" content="{SITE}">
  <meta property="og:title" content="{e(title)}">
  <meta property="og:description" content="{e(description)}">
  <meta property="og:image" content="https://whispermax.app/micdrop-card.png">
  <meta property="og:image:width" content="1600">
  <meta property="og:image:height" content="900">
  <meta property="og:image:alt" content="{e(description)}">
  <meta name="twitter:card" content="summary_large_image">
  <link rel="stylesheet" href="/style.css">
  <link rel="stylesheet" href="/benchmark.css">"""


def redirect():
    """The old address of the page."""
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>{e(NAME)}</title>
  <link rel="canonical" href="{SITE}">
  <meta http-equiv="refresh" content="1; url=/micdrop">
  <script>location.replace('/micdrop' + location.hash);</script>
</head>
<body><p>This page moved to <a href="/micdrop">{e(NAME)}</a>.</p></body>
</html>
"""


def card(data, kind):
    """A still picture for sharing, as a page of its own that is photographed with a browser.
    kind: race (the main chart), film (the same, to be filmed) or board (the leaderboard)."""
    if kind == "board":
        body = f'<div class="md-board">{score_table(data)}<p class="bm-caption">{e(score_note(data))} {e(paid_note(data))} {e(paid_accuracy_note(data))}</p></div>'
        title = f'MicDrop <span>Bench</span>'
    else:
        note = "* Wispr Flow: our own daily use. Superwhisper: the number on its website, for its cloud model."
        if kind == "film":
            note += " Slowed down five times."
        body = race(race_rows(data), RACE_TITLE, e(note))
        title = f'MicDrop <span>Bench</span>'
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><link rel="stylesheet" href="/style.css"><link rel="stylesheet" href="/benchmark.css">
<style>
.md-stage {{ width: 1200px; height: 675px; box-sizing: border-box; overflow: hidden; }}
.md-wrap {{ max-width: none; padding: 40px 64px 0; }}
.md-hero {{ padding: 0 0 24px; }}
.md-hero h1 {{ font-size: 70px; margin: 0 0 10px; }}
.md-ask {{ font-size: 25px; max-width: 760px; }}
.md-mic {{ width: 190px; right: 34px; }}
.md-race {{ padding: 18px 30px 14px; }}
.md-race figcaption {{ font-size: 19px; margin-bottom: 8px; }}
.md-row {{ grid-template-columns: 232px 1fr; }}
.md-name {{ font-size: 20px; }} .md-name small {{ font-size: 15px; }}
.md-ms {{ font-size: 20px; }} .md-bar {{ height: 22px; }} .md-track {{ padding: 4.5px 0; }} .md-blink .md-bar {{ height: 11px; }}
.md-ours .md-bar {{ height: 32px; }} .md-ours .md-name, .md-ours .md-ms {{ font-size: 25px; }} .md-ours .md-name img {{ width: 32px; height: 32px; }}
.md-tag {{ font-size: 16px; padding: 5px 13px; margin-left: 12px; vertical-align: 2px; }}
.md-race .md-foot {{ font-size: 14.5px; margin-top: 8px; }}
.md-board {{ background: #fff; color: #16152b; --wm-ink: #16152b; --wm-muted: #5d5b75; --wm-line: #e6e4f0; --wm-accent: #4b3ce0; --wm-accent-dark: #2a2190; border-radius: 18px; padding: 10px 26px 6px; }}
.md-board .bm-score {{ font-size: 17px; }} .md-board .bm-score th, .md-board .bm-score td {{ padding-top: 4px; padding-bottom: 4px; }}
.md-board .bm-table td small {{ display: none; }} .md-board .bm-caption {{ font-size: 12.5px; margin: 0 0 8px; }} .md-board .bm-table-wrap {{ margin-bottom: 8px; }}
.md-board .bm-score td.bm-total {{ font-size: 20px; }}
.md-url {{ position: absolute; right: 64px; top: 44px; font-size: 18px; font-weight: 600; color: var(--md-soft); }}
</style></head>
<body class="md-body"><div class="md-stage md-card-{kind}"><div class="md-wrap"><span class="md-url">whispermax.app/micdrop</span>
<div class="md-hero"><h1>{title}</h1><p class="md-ask">{e(ASK)}</p>{MIC if kind in ("race", "film") else ""}</div>
{body}</div></div></body></html>
"""


def page(data):
    facts, apps, rounds = data["facts"], data["apps"], data["rounds"]
    found = sentences(data)
    groups = list(data["config"]["groups"])

    size_table = "".join(
        f'<tr{row_class(app.get("ours"))}><td>{e(app["name"])} <small>{e(app["version"])}</small></td>'
        f'<td class="bm-num">{megabytes(app["download_mb"])}</td><td class="bm-num">{megabytes(app["installed_mb"])}</td>'
        f'<td class="bm-num">{megabytes(app["model_mb"])}<small>{e(app["model"])}</small></td>'
        f'<td><a href="{e(app["url"])}" target="_blank" rel="noopener">{e(app["license"])}</a></td></tr>'
        for app in sorted(apps, key=lambda app: app["download_mb"]))

    accuracy_table = ""
    for name, model, wrong, dictation, star in accuracy_rows(data):
        ours = name == "WhisperMax"
        accuracy_table += (f'<tr{row_class(ours)}><td>{e(name)} <small>{e(model)}</small></td>'
                           f'<td class="bm-num">{wrong:.1f}%{"*" if star else ""}</td>'
                           f'<td class="bm-num">{dictation:.1f}%</td></tr>')

    def speed_row(name, detail, timing, ours, note=""):
        cells = "".join(f'<td class="bm-num">{wait(timing["groups"][group]["median"])}</td>' for group in groups)
        factor = "n/a" if timing["streamed"] else f'{timing["times_real_time"]:.0f}x'
        return (f'<tr{row_class(ours)}><td>{e(name)} <small>{e(detail)}{e(note)}</small></td>{cells}'
                f'<td class="bm-num">{wait(timing["average"])}</td><td class="bm-num">{factor}</td></tr>')

    speed_table = "".join(speed_row(app["name"], app["model"], app["timing"], app.get("ours", False))
                          for app in sorted(apps, key=lambda app: app["timing"]["groups"]["10"]["median"]))
    other_table = "".join(
        speed_row(name, model, timing, False, ", fed at speaking speed, one round" if timing["streamed"] else "")
        for name, model, timing, _ in other_model_rows(data))
    columns = ("".join(f'<th class="bm-num">{GROUP_SHORT[group]}</th>' for group in groups)
               + '<th class="bm-num">Average</th><th class="bm-num">Faster<br>than speech</th>')

    about_score = score_points(data)
    parts_table = "".join(f'<tr{row_class(ours)}><td>{e(name)}</td><td class="bm-num">{quick:.0f}</td><td class="bm-num">{right:.0f}</td>'
                          f'<td class="bm-num">{total:.0f}</td></tr>' for name, ours, quick, right, total in score_parts(data))
    about_paid = paid_points(data)
    paid_table = "".join(
        f'<thead><tr><th><a href="{e(source["url"])}" target="_blank" rel="noopener">{e(source["title"])}</a></th>'
        f'<th class="bm-num">Latency</th><th class="bm-num">Words wrong</th></tr></thead><tbody>'
        + "".join(f'<tr><td>{e(row["name"])} <small>{e(row["detail"])}</small></td><td class="bm-num">{e(row["latency"])}</td>'
                  f'<td class="bm-num">{e(row["wrong"])}</td></tr>' for row in source["rows"])
        + f'<tr class="bm-about"><td colspan="3">{e(source["about"][0].upper() + source["about"][1:])}.</td></tr></tbody>\n'
        for source in data["published"]["sources"])
    method = "".join(f"<div><dt>{e(title)}</dt><dd>{e(text)}</dd></div>" for title, text in method_points(data))
    limit_items = "".join(f"<li>{e(text)}</li>" for text in limits())
    finds = "\n".join(f"<div><h2><small>{e(label)}</small><b>{e(big)}</b>{e(headline)}</h2><p>{e(text)}</p></div>" for label, big, headline, text in takeaways(data))
    description = f"{ASK} {HOW}"

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
{head(NAME + ": which Mac dictation app is the best?", description)}
</head>
<body class="md-body">
  <div class="md-stage">
    <div class="md-wrap">
      <div class="md-top">
        <a href="/"><img src="/icon.png" alt="" width="28" height="28">by WhisperMax</a>
        <a href="{REPO}/tree/main/bench" target="_blank" rel="noopener">Code and data</a>
        <a class="md-get" href="/">Get the app</a>
      </div>
      <div class="md-hero">
        <h1>MicDrop <span>Bench</span></h1>
        <p class="md-ask">{e(ASK)}<br><span>{e(HOW)}</span></p>
        {MIC}
      </div>
{main_race(data)}
    </div>
  </div>

  <main class="wm-page md-main">
    <div class="md-finds">
{finds}
    </div>

    <h2>The leaderboard</h2>
    <p>{e(verdict(data))}</p>
    {score_table(data)}
    <p class="bm-caption">{e(score_note(data))} {e(paid_note(data))} {e(paid_accuracy_note(data))} <a href="#score">How the score works</a>.</p>

    <section class="md-fine">
      <h2>Check our work</h2>
      <p>We make WhisperMax, so do not take our word for it. The recordings, the scripts and every raw result are <a href="{REPO}/tree/main/bench" target="_blank" rel="noopener">public</a>.</p>

      <details id="score"><summary>How the score works</summary><div>
        <p>{e(about_score[0])}</p>
        <p>{e(about_score[1])}</p>
        <div class="bm-table-wrap"><table class="bm-table bm-narrow">
          <thead><tr><th>App</th><th class="bm-num">Speed</th><th class="bm-num">Accuracy</th><th class="bm-num">Score</th></tr></thead>
          <tbody>{parts_table}</tbody>
        </table></div>
        <p>{e(about_score[2])}</p>
      </div></details>

      <details id="method"><summary>How we measured it</summary><div>
        <dl class="bm-method">{method}</dl>
      </div></details>

      <details id="latency"><summary>Every latency number</summary><div>
        <p>{e(found["lead"])} {e(found["minute"])} {e(found["close"])}</p>
        <div class="bm-table-wrap"><table class="bm-table">
          <thead><tr><th>App, as it comes</th>{columns}</tr></thead>
          <tbody>{speed_table}</tbody>
          <thead><tr><th>Other speech models</th>{columns}</tr></thead>
          <tbody>{other_table}</tbody>
        </table></div>
        <p class="bm-caption">{e(other_models_note(data))}</p>
      </div></details>

      <details id="accuracy"><summary>Accuracy in full</summary><div>
        <p>How many words each app gets wrong, on {data["accuracy"]["clips"]} English recordings. This depends on the speech model far more than on the app. {e(accuracy_note(data))}</p>
        <div class="bm-table-wrap"><table class="bm-table bm-narrow">
          <thead><tr><th>App</th><th class="bm-num">Words wrong, all recordings</th><th class="bm-num">Dictated messages only</th></tr></thead>
          <tbody>{accuracy_table}</tbody>
        </table></div>
        <p class="bm-caption">* {e(star_note(data))}</p>
      </div></details>

      <details id="paid"><summary>The two paid apps</summary><div>
        <p>{e(about_paid[0])}</p>
        <p>{e(about_paid[1])}</p>
        <p>{e(about_paid[2])}</p>
        <div class="bm-table-wrap"><table class="bm-table bm-narrow">
{paid_table}        </table></div>
        <p>{e(about_paid[3])}</p>
        <p>{e(about_paid[4])} (<a href="https://wisprflow.ai/canto-1-results" target="_blank" rel="noopener">Wispr Flow's own account</a>)</p>
      </div></details>

      <details id="sizes"><summary>Sizes and licenses</summary><div>
        <div class="bm-table-wrap"><table class="bm-table">
          <thead><tr><th>App</th><th class="bm-num">Download</th><th class="bm-num">App on disk</th><th class="bm-num">Speech model on disk</th><th>License</th></tr></thead>
          <tbody>{size_table}</tbody>
        </table></div>
      </div></details>

      <details id="limits"><summary>What this does not show</summary><div>
        <ul class="bm-list">{limit_items}</ul>
      </div></details>

      <details id="run"><summary>Run it yourself</summary><div>
        <p>The scripts use only Python's standard library. From the <a href="{REPO}/tree/main/bench" target="_blank" rel="noopener">bench folder</a> of the repository:</p>
        <pre class="bm-code">python3 tools/build_clips.py --fetch
python3 tools/speed.py
python3 tools/speed_report.py</pre>
        <p>Found a mistake, or think your app was measured unfairly? <a href="{REPO}/issues" target="_blank" rel="noopener">Open an issue</a>.</p>
      </div></details>
    </section>

    <footer class="wm-footer">
      <a href="/">WhisperMax</a>
      <span aria-hidden="true">·</span>
      <a href="/privacy">Privacy policy</a>
      <span aria-hidden="true">·</span>
      <a href="{REPO}/issues" target="_blank" rel="noopener">Report a problem</a>
    </footer>
  </main>
  <script src="/benchmark.js" defer></script>
</body>
</html>
"""


# ---------------------------------------------------------------- the write-up for GitHub

def picture(name, alt, folder="charts"):
    return (f'<picture>\n  <source media="(prefers-color-scheme: dark)" srcset="{folder}/{name}-dark.svg">\n'
            f'  <img alt="{html.escape(alt, quote=True)}" src="{folder}/{name}-light.svg" width="760">\n</picture>')


CHART_ALT = f"Bar chart: how long seven dictation apps make you wait after a {GROUP_HYPHEN[RACE]} dictation, with a blink for scale"


def readme_section(data):
    """The part of the top-level README between the two "benchmark:" comments."""
    return f"""{ASK} [{NAME}]({SITE}) ranks seven on speed and accuracy. {verdict(data)}

**{RACE_TITLE}**

{picture("micdrop", CHART_ALT, "bench/charts")}

{score_github(data)}

{score_note(data, best="in bold")} {chr(92)}{paid_note(data)} {paid_accuracy_note(data)}

The findings, the method, the raw results and where other apps do better are at
[whispermax.app/micdrop]({SITE}) and in [bench/RESULTS.md](bench/RESULTS.md).
"""


def results(data):
    facts, apps, rounds = data["facts"], data["apps"], data["rounds"]
    found = sentences(data)
    groups = list(data["config"]["groups"])
    by_wait = sorted(apps, key=lambda app: app["timing"]["groups"]["10"]["median"])

    def speed_line(name, model, timing, bold):
        mark = "**" if bold else ""
        cells = " | ".join(wait(timing["groups"][group]["median"]) for group in groups)
        factor = "n/a" if timing["streamed"] else f"{timing['times_real_time']:.0f}x"
        return f"| {mark}{name}{mark} | {model} | {cells} | {wait(timing['average'])} | {factor} |"

    header = ("| App | Speech model | " + " | ".join(GROUP_SHORT[group] for group in groups)
              + " | Average | Faster than speech |\n"
              "| --- | --- | " + " | ".join("---:" for _ in groups) + " | ---: | ---: |")
    speed_lines = "\n".join(speed_line(f"{app['name']} {app['version']}", app["model"], app["timing"], app.get("ours", False))
                            for app in by_wait)
    other_lines = "\n".join(speed_line(name, model + (" (fed at speaking speed, one round)" if timing["streamed"] else ""), timing, False)
                            for name, model, timing, _ in other_model_rows(data))
    fastest_lines = "\n".join(
        f"| {app['name']} | " + " | ".join(wait(app["timing"]["groups"][group]["best"]) for group in groups) + " |"
        for app in by_wait)
    size_lines = "\n".join(
        f"| {'**' if app.get('ours') else ''}[{app['name']}]({app['url']}){'**' if app.get('ours') else ''} | {app['version']} | "
        f"{megabytes(app['download_mb'])} | {megabytes(app['installed_mb'])} | {megabytes(app['model_mb'])} ({app['model']}) | {app['license']} |"
        for app in sorted(apps, key=lambda app: app["download_mb"]))
    accuracy_lines = "\n".join(
        f"| {'**' if name == 'WhisperMax' else ''}{name}{'**' if name == 'WhisperMax' else ''} | {model} | "
        f"{wrong:.1f}%{'*' if star else ''} | {dictation:.1f}% |"
        for name, model, wrong, dictation, star in accuracy_rows(data))
    method = "\n".join(f"- **{title}.** {text}" for title, text in method_points(data))
    limit_lines = "\n".join(f"- {text}" for text in limits())
    paid_tables = "\n\n".join(
        f"[{source['title']}]({source['url']}): {source['about']}.\n\n"
        "| App | How | Latency | Words wrong |\n| --- | --- | ---: | ---: |\n"
        + "\n".join(f"| {row['name']} | {row['detail']} | {row['latency']} | {row['wrong']} |" for row in source["rows"])
        for source in data["published"]["sources"])
    about_paid = paid_points(data)
    about_score = score_points(data)
    parts_lines = "\n".join(f"| {'**' if ours else ''}{name}{'**' if ours else ''} | {quick:.0f} | {right:.0f} | {total:.0f} |"
                            for name, ours, quick, right, total in score_parts(data))
    load = [value for app in apps for value in (app["timing"]["load"] or [])]

    finds = "\n".join(f"- **{label}: {big} {headline}.** {text}" for label, big, headline, text in takeaways(data))
    return f"""# {NAME}

{ASK} {HOW} {verdict(data)}

**{RACE_TITLE}**

{picture("micdrop", CHART_ALT)}

{finds}

{score_github(data)}

{score_note(data, best="in bold")} {chr(92)}{paid_note(data)} {paid_accuracy_note(data)}

We make WhisperMax, one of the five free apps. Everything here can be checked: the recordings are public, the
scripts are in this folder, and the raw numbers are in `results/`. The same results as a web page are at <{SITE}>.

{facts["machine"]} \u00b7 {facts["system"]} \u00b7 {long_date(facts["measured_on"])} \u00b7 median of {rounds} rounds

## How the score works

{about_score[0]}

{about_score[1]}

| App | Speed | Accuracy | Score |
| --- | ---: | ---: | ---: |
{parts_lines}

{about_score[2]}

## Every latency number

{found["lead"]} {found["minute"]} {found["close"]}

Latency by dictation length, for every length that was timed. "Average" is over all fifteen
recordings, and "Faster than speech" is how many times faster than speech that works out to.

{header}
{speed_lines}

Other speech models in the same apps:

{header}
{other_lines}

{other_models_note(data)}

## Sizes and licenses

| App | Version | Download | App on disk | Speech model on disk | License |
| --- | --- | ---: | ---: | ---: | --- |
{size_lines}

## Accuracy

How many words each app gets wrong on {data["accuracy"]["clips"]} English recordings
({data["accuracy"]["reference_words"]:,} words). This depends on the speech model far more than on the
app: two apps with the same model score almost the same. Lower is better.
{accuracy_note(data)}

| App | Speech model | Words wrong, all recordings | Dictated messages only |
| --- | --- | ---: | ---: |
{accuracy_lines}

\\* {star_note(data)}

All 23 engine settings that were scored, with confidence ranges and the score per recording set, are in
[`results/summary/accuracy-en.json`](results/summary/accuracy-en.json); Russian is in
[`results/summary/accuracy-ru.json`](results/summary/accuracy-ru.json).

## Paid apps

{about_paid[0]}

{about_paid[1]} The medians are in
[`results/summary/wispr-flow-history.json`](results/summary/wispr-flow-history.json), worked out by
[`tools/flow_history.py`](tools/flow_history.py), which reads only the timing columns.

{about_paid[2]}

{paid_tables}

{about_paid[3]}

{about_paid[4]} ([Wispr Flow's own account](https://wisprflow.ai/canto-1-results))

## How this was measured

{method}

The test Mac was not idle: its one-minute load average was between {min(load):.0f} and {max(load):.0f} during the run
(it has 10 processor cores). The times still barely moved from round to round. The fastest round,
for comparison with the middle one shown above:

| App | {" | ".join(GROUP_SHORT[group] for group in groups)} |
| --- | {" | ".join("---:" for _ in groups)} |
{fastest_lines}

## What this does not show

{limit_lines}

## Raw numbers

- [`results/speed-v2/runs.jsonl`](results/speed-v2/runs.jsonl): every recording in every round, with the load at the time.
- [`results/speed-v1/runs.jsonl`](results/speed-v1/runs.jsonl): the run before it, from December 21, 2026, with WhisperMax 1.0.8. It also holds runs that are not in the tables.
- [`results/summary/speed.json`](results/summary/speed.json): the fastest and middle time per app and recording.
- [`results/v1/`](results/v1): the text every engine wrote for every accuracy recording.
- [`clips/manifest.jsonl`](clips/manifest.jsonl) and [`clips/SOURCES.md`](clips/SOURCES.md): the recordings, their correct text, where they come from and their licenses.
- [`speed.json`](speed.json) and [`apps.json`](apps.json): the timed recordings, the command for each app, and the versions and sizes.

## Run it yourself

Python 3.9 or newer and nothing else. From this folder:

```
python3 tools/build_clips.py --fetch   # downloads the public recordings, about 800 MB
python3 tools/speed.py                 # the timed run; FluidVoice and OpenWhispr must be open
python3 tools/speed_report.py          # the table
python3 tools/publish.py               # this file, the charts, the web page and the summary on the home page and README
```

How each app has to be installed and set up is in the notes of the `engines-*.json` files and at the
top of the scripts in `tools/`. Found a mistake, or think an app was measured unfairly?
[Open an issue]({REPO}/issues).
"""


START = "<!-- benchmark:start (written by bench/tools/publish.py, do not edit by hand) -->"
END = "<!-- benchmark:end -->"


def replace_between(path, new):
    """Swaps the text between the two "benchmark:" comments of a hand-written file for new."""
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    if text.count(START) != 1 or text.count(END) != 1:
        sys.exit(f"{path} needs exactly one '{START}' and one '{END}'.")
    before, rest = text.split(START)
    _, after = rest.split(END)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(before + START + "\n" + new + END + after)


def write(path, text):
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def main():
    data = gather()
    write_charts(data)
    root = os.path.dirname(BENCH)
    summary = os.path.join(BENCH, "results", "summary")
    os.makedirs(summary, exist_ok=True)
    with open(os.path.join(summary, "speed.json"), "w", encoding="utf-8") as handle:
        json.dump(data["speed"], handle, indent=1)
        handle.write("\n")
    write(os.path.join(BENCH, "RESULTS.md"), results(data))
    write(os.path.join(root, "docs", "micdrop.html"), page(data))
    write(os.path.join(root, "docs", "benchmark.html"), redirect())
    write(os.path.join(root, "docs", "benchmark.css"), CSS)
    write(os.path.join(root, "docs", "benchmark.js"), SCRIPT)
    replace_between(os.path.join(root, "docs", "index.html"), home_section(data))
    replace_between(os.path.join(root, "README.md"), readme_section(data))
    for app, cells, paid in ranking(data):
        print(f"{app['name']:12s} " + "  ".join(f"{text + (' best' if best else ''):>12s}" for text, best in cells) + ("  (paid)" if paid else ""))
    print("Columns: " + ", ".join(plain for _, _, plain in scorecard(data)[0]))
    if "--cards" in sys.argv:
        folder = sys.argv[sys.argv.index("--cards") + 1]
        for kind in ("race", "film", "board"):
            write(os.path.join(folder, f"card-{kind}.html"), card(data, kind))
    print("Wrote docs/micdrop.html, docs/benchmark.html, .css and .js, the summary in docs/index.html and README.md, RESULTS.md, "
          "charts/ and results/summary/speed.json")


if __name__ == "__main__":
    main()
