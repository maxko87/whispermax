# Speech-to-text benchmark

This folder measures how well a speech engine turns recordings into text, so that several
engines and dictation apps can be compared on the same recordings.

The results of comparing six free dictation apps for Mac are in [RESULTS.md](RESULTS.md) and at
<https://whispermax.app/benchmark>.

It answers two questions per engine:

- **How many words does it get wrong?** This is the word error rate (WER): the number of wrong,
  missing and extra words, divided by the number of words that were really said. 5% means one
  mistake every twenty words. Lower is better.
- **How fast is it?** Seconds per clip, and the real-time factor (RTF): processing time divided
  by the length of the audio. 0.1 means ten times faster than the speech itself.

This is the scoring core only. It does not record audio and it does not contain a speech
engine. You bring recordings with the correct text, and a command line for each engine.

## What you need

Python 3.9 or newer, which comes with Apple's developer tools as `python3`. Nothing to install:
only the Python standard library is used. Run every command below from inside this `bench/` folder.

## What is in here

| File | What it does |
| --- | --- |
| `normalize.py` | Cleans text before comparing, so "It's 3 PM." and "it is three p.m." count as the same. |
| `wer.py` | Counts wrong, missing and extra words and characters, and works out the rates and their uncertainty. |
| `manifest.py` | Reads the list of clips. |
| `run_engine.py` | Runs one engine over all clips and saves what it wrote and how long it took. |
| `report.py` | Reads everything saved and prints the comparison table. |
| `engines.json` | The engines you can run, each as a command line. Has ready-made entries for WhisperMax. |
| `make_smoke_clips.py` | Makes five tiny test clips with the Mac's computer voice. |
| `clips/smoke/` | The manifest for those five clips and two fake engines used to try the tools. The audio files themselves are not stored in the repository; the script above makes them. |
| `clips/manifest.jsonl` | Your real clip list. Not there yet: you create it (see step 1). |
| `results/` | One file per engine with its answers. Created when you run an engine. |
| `tests/` | Checks for the cleaning, counting and timing code. |
| `RESULTS.md` | The published comparison of six free dictation apps: speed, size and accuracy, with the method. |
| `speed.json` | The timed run: which recordings are timed and the command that runs each app. |
| `tools/speed.py` | Runs the timed rounds, apps taking turns, and saves every time to `results/speed-v1/runs.jsonl`. |
| `tools/speed_report.py` | The fastest and middle time per app and dictation length, as a table. |
| `tools/compare.py` | Word error rates of all finished engines on the same clips, with a paired test against one of them. |
| `apps.json` | Versions, download sizes, sizes on disk and licenses of the six apps. |
| `tools/publish.py` | Writes `RESULTS.md`, the charts in `charts/` and the page at whispermax.app/benchmark from the measured numbers. |

## Check that it works

```bash
python3 -m unittest discover -s tests
```

Then try the whole chain on the five test clips. Make the clips first (this writes files and plays
no sound). The "engines" here are fakes that just print a prepared, slightly wrong answer, so
nothing heavy runs:

```bash
python3 make_smoke_clips.py
python3 run_engine.py fake       --engines clips/smoke/engines.json --manifest clips/smoke/manifest.jsonl --results-dir results/smoke
python3 run_engine.py fake-noisy --engines clips/smoke/engines.json --manifest clips/smoke/manifest.jsonl --results-dir results/smoke
python3 report.py --manifest clips/smoke/manifest.jsonl --results-dir results/smoke --by-tag
```

You should see `fake` at 7.5% WER (3 mistakes in 40 words) and `fake-noisy` at 12.5% (5 in 40).
The times will differ on your Mac.

## Step 1: list your recordings

Put your recordings anywhere under `bench/` (for example `clips/`) and describe them in
`clips/manifest.jsonl`, one clip per line:

```json
{"id": "note-01", "audio": "clips/note-01.wav", "text": "Send me the report by 3 PM.", "language": "en", "tags": ["quiet room"], "seconds": 1.95}
```

- `id`: a short name, different for every clip.
- `audio`: where the recording is, starting from the `bench/` folder.
- `text`: the reference, meaning exactly what was said. Write it the way you would want it
  typed. Getting this right matters more than anything else: a typo here is charged to every engine.
- `language`: a language code such as `en` or `ru`. It decides how the text is cleaned.
- `tags`: any labels you want to split results by later ("numbers", "noisy", "long"). May be `[]`.
- `seconds`: how long the recording is. `afinfo clips/note-01.wav | grep duration` tells you.

Give every engine the same file. 16 kHz mono WAV is what speech engines work with inside, and
this makes one from any recording:

```bash
afconvert -f WAVE -d LEI16@16000 -c 1 original.m4a clips/note-01.wav
```

## Step 2: describe each engine

An engine is a command line that takes a recording and prints the text. Add it to
`engines.json` under a name of your choice:

```json
"my-engine": {
  "command": "some-tool --file {audio}",
  "note": "Anything you want to remember about it."
}
```

`{audio}` is replaced by the full path of each recording. `{id}` and `{language}` are also
available. Do not put quotes around them; that is done for you. The command runs from `bench/`.

Optional settings:

- `transcript_regex`: for tools that print other lines too. A pattern that finds the text; if
  it has brackets, the bracketed part is the text. All matches are joined, so it also works
  for tools that print the text over several lines.
- `seconds_regex`: a pattern that finds the processing time the tool reports about itself.
  Without it, speed is measured with a stopwatch around the whole command, which includes
  starting the tool and loading its model. For a tool that loads a large model each time, the
  stopwatch mostly measures the loading.
- `languages`: for example `["en"]`. Clips in other languages are skipped for this engine.
- `timeout`: how many seconds to wait for one clip before giving up (120 if not set).
- `batch_command` and `batch_start`: for tools that accept several recordings in one command, so
  the model is loaded once instead of once per clip (see `--batch` in step 3). `batch_command` is
  the command with `{audios}` in it: all recordings of the batch, quoted for you, separated by
  spaces. `batch_start` is a pattern that finds where the tool starts printing about one
  recording; `{name}` in it stands for that recording's file name. What the tool printed from
  there up to the next recording is read with the two patterns above.

The WhisperMax entries are already there. They need the app built first (`swift build -c release`
in the folder above) and the chosen model already downloaded by the app; with a model that is
missing, the command starts downloading it (450 MB to 1.6 GB). They use both patterns:
WhisperMax prints a few status lines, then for each recording one line with its name and times
and one line starting with an arrow that holds the text. This is what one command prints for
two recordings, with a few more loading lines left out (the `50%` lines come from loading a
model that is already there, not from a download):

```
  50%
  50%
Loaded parakeet-tdt-0.6b-v2 in 0.5s
smoke-01.wav	2.5s audio	0.09s to transcribe	speech=1.8s
  → The quick brown fox jumps over the lazy dog.
smoke-02.wav	2.0s audio	0.10s to transcribe	speech=1.6s
  → Send me the report by 3 p.m.
```

The time it reports is for transcribing alone. Loading the model is extra, once per command:
on a busy M1 Max about 1 second for Parakeet and 3 to 10 seconds for Whisper, against 0.1 and
1 second to transcribe a short clip. So run the WhisperMax entries with `--batch`. The very first command
after the app is rebuilt takes about half a minute longer, once per model, while macOS prepares
the model for the new program; run one clip and throw it away before timing anything.

## Step 3: run an engine

```bash
python3 run_engine.py whispermax-parakeet-v2
```

This goes through every clip, shows each answer as it arrives, and adds one line per clip to
`results/whispermax-parakeet-v2.jsonl`, which looks like this (made-up numbers):

```json
{"engine": "whispermax-parakeet-v2", "clip": "note-01", "hypothesis": "Send me the report by 3 PM.", "seconds": 1.84, "audio_seconds": 1.95, "date": "2026-12-21T12:00:00-08:00", "engine_seconds": 0.08}
```

`hypothesis` is what the engine wrote. `seconds` is the stopwatch time; `engine_seconds` is the
time the tool reported, when `seconds_regex` is set.

- **It can be stopped and continued.** Run the same command again and it skips clips that are
  already done and retries the ones that failed. `--force` runs everything again.
- `--repeat 3` runs each clip three times and saves the middle time, for steadier speed numbers.
- `--batch 50` gives the engine up to 50 clips in one command, for engines that have
  `batch_command` and `batch_start` (the WhisperMax entries do). The answers are the same as with
  one clip per command; the run is several times shorter because the model is loaded once per
  50 clips. In a batch the stopwatch cannot time a single clip, so `seconds` is an even share of
  the whole command and `batch` says how many clips shared it; `engine_seconds` is still the
  tool's own time for that clip. If the command stops partway (one recording it cannot read
  ends a WhisperMax command), the clips it did not finish are run one at a time. Does not
  combine with `--repeat`; for WhisperMax add `--runs 3` to `batch_command` instead.
- `--timeout 60` overrides how long to wait for one clip.
- A clip that crashes, times out, or whose output does not contain the pattern is saved as
  failed, not as an empty answer, and is retried next time.

## Step 4: make the report

```bash
python3 report.py
```

prints a table you can paste anywhere that understands Markdown. This one is from the test clips:

```
| engine | clips | WER | 95% CI | CER | median s | p90 s | RTF | timed by |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| fake | 5/5 | 7.5% | 2.4-12.8% | 5.3% | 0.06 | 0.19 | 0.043 | stopwatch |
| fake-noisy | 5/5 | 12.5% | 4.9-19.0% | 9.5% | 0.05 | 0.05 | 0.021 | engine |
```

- `clips`: how many clips were scored, out of how many are in the manifest.
- `WER`: word error rate over all scored clips together.
- `95% CI`: the range the true WER most likely lies in. With few clips it is wide. If two
  engines' ranges overlap a lot, the data does not show which one is better.
- `CER`: the same as WER but counted in letters. It is gentler on small slips ("jumps" versus
  "jumped" is one wrong word but only two letters).
- `median s`, `p90 s`: the typical time per clip, and the time nine clips in ten stay under.
- `RTF`: all processing time divided by all audio time.
- `timed by`: `engine` if the times come from the tool itself, `stopwatch` if they are the
  time of the whole command. Only compare speed between rows that say the same thing here.

Options:

- `--by-tag` adds one table per tag.
- `--common` only scores clips that every engine finished. Use it when some engines have
  failed or skipped clips, so all are judged on exactly the same recordings.
- `--engines a,b` only shows these engines. `--language en` only uses clips in that language.
- `--json report.json` also writes all numbers, including the split by tag, to a file a web
  page can load.

Failed and missing clips are never scored silently: they are listed under the table.

## How the scoring works

1. **Both texts are cleaned** (`normalize.py`). For English: lower case, punctuation removed,
   "um" and "uh" dropped, contractions written out ("don't" becomes "do not"), and numbers
   brought to one form ("three" and "3", "one thousand" and "1,000", "twenty first" and "21st",
   "nineteen ninety nine" and "1999", "five dollars" and "$5", "3:30" and "three thirty").
   For other languages only case, punctuation and spacing are cleaned; for Russian "ё" is also
   written as "е". The exact rules, and the list of things that are **not** handled (fractions,
   "three o'clock" versus "3:00", "the nineties" versus "the 90s", British versus American
   spelling and more), are at the top of `normalize.py`.
2. **The words are lined up** (`wer.py`) in the way that needs the fewest changes, and each
   change is counted as a wrong word (substitution), a missing word (deletion) or an extra
   word (insertion).
3. **The rate for a set of clips** is all mistakes divided by all reference words. It is not the
   average of the per-clip rates, so a long clip weighs more than a short one.
4. **The 95% range** comes from redrawing the clips at random 1000 times and seeing how much
   the rate moves. The random draws always start the same way, so the same data gives the same
   range every time.

To see how one pair of texts is cleaned and scored:

```bash
python3 wer.py "It's 3 PM, send the report." "it is three p.m. send a report"
```

## Known limits

- The English number rules cover everyday cases, not everything. Read the list in
  `normalize.py` before trusting a small difference between engines on clips full of numbers.
- Languages other than English get no number or contraction handling. Languages written
  without spaces (Chinese, Japanese, Thai) are not split into words, so only CER means
  anything for them.
- The 95% range is worked out per engine. It does not directly answer "is engine A better
  than engine B on these clips"; that needs a comparison clip by clip, which is not built yet.
- A clip with an empty reference (silence) has no error rate of its own, but any words an
  engine makes up for it are counted in the overall rate.
- Counting gets slow for very long clips: the work grows with the square of the text length.
  Clips up to a minute or two are fine.
- The WhisperMax `--transcribe` mode always tells the Whisper models that the speech is
  English, so those entries only run English clips. Parakeet v3 detects the language itself.
- The WhisperMax `--transcribe` mode is close to live dictation but not the same. It prints the
  text after the app's cleanup ("um" and "uh" removed, a stuttered word written once), so the
  score is for the app, not for the bare model. It skips two things dictation does: dictation
  does not transcribe a recording without speech at all and drops the stock phrases Whisper
  makes up from near silence, and dictation cuts a recording longer than 20 seconds into pieces
  while this mode hands the whole file to the model.
- WhisperMax prints its times in hundredths of a second. Parakeet needs about 0.1 seconds for a
  short clip, so its time per clip is only good to about a tenth of itself; compare totals over
  many clips, not single clips.
- The Apple Speech entry says "engine" under "timed by" like the others, but its time is the
  wait for the text after the audio ended, with the audio fed in at speaking speed. Its RTF
  means nothing, and its seconds only compare with the other rows as "how long after the last
  word", not as processing time.
- The stopwatch time includes starting the tool. Use `seconds_regex` whenever a tool reports
  its own time.
- The test clips are computer speech. They check the tools, not any engine.
