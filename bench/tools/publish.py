#!/usr/bin/env python3
"""Writes the published results from the measured numbers: the page on whispermax.app, the
Markdown write-up for GitHub and the chart pictures it shows.

    python3 tools/publish.py

It measures nothing. It reads

    speed.json, results/speed-v1/runs.jsonl    the timed run (tools/speed.py)
    results/summary/accuracy-en*.json          word error rates (tools/compare.py --json)
    apps.json                                  versions, sizes and licenses of the six apps

and writes

    ../docs/benchmark.html                     the page at https://whispermax.app/benchmark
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
SITE = "https://whispermax.app/benchmark"
GROUP_NAMES = {"5": "5 seconds", "10": "10 seconds", "20": "20 seconds", "30": "30 seconds", "60": "1 minute"}
GROUP_SHORT = {"5": "5 s", "10": "10 s", "20": "20 s", "30": "30 s", "60": "1 min"}

VERDICTS = {"better": "more accurate", "worse": "less accurate", "no clear difference": "no real difference"}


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
    speed = summarize(read_rows(os.path.join(BENCH, "results", "speed-v1", "runs.jsonl")), config)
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
            "rounds": min(app["timing"]["rounds"] for app in apps)}


# ---------------------------------------------------------------- pictures for GitHub

THEMES = {
    "light": {"text": "#16152b", "muted": "#5d5b75", "own": "#4b3ce0", "other": "#b4b2c5", "axis": "#e6e4f0"},
    "dark": {"text": "#e6edf3", "muted": "#9198a1", "own": "#8f85f7", "other": "#5d5b78", "axis": "#30363d"},
}


def svg_bars(rows, theme):
    """A horizontal bar chart. rows: [(name, detail, value, label, ours)], drawn in the order given."""
    colors = THEMES[theme]
    width, left, right, row_height, bar_height = 760, 214, 96, 44, 18
    longest = max(value for _, _, value, _, _ in rows)
    room = width - left - right
    height = row_height * len(rows) + 8
    font = "-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif"
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}" '
           f'font-family="{font}" role="img">',
           f'<line x1="{left}" y1="2" x2="{left}" y2="{height - 6}" stroke="{colors["axis"]}" stroke-width="1"/>']
    for index, (name, detail, value, label, ours) in enumerate(rows):
        middle = 4 + row_height * index + row_height / 2
        length = max(2.0, room * value / longest)
        top = middle - bar_height / 2
        fill = colors["own"] if ours else colors["other"]
        weight = "700" if ours else "600"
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
                   f'fill="{colors["text"]}">{html.escape(label)}</text>')
    out.append("</svg>")
    return "\n".join(out) + "\n"


def write_charts(data):
    """The two pictures RESULTS.md and the README show, each for light and dark backgrounds."""
    folder = os.path.join(BENCH, "charts")
    os.makedirs(folder, exist_ok=True)
    waits = sorted(data["apps"], key=lambda app: app["timing"]["groups"]["10"]["median"])
    wait_rows = [(app["name"], f"{app['version']} · {app['model']}", app["timing"]["groups"]["10"]["median"],
                  wait(app["timing"]["groups"]["10"]["median"]), app.get("ours", False)) for app in waits]
    sizes = sorted(data["apps"], key=lambda app: app["download_mb"])
    size_rows = [(app["name"], app["version"], app["download_mb"], megabytes(app["download_mb"]), app.get("ours", False))
                 for app in sizes]
    for theme in THEMES:
        for name, rows in (("wait-10s", wait_rows), ("download", size_rows)):
            with open(os.path.join(folder, f"{name}-{theme}.svg"), "w", encoding="utf-8") as handle:
                handle.write(svg_bars(rows, theme))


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
    place = ten.index(ours) + 1
    places = {1: "the fastest", 2: "second fastest", 3: "third fastest"}.get(place, f"number {place}")
    minute = sorted(apps, key=lambda app: best(app, "60"))
    # Say plainly at which lengths WhisperMax is not the fastest.
    ordinals = {2: "second", 3: "third", 4: "fourth", 5: "fifth", 6: "last"}
    words = {2: "two", 3: "three", 4: "four", 5: "five", 6: "six", 7: "seven"}
    lost = []
    for group in data["config"]["groups"]:
        ranked = sorted(apps, key=lambda app: best(app, group))
        if ranked[0] is not ours:
            lost.append(f"at {GROUP_NAMES[group]} it is {ordinals[ranked.index(ours) + 1]} of {words.get(len(apps), len(apps))} "
                        f"({wait(best(ours, group))}, against {wait(best(ranked[0], group))} for {ranked[0]['name']})")
    if lost:
        behind = "WhisperMax is not the fastest at every length: " + "; ".join(lost) + "."
    else:
        behind = "WhisperMax is the fastest at every length tested."
    smallest_other = min(others, key=lambda app: app["download_mb"])
    found = {
        "ten": (f"After a 10-second dictation, all six apps have the text ready in {wait(best(ten[0], '10'))} to "
                f"{wait(best(slowest_ten, '10'))}. WhisperMax is {places} at {wait(best(ours, '10'))}; "
                f"the gap between first and last is {(best(slowest_ten, '10') - best(ten[0], '10')) * 1000:.0f} ms, "
                "less than a blink."),
        "minute": (f"The apps spread out on long dictations. After a minute of speech the wait runs from "
                   f"{wait(best(minute[0], '60'))} ({minute[0]['name']}) to {wait(best(minute[-1], '60'))} "
                   f"({minute[-1]['name']}). " + behind),
        "size": (f"WhisperMax is a {megabytes(ours['download_mb'])} download. The next smallest is {smallest_other['name']} "
                 f"at {megabytes(smallest_other['download_mb'])}, and the largest is "
                 f"{megabytes(max(app['download_mb'] for app in apps))}. Every app also fetches a speech model of "
                 f"{min(app['model_mb'] for app in apps):,.0f} to {max(app['model_mb'] for app in apps):,.0f} MB on first run."),
    }
    return found


def accuracy_rows(data):
    """[(app name, model, words wrong %, dictation %, verdict text, note)] with the six apps first, best first."""
    rows = []
    for app in sorted(data["apps"], key=lambda app: app["words_wrong"]["wer"]):
        score = app["words_wrong"]
        if app.get("ours"):
            verdict = "(the comparison point)"
        else:
            verdict = VERDICTS[score["verdict"]]
        rows.append((app["name"], app["model"], score["wer"], score["by_source"]["dictation"], verdict,
                     app["name"] == "OpenWhispr"))
    return rows


def other_model_rows(data):
    """Speed and accuracy of the settings that are not an app's default: [(app, model, timing, words wrong or None)]."""
    defaults = {app["speed"] for app in data["apps"]}
    pairs = {"whispermax-parakeet-v3": "whispermax-parakeet-v3", "whispermax-whisper-turbo": "whispermax-whisper-turbo",
             "whispermax-apple-speech": "whispermax-apple-speech", "hex-whisper-turbo": "hex-whisper-turbo"}
    rows = []
    for name, timing in data["speed"].items():
        if name in defaults:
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
        ("Apps", "The version of each app that Homebrew installed on that day, which comes from the project's own download, "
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
                                 "WhisperMax through its file mode; Handy through the hidden worker process the app uses "
                                 "itself (the text before Handy's filler-word removal); Hex through its windowless helper, "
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
                     "\"No real difference\" means a paired bootstrap over the recordings could not tell the app from WhisperMax."),
    ]


def limits():
    return [
        "This is not the whole trip from key press to pasted text. Starting the microphone, catching the last syllable "
        "and typing into the front app are not timed, and they differ between apps. No app's microphone path was used.",
        "Start-up time, memory use and battery use are not measured.",
        "The recordings are transcribed one right after another, so every app's speech engine stays warm. In real use "
        "the chip idles between dictations and the first moments of the next one are slower, for every app.",
        "WhisperMax transcribes a long dictation in pieces while you are still talking, so its real wait after a long "
        "dictation is shorter than shown here. Other apps may do similar things. This benchmark gives every app the whole "
        "recording at once.",
        "Hex cuts recordings longer than 30 seconds into pieces, and in the accuracy run it lost parts of three long ones.",
        "OpenWhispr returned no text for the ten quietest accuracy recordings (it treats very quiet audio as silence), "
        "which is where its higher error rate comes from. A real microphone is louder than those recordings.",
        "Fifteen recordings and one Mac. Differences of a few dozen milliseconds between apps are smaller than you can feel.",
    ]


# ---------------------------------------------------------------- the page

CSS = """
.bm-top { display: flex; align-items: center; gap: 10px; margin-bottom: 28px; }
.bm-top a { display: inline-flex; align-items: center; gap: 10px; color: var(--wm-ink); text-decoration: none; font-weight: 650; font-size: 17px; }
.bm-top img { width: 32px; height: 32px; }
.bm-top .bm-get { margin-left: auto; font-size: 14px; font-weight: 600; color: #fff; background: var(--wm-accent); padding: 7px 14px; border-radius: 9px; }
.bm-page h1 { font-size: 38px; font-weight: 700; letter-spacing: -0.02em; line-height: 1.15; margin: 0 0 12px; }
.bm-lede { font-size: 19px; margin: 0 0 14px; }
.bm-meta { font-size: 13px; color: var(--wm-muted); margin: 0 0 18px; }
.bm-own-note { font-size: 14px; color: var(--wm-muted); border-left: 3px solid var(--wm-line); padding: 2px 0 2px 14px; margin: 0 0 8px; }
.bm-page .wm-section { padding-top: 40px; }
.bm-sub { color: var(--wm-muted); font-size: 15px; margin: -8px 0 16px; }
.bm-tabs { display: inline-flex; gap: 2px; padding: 3px; background: #f4f3fa; border-radius: 10px; margin: 0 0 18px; }
.bm-tabs button { font: inherit; font-size: 13px; font-weight: 600; color: var(--wm-muted); background: none; border: 0; border-radius: 8px; padding: 5px 12px; cursor: pointer; }
.bm-tabs button[aria-pressed="true"] { background: #fff; color: var(--wm-ink); box-shadow: 0 1px 2px rgba(22, 21, 43, 0.14); }
.bm-chart { display: grid; gap: 14px; margin: 0 0 14px; }
.bm-chart[hidden] { display: none; }
.bm-row { display: grid; grid-template-columns: 216px 1fr; gap: 14px; align-items: center; border-radius: 8px; outline-offset: 4px; }
.bm-name { text-align: right; line-height: 1.25; }
.bm-name strong { display: block; font-size: 15px; font-weight: 600; }
.bm-name span { display: block; font-size: 12px; color: var(--wm-muted); }
.bm-track { display: flex; align-items: center; gap: 9px; border-left: 1px solid var(--wm-line); padding: 6px 0; min-width: 0; }
.bm-bar { height: 18px; min-width: 2px; border-radius: 0 4px 4px 0; background: #b4b2c5; flex: none; }
.bm-value { font-size: 14px; font-weight: 600; white-space: nowrap; font-variant-numeric: tabular-nums; }
.bm-ours .bm-bar { background: var(--wm-accent); }
.bm-ours .bm-name strong, .bm-ours .bm-value { font-weight: 700; }
.bm-row:hover .bm-bar, .bm-row:focus-visible .bm-bar { filter: brightness(0.9); }
.bm-caption { color: var(--wm-muted); font-size: 13.5px; margin: 0 0 14px; }
.bm-table-wrap { overflow-x: auto; margin: 0 0 12px; background: linear-gradient(to right, #fff 30%, rgba(255,255,255,0)) left center, linear-gradient(to left, #fff 30%, rgba(255,255,255,0)) right center, radial-gradient(farthest-side at 0 50%, rgba(22,21,43,0.16), rgba(22,21,43,0)) left center, radial-gradient(farthest-side at 100% 50%, rgba(22,21,43,0.16), rgba(22,21,43,0)) right center; background-repeat: no-repeat; background-size: 36px 100%, 36px 100%, 12px 100%, 12px 100%; background-attachment: local, local, scroll, scroll; }
.bm-table { width: 100%; border-collapse: separate; border-spacing: 0; font-size: 14px; }
.bm-table th, .bm-table td { text-align: left; padding: 9px 22px 9px 0; border-bottom: 1px solid var(--wm-line); vertical-align: top; }
.bm-table th:last-child, .bm-table td:last-child { padding-right: 0; }
.bm-table th { font-size: 12.5px; font-weight: 600; color: var(--wm-muted); white-space: nowrap; }
.bm-table td.bm-num, .bm-table th.bm-num { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
.bm-table tr.bm-ours td { font-weight: 600; }
.bm-table td small { display: block; color: var(--wm-muted); font-weight: 400; }
.bm-list { padding-left: 20px; display: grid; gap: 8px; font-size: 15px; }
.bm-method { display: grid; gap: 12px; font-size: 15px; margin: 0; }
.bm-method div { display: grid; grid-template-columns: 150px 1fr; gap: 16px; }
.bm-method dt { font-weight: 600; }
.bm-method dd { margin: 0; color: var(--wm-muted); }
.bm-code { background: #15142a; color: #e9e7ff; border-radius: 10px; padding: 14px 16px; margin: 0 0 14px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 13.5px; line-height: 1.75; overflow-x: auto; }
.bm-tip { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif; position: fixed; z-index: 10; pointer-events: none; max-width: 280px; background: #16152b; color: #fff; font-size: 12.5px; line-height: 1.4; padding: 8px 10px; border-radius: 8px; box-shadow: 0 6px 18px rgba(22, 21, 43, 0.25); }
.bm-tip b { display: block; font-size: 14px; }
@media (max-width: 600px) {
  .bm-page h1 { font-size: 30px; }
  .bm-row { grid-template-columns: 1fr; gap: 2px; }
  .bm-name { text-align: left; }
  .bm-name strong, .bm-name span { display: inline; }
  .bm-name span { margin-left: 6px; }
  .bm-method div { grid-template-columns: 1fr; gap: 2px; }
  .bm-table { font-size: 12.5px; }
  .bm-table th, .bm-table td { padding-right: 8px; }
  .bm-table a { white-space: nowrap; }
  .bm-table th, .bm-table th.bm-num { white-space: normal; vertical-align: bottom; }
  .bm-table td small { white-space: normal; }
  .bm-table th:first-child, .bm-table td:first-child { position: sticky; left: 0; background: #fff; }
}
"""

SCRIPT = """
(function () {
  var tabs = document.querySelectorAll('.bm-tabs button');
  tabs.forEach(function (tab) {
    tab.addEventListener('click', function () {
      tabs.forEach(function (other) { other.setAttribute('aria-pressed', other === tab ? 'true' : 'false'); });
      document.querySelectorAll('[data-length]').forEach(function (panel) {
        panel.hidden = panel.getAttribute('data-length') !== tab.getAttribute('data-show');
      });
    });
  });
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
  document.querySelectorAll('.bm-row').forEach(function (row) {
    row.addEventListener('pointermove', function (event) { show(row, event.clientX, event.clientY); });
    row.addEventListener('pointerleave', function () { tip.hidden = true; });
    row.addEventListener('focus', function () {
      var box = row.getBoundingClientRect();
      show(row, box.left + 190, box.top + 10);
    });
    row.addEventListener('blur', function () { tip.hidden = true; });
  });
})();
"""


def e(text):
    return html.escape(str(text), quote=True)


def row_class(ours):
    return ' class="bm-ours"' if ours else ""


def bar_rows(rows):
    """rows: [(name, detail, value, label, ours, tooltip)] in drawing order; the longest bar takes 78% of the track."""
    longest = max(row[2] for row in rows)
    out = []
    for name, detail, value, label, ours, tip in rows:
        out.append(
            f'<div class="bm-row{" bm-ours" if ours else ""}" tabindex="0" data-value="{e(name)}: {e(label)}" data-tip="{e(tip)}">'
            f'<div class="bm-name"><strong>{e(name)}</strong><span>{e(detail)}</span></div>'
            f'<div class="bm-track"><div class="bm-bar" style="width:{78 * value / longest:.2f}%"></div>'
            f'<span class="bm-value">{e(label)}</span></div></div>')
    return "\n".join(out)


def page(data):
    facts, apps, rounds = data["facts"], data["apps"], data["rounds"]
    found = sentences(data)
    groups = list(data["config"]["groups"])

    panels = []
    for group in groups:
        ordered = sorted(apps, key=lambda app: app["timing"]["groups"][group]["median"])
        low, high = data["lengths"][group]
        rows = []
        for app in ordered:
            timing = app["timing"]["groups"][group]
            tip = (f"Middle of {app['timing']['rounds']} rounds; the fastest round took {wait(timing['best'])}. "
                   f"Average of three recordings of {low:.1f} to {high:.1f} seconds. {app['model']}.")
            rows.append((app["name"], f"{app['version']} · {app['model']}", timing["median"], wait(timing["median"]),
                         app.get("ours", False), tip))
        hidden = "" if group == "10" else " hidden"
        panels.append(f'<div class="bm-chart" data-length="{group}" role="group" '
                      f'aria-label="Wait after a dictation of about {GROUP_NAMES[group]}, by app"{hidden}>\n{bar_rows(rows)}\n</div>')
    tabs = "".join(f'<button type="button" data-show="{group}" aria-pressed="{"true" if group == "10" else "false"}">'
                   f'{GROUP_SHORT[group]}</button>' for group in groups)

    size_rows = [(app["name"], app["version"], app["download_mb"], megabytes(app["download_mb"]), app.get("ours", False),
                  f"Installer download. On disk the app takes {megabytes(app['installed_mb'])} and its speech model "
                  f"({app['model']}) {megabytes(app['model_mb'])}.")
                 for app in sorted(apps, key=lambda app: app["download_mb"])]

    size_table = "".join(
        f'<tr{row_class(app.get("ours"))}><td>{e(app["name"])} <small>{e(app["version"])}</small></td>'
        f'<td class="bm-num">{megabytes(app["download_mb"])}</td><td class="bm-num">{megabytes(app["installed_mb"])}</td>'
        f'<td class="bm-num">{megabytes(app["model_mb"])}<small>{e(app["model"])}</small></td>'
        f'<td><a href="{e(app["url"])}" target="_blank" rel="noopener">{e(app["license"])}</a></td></tr>'
        for app in sorted(apps, key=lambda app: app["download_mb"]))

    accuracy_table = ""
    for name, model, wrong, dictation, verdict, starred in accuracy_rows(data):
        ours = name == "WhisperMax"
        accuracy_table += (f'<tr{row_class(ours)}><td>{e(name)} <small>{e(model)}</small></td>'
                           f'<td class="bm-num">{wrong:.1f}%{"*" if starred else ""}</td>'
                           f'<td class="bm-num">{dictation:.1f}%</td><td>{e(verdict)}</td></tr>')
    heard = data["accuracy_heard"]
    heard_note = (f'* OpenWhispr returned no text for ten very quiet recordings, which count as all words wrong. On the '
                  f'{heard["clips"]} recordings it did transcribe it gets {heard["engines"]["openwhispr-ribbon-1"]["wer"]:.1f}% '
                  f'wrong, the same as WhisperMax on those recordings ({heard["engines"]["whispermax-parakeet-v2"]["wer"]:.1f}%).')

    def speed_row(name, detail, timing, ours, note=""):
        cells = "".join(f'<td class="bm-num">{wait(timing["groups"][group]["median"])}</td>' for group in groups)
        factor = "n/a" if timing["streamed"] else f'{timing["times_real_time"]:.0f}x'
        return (f'<tr{row_class(ours)}><td>{e(name)} <small>{e(detail)}{e(note)}</small></td>{cells}'
                f'<td class="bm-num">{factor}</td></tr>')

    speed_table = "".join(speed_row(app["name"], app["model"], app["timing"], app.get("ours", False))
                          for app in sorted(apps, key=lambda app: app["timing"]["groups"]["10"]["median"]))
    other_table = ""
    for name, model, timing, score in other_model_rows(data):
        note = ""
        if timing["streamed"]:
            note = ", fed at speaking speed, one round"
        other_table += speed_row(name, model, timing, False, note)
    head = "".join(f'<th class="bm-num">{GROUP_SHORT[group]}</th>' for group in groups)

    method = "".join(f"<div><dt>{e(title)}</dt><dd>{e(text)}</dd></div>" for title, text in method_points(data))
    limit_items = "".join(f"<li>{e(text)}</li>" for text in limits())
    date = long_date(facts["measured_on"])
    description = ("How long six free, open-source dictation apps for Mac take to turn speech into text, "
                   "measured on the same recordings on the same Mac.")

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Dictation speed benchmark: six free Mac apps | WhisperMax</title>
  <meta name="description" content="{e(description)}">
  <link rel="canonical" href="{SITE}">
  <link rel="icon" type="image/png" href="/favicon.png">
  <link rel="apple-touch-icon" href="/icon.png">
  <meta property="og:type" content="article">
  <meta property="og:url" content="{SITE}">
  <meta property="og:title" content="Dictation speed benchmark: six free Mac apps">
  <meta property="og:description" content="{e(description)}">
  <meta property="og:image" content="https://whispermax.app/icon.png">
  <meta name="twitter:card" content="summary">
  <link rel="stylesheet" href="/style.css">
  <style>{CSS}</style>
</head>
<body>
  <main class="wm-page bm-page">
    <div class="bm-top">
      <a href="/"><img src="/icon.png" alt="" width="32" height="32">WhisperMax</a>
      <a class="bm-get" href="/">Get the app</a>
    </div>

    <h1>How fast is free Mac dictation?</h1>
    <p class="bm-lede">{e(description)}</p>
    <p class="bm-meta">{e(facts["machine"])} · {e(facts["system"])} · {e(date)} · median of {rounds} rounds · <a href="#method">method</a> · <a href="{REPO}/tree/main/bench" target="_blank" rel="noopener">scripts and raw numbers</a></p>
    <p class="bm-own-note">We make WhisperMax, one of the six apps. So that you do not have to take our word for it, the recordings are public, the scripts are in the repository, and every number on this page can be traced to a raw result.</p>

    <section class="wm-section">
      <h2>Wait after you stop talking</h2>
      <p class="bm-sub">Time until the text is ready, in milliseconds. Lower is better.</p>
      <div class="bm-tabs" role="group" aria-label="Length of the dictation">{tabs}</div>
      {chr(10).join(panels)}
      <p class="bm-caption">From the end of a finished recording to its text, speech model already loaded, each app with its default model. Pick a dictation length above. A thousand milliseconds is one second.</p>
      <p>{e(found["ten"])}</p>
      <p>{e(found["minute"])}</p>
    </section>

    <section class="wm-section">
      <h2>Download size</h2>
      <p class="bm-sub">Size of the installer, in megabytes. Lower is better.</p>
      <div class="bm-chart" role="group" aria-label="Installer download size by app">
{bar_rows(size_rows)}
      </div>
      <p>{e(found["size"])}</p>
      <div class="bm-table-wrap"><table class="bm-table">
        <thead><tr><th>App</th><th class="bm-num">Download</th><th class="bm-num">App on disk</th><th class="bm-num">Speech model on disk</th><th>License</th></tr></thead>
        <tbody>{size_table}</tbody>
      </table></div>
    </section>

    <section class="wm-section">
      <h2>Accuracy</h2>
      <p>How many words each app gets wrong, on {data["accuracy"]["clips"]} English recordings. This depends on the speech model far more than on the app: two apps with the same model score almost the same. Lower is better.</p>
      <div class="bm-table-wrap"><table class="bm-table">
        <thead><tr><th>App</th><th class="bm-num">Words wrong, all recordings</th><th class="bm-num">Dictated messages only</th><th>Against WhisperMax</th></tr></thead>
        <tbody>{accuracy_table}</tbody>
      </table></div>
      <p class="bm-caption">{e(heard_note)}</p>
    </section>

    <section class="wm-section">
      <h2>All speed numbers</h2>
      <p class="bm-sub">Wait by dictation length, and how many times faster than speech each app works over all fifteen recordings.</p>
      <div class="bm-table-wrap"><table class="bm-table">
        <thead><tr><th>App, as it comes</th>{head}<th class="bm-num">Speed</th></tr></thead>
        <tbody>{speed_table}</tbody>
        <thead><tr><th>Other speech models</th>{head}<th class="bm-num">Speed</th></tr></thead>
        <tbody>{other_table}</tbody>
      </table></div>
      <p class="bm-caption">{e(other_models_note(data))}</p>
    </section>

    <section class="wm-section" id="method">
      <h2>How this was measured</h2>
      <dl class="bm-method">{method}</dl>
    </section>

    <section class="wm-section">
      <h2>What this does not show</h2>
      <ul class="bm-list">{limit_items}</ul>
    </section>

    <section class="wm-section">
      <h2>Run it yourself</h2>
      <p>The scripts use only Python's standard library. From the <a href="{REPO}/tree/main/bench" target="_blank" rel="noopener">bench folder</a> of the repository:</p>
      <pre class="bm-code">python3 tools/build_clips.py --fetch
python3 tools/speed.py
python3 tools/speed_report.py</pre>
      <p class="wm-note">The <a href="{REPO}/blob/main/bench/RESULTS.md" target="_blank" rel="noopener">results write-up on GitHub</a> has the same tables, how to set up each app, and the raw numbers. Found a mistake, or think your app was measured unfairly? <a href="{REPO}/issues" target="_blank" rel="noopener">Open an issue</a>.</p>
    </section>

    <footer class="wm-footer">
      <a href="/">WhisperMax</a>
      <span aria-hidden="true">·</span>
      <a href="/privacy">Privacy policy</a>
      <span aria-hidden="true">·</span>
      <a href="{REPO}/issues" target="_blank" rel="noopener">Report a problem</a>
    </footer>
  </main>
  <script>{SCRIPT}</script>
</body>
</html>
"""


# ---------------------------------------------------------------- the write-up for GitHub

def picture(name, alt):
    return (f'<picture>\n  <source media="(prefers-color-scheme: dark)" srcset="charts/{name}-dark.svg">\n'
            f'  <img alt="{html.escape(alt, quote=True)}" src="charts/{name}-light.svg" width="760">\n</picture>')


def results(data):
    facts, apps, rounds = data["facts"], data["apps"], data["rounds"]
    found = sentences(data)
    groups = list(data["config"]["groups"])
    by_wait = sorted(apps, key=lambda app: app["timing"]["groups"]["10"]["median"])

    def speed_line(name, model, timing, bold):
        mark = "**" if bold else ""
        cells = " | ".join(wait(timing["groups"][group]["median"]) for group in groups)
        factor = "n/a" if timing["streamed"] else f"{timing['times_real_time']:.0f}x"
        return f"| {mark}{name}{mark} | {model} | {cells} | {factor} |"

    header = ("| App | Speech model | " + " | ".join(GROUP_SHORT[group] for group in groups) + " | Speed |\n"
              "| --- | --- | " + " | ".join("---:" for _ in groups) + " | ---: |")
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
        f"{wrong:.1f}%{'*' if starred else ''} | {dictation:.1f}% | {verdict} |"
        for name, model, wrong, dictation, verdict, starred in accuracy_rows(data))
    heard = data["accuracy_heard"]
    method = "\n".join(f"- **{title}.** {text}" for title, text in method_points(data))
    limit_lines = "\n".join(f"- {text}" for text in limits())
    load = [value for app in apps for value in (app["timing"]["load"] or [])]

    return f"""# Results: six free dictation apps for Mac

How long six free, open-source dictation apps for Mac take to turn speech into text, measured on the
same recordings on the same Mac. The same results, with charts you can switch between dictation
lengths, are at <{SITE}>.

We make WhisperMax, one of the six. Everything here can be checked: the recordings are public, the
scripts are in this folder, and the raw numbers are in `results/`.

{facts["machine"]} · {facts["system"]} · {long_date(facts["measured_on"])} · median of {rounds} rounds

## Wait after you stop talking

{picture("wait-10s", "Bar chart: time until the text is ready after a 10-second dictation, for six apps")}

*Time from the end of a finished 10-second recording to its text, speech model already loaded, each app
with its default model. Lower is better.*

{found["ten"]}

{found["minute"]}

Wait by dictation length. "Speed" is how many times faster than speech the app works over all fifteen
recordings.

{header}
{speed_lines}

Other speech models in the same apps:

{header}
{other_lines}

{other_models_note(data)}

## Download size

{picture("download", "Bar chart: installer download size of six apps")}

*Size of the installer each project publishes for Apple silicon. Lower is better.*

{found["size"]}

| App | Version | Download | App on disk | Speech model on disk | License |
| --- | --- | ---: | ---: | ---: | --- |
{size_lines}

## Accuracy

How many words each app gets wrong on {data["accuracy"]["clips"]} English recordings
({data["accuracy"]["reference_words"]:,} words). This depends on the speech model far more than on the
app: two apps with the same model score almost the same. Lower is better.

| App | Speech model | Words wrong, all recordings | Dictated messages only | Against WhisperMax |
| --- | --- | ---: | ---: | --- |
{accuracy_lines}

\\* OpenWhispr returned no text for ten very quiet recordings, which count as all words wrong. On the
{heard["clips"]} recordings it did transcribe it gets {heard["engines"]["openwhispr-ribbon-1"]["wer"]:.1f}% wrong, the same as
WhisperMax on those recordings ({heard["engines"]["whispermax-parakeet-v2"]["wer"]:.1f}%).

All 23 engine settings that were scored, with confidence ranges and the score per recording set, are in
[`results/summary/accuracy-en.json`](results/summary/accuracy-en.json); Russian is in
[`results/summary/accuracy-ru.json`](results/summary/accuracy-ru.json).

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

- [`results/speed-v1/runs.jsonl`](results/speed-v1/runs.jsonl): every recording in every round, with the load at the time.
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
python3 tools/publish.py               # this file, the charts and the web page
```

How each app has to be installed and set up is in the notes of the `engines-*.json` files and at the
top of the scripts in `tools/`. Found a mistake, or think an app was measured unfairly?
[Open an issue]({REPO}/issues).
"""


def main():
    data = gather()
    write_charts(data)
    summary = os.path.join(BENCH, "results", "summary")
    os.makedirs(summary, exist_ok=True)
    with open(os.path.join(summary, "speed.json"), "w", encoding="utf-8") as handle:
        json.dump(data["speed"], handle, indent=1)
        handle.write("\n")
    with open(os.path.join(BENCH, "RESULTS.md"), "w", encoding="utf-8") as handle:
        handle.write(results(data))
    with open(os.path.join(os.path.dirname(BENCH), "docs", "benchmark.html"), "w", encoding="utf-8") as handle:
        handle.write(page(data))
    for app in sorted(data["apps"], key=lambda app: app["timing"]["groups"]["10"]["median"]):
        print(f"{app['name']:12s} 10 s: {wait(app['timing']['groups']['10']['median']):>8s}   "
              f"1 min: {wait(app['timing']['groups']['60']['median']):>8s}   rounds {app['timing']['rounds']}")
    print("Wrote docs/benchmark.html, RESULTS.md, charts/ and results/summary/speed.json")


if __name__ == "__main__":
    main()
