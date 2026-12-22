# MicDrop Bench

Which Mac dictation app is the best? Seven apps, ranked on speed and accuracy. WhisperMax has the best score, 82 out of 100.

**Speed: the wait after a 10-second dictation**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="charts/micdrop-dark.svg">
  <img alt="Bar chart: how long seven dictation apps make you wait after a 10-second dictation, with a blink for scale" src="charts/micdrop-light.svg" width="760">
</picture>

- **Score: 82 out of 100: WhisperMax comes first.** Half speed, half accuracy. MacParakeet is next with 71. The paid apps: Superwhisper 63 and Wispr Flow 52.
- **Speed: 5x faster than the $15/mo app.** WhisperMax has your text ready in 106 ms, Wispr Flow in 547 ms in our own daily use. WhisperMax is the fastest free app at every length we timed.
- **Accuracy: 6.1% of words wrong with WhisperMax.** The five free apps here are close, at 6.0% to 7.0%.

<table>
<thead>
<tr><th rowspan="2" align="left">App</th><th colspan="1">Overall</th><th colspan="4">Latency after a dictation of</th><th colspan="1">Accuracy</th></tr>
<tr><th align="right">Score</th><th align="right">10&nbsp;s</th><th align="right">20&nbsp;s</th><th align="right">1&nbsp;min</th><th align="right">Average</th><th align="right">Words&nbsp;wrong</th></tr>
</thead>
<tbody>
<tr><td><b>WhisperMax</b>&nbsp;1.1.0<br><sub>Parakeet v2</sub></td><td align="right"><b>82</b></td><td align="right"><b>106&nbsp;ms</b></td><td align="right"><b>140&nbsp;ms</b></td><td align="right"><b>358&nbsp;ms</b></td><td align="right"><b>182&nbsp;ms</b></td><td align="right">6.1%</td></tr>
<tr><td>MacParakeet&nbsp;0.8.10<br><sub>Parakeet v3</sub></td><td align="right">71</td><td align="right">124&nbsp;ms</td><td align="right">206&nbsp;ms</td><td align="right">378&nbsp;ms</td><td align="right">213&nbsp;ms</td><td align="right">6.7%</td></tr>
<tr><td>OpenWhispr&nbsp;1.12.7<br><sub>Ribbon 1</sub></td><td align="right">66</td><td align="right">124&nbsp;ms</td><td align="right">226&nbsp;ms</td><td align="right">611&nbsp;ms</td><td align="right">271&nbsp;ms</td><td align="right"><b>6.0%</b></td></tr>
<tr><td>FluidVoice&nbsp;1.6.15<br><sub>Parakeet v3</sub></td><td align="right">65</td><td align="right">112&nbsp;ms</td><td align="right">202&nbsp;ms</td><td align="right">556&nbsp;ms</td><td align="right">243&nbsp;ms</td><td align="right">7.0%</td></tr>
<tr><td>Superwhisper&nbsp;($8.49/mo)<br><sub>3.9.1, S1 Voice, cloud</sub></td><td align="right">63*</td><td align="right">410&nbsp;ms*</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">6.6%*</td></tr>
<tr><td>Hex&nbsp;3.9.1<br><sub>Parakeet Unified + clean-up</sub></td><td align="right">57</td><td align="right">161&nbsp;ms</td><td align="right">271&nbsp;ms</td><td align="right">724&nbsp;ms</td><td align="right">322&nbsp;ms</td><td align="right">6.7%</td></tr>
<tr><td>Wispr&nbsp;Flow&nbsp;($15/mo)<br><sub>1.6.1898, cloud</sub></td><td align="right">52*</td><td align="right">547&nbsp;ms*</td><td align="right">727&nbsp;ms*</td><td align="right">871&nbsp;ms*</td><td align="right">655&nbsp;ms*</td><td align="right">2.7&nbsp;to&nbsp;8.7%*</td></tr>
</tbody>
</table>

Score: half speed, half accuracy, out of 100. In the other columns lower is better. The best of the five free apps here is in bold. Words wrong is on 30 dictated messages. \* Speed: Wispr Flow from 166 of our own dictations on the same Mac, Superwhisper from its website (cloud model; its on-Mac model is faster). Words wrong: Wispr Flow is 2.7% in Wispr's test and 8.7% in Superwhisper's. Superwhisper is 6.6% in its own, where WhisperMax's speech model gets 10.4%.

We make WhisperMax, one of the five free apps. Everything here can be checked: the recordings are public, the
scripts are in this folder, and the raw numbers are in `results/`. The same results as a web page are at <https://whispermax.app/micdrop>.

MacBook Pro, Apple M1 Max, 32 GB · macOS 26.7.3 · December 22, 2026 · median of 10 rounds

## How the score works

The score is the average of two numbers, speed and accuracy, each out of 100. The best app at something gets 100 for it. An app that takes twice as long, or gets twice as many words wrong, gets 50.

Speed is the average latency. Superwhisper publishes a figure for about 10 seconds only, so it is compared at that length. Accuracy is the share of words wrong in the dictated messages. The paid apps are scored by how they did against WhisperMax's speech model in Superwhisper's test: Wispr Flow 8.7% and Superwhisper 6.6%, against 10.4%.

| App | Speed | Accuracy | Score |
| --- | ---: | ---: | ---: |
| **WhisperMax** | 100 | 63 | 82 |
| MacParakeet | 85 | 57 | 71 |
| OpenWhispr | 67 | 64 | 66 |
| FluidVoice | 75 | 55 | 65 |
| Superwhisper | 26 | 100 | 63 |
| Hex | 56 | 57 | 57 |
| Wispr Flow | 28 | 76 | 52 |

We make WhisperMax and picked the half-and-half split. WhisperMax stays first as long as accuracy counts for no more than 67% of the score.

## Every latency number

After a 20-second dictation, WhisperMax has the text ready in 140 ms; the other four take 202 ms to 271 ms. The apps spread out on long dictations. After a minute of speech the wait runs from 358 ms (WhisperMax) to 724 ms (Hex). WhisperMax is the fastest at every length tested. Short dictations are close: after 10 seconds all five apps have the text ready in 106 ms to 161 ms, a gap of 55 ms, less than a blink.

Latency by dictation length, for every length that was timed. "Average" is over all fifteen
recordings, and "Faster than speech" is how many times faster than speech that works out to.

| App | Speech model | 5 s | 10 s | 20 s | 30 s | 1 min | Average | Faster than speech |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **WhisperMax 1.1.0** | Parakeet v2 | 85 ms | 106 ms | 140 ms | 219 ms | 358 ms | 182 ms | 134x |
| FluidVoice 1.6.15 | Parakeet v3 | 96 ms | 112 ms | 202 ms | 253 ms | 556 ms | 243 ms | 100x |
| MacParakeet 0.8.10 | Parakeet v3 | 94 ms | 124 ms | 206 ms | 263 ms | 378 ms | 213 ms | 114x |
| OpenWhispr 1.12.7 | Ribbon 1 | 106 ms | 124 ms | 226 ms | 286 ms | 611 ms | 271 ms | 90x |
| Hex 3.9.1 | Parakeet Unified + clean-up | 104 ms | 161 ms | 271 ms | 352 ms | 724 ms | 322 ms | 75x |

Other speech models in the same apps:

| App | Speech model | 5 s | 10 s | 20 s | 30 s | 1 min | Average | Faster than speech |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| WhisperMax | Parakeet v3 | 83 ms | 105 ms | 184 ms | 242 ms | 468 ms | 216 ms | 112x |
| WhisperMax | Apple Speech (fed at speaking speed, one round) | 113 ms | 150 ms | 137 ms | 333 ms | 327 ms | 212 ms | n/a |
| Hex | Whisper Turbo + clean-up | 643 ms | 682 ms | 726 ms | 771 ms | 1.80 s | 925 ms | 26x |
| WhisperMax | Whisper Turbo | 816 ms | 1.03 s | 1.29 s | 1.42 s | 3.28 s | 1.57 s | 15x |

Whisper models are slower than Parakeet models in both apps that offer them. On our 20 Russian recordings Whisper Turbo got about 3% of words wrong and Parakeet v3 5.6%. Apple Speech, built into macOS, works while you talk, so little is left to do when you stop; it was the least accurate option in the accuracy test.

## Sizes and licenses

| App | Version | Download | App on disk | Speech model on disk | License |
| --- | --- | ---: | ---: | ---: | --- |
| **[WhisperMax](https://github.com/maxko87/whispermax)** | 1.1.0 | 3.5 MB | 6.9 MB | 464 MB (Parakeet v2) | MIT |
| [Hex](https://github.com/anomalyco/hex) | 3.9.1 | 50 MB | 123 MB | 802 MB (Parakeet Unified + clean-up) | MIT |
| [FluidVoice](https://github.com/altic-dev/FluidVoice) | 1.6.15 | 83 MB | 219 MB | 483 MB (Parakeet v3) | GPL-3.0 |
| [MacParakeet](https://github.com/moona3k/macparakeet) | 0.8.10 | 181 MB | 442 MB | 483 MB (Parakeet v3) | GPL-3.0 |
| [OpenWhispr](https://github.com/OpenWhispr/openwhispr) | 1.12.7 | 374 MB | 943 MB | 636 MB (Ribbon 1) | MIT |

## Accuracy

How many words each app gets wrong on 110 English recordings
(4,035 words). This depends on the speech model far more than on the
app: two apps with the same model score almost the same. Lower is better.
On all recordings, Hex, FluidVoice and MacParakeet are within chance of WhisperMax; OpenWhispr is clearly less accurate.

| App | Speech model | Words wrong, all recordings | Dictated messages only |
| --- | --- | ---: | ---: |
| MacParakeet | Parakeet v3 | 7.4% | 6.7% |
| **WhisperMax** | Parakeet v2 | 7.5% | 6.1% |
| FluidVoice | Parakeet v3 | 7.9% | 7.0% |
| Hex | Parakeet Unified + clean-up | 8.0% | 6.7% |
| OpenWhispr | Ribbon 1 | 12.8%* | 6.0% |

\* OpenWhispr returned no text for ten very quiet recordings, which count as all words wrong. On the 100 recordings it did transcribe it gets 7.7% wrong, the same as WhisperMax on those recordings (7.7%).

All 23 engine settings that were scored, with confidence ranges and the score per recording set, are in
[`results/summary/accuracy-en.json`](results/summary/accuracy-en.json); Russian is in
[`results/summary/accuracy-ru.json`](results/summary/accuracy-ru.json).

## Paid apps

Their numbers come from two places: the waits Wispr Flow saved while we used it every day on the same Mac, and the published tests linked below. Prices: Wispr Flow $15 a month and Superwhisper $8.49 a month; both also have a limited free plan.

Our own waits with Wispr Flow (median): 471 ms for about 5 seconds, 547 ms for about 10 seconds, 727 ms for about 20 seconds, 661 ms for about 30 seconds and 871 ms for about 1 minute. These are 166 real dictations from the 30 days to December 20, 2026, not test recordings, and the wait is the one Wispr Flow records itself, with the trip to its servers and its clean-up of the text. Over our whole history since October the figure for about 10 seconds was lower, 473 ms. The medians are in
[`results/summary/wispr-flow-history.json`](results/summary/wispr-flow-history.json), worked out by
[`tools/flow_history.py`](tools/flow_history.py), which reads only the timing columns.

Each group below is one published test.

[Published by Superwhisper](https://superwhisper.com/benchmarks): average of eight sets of recordings; latency on clips of 8 to 15 seconds.

| App | How | Latency | Words wrong |
| --- | --- | ---: | ---: |
| Superwhisper (paid) | S1 Voice, cloud | 0.41 s | 6.6% |
| Superwhisper (paid) | Parakeet v3, on an Apple M4 | 0.07 s | 10.7% |
| Superwhisper (paid) | Parakeet v2, on an Apple M4 | 0.06 s | 10.4% |
| Wispr Flow (paid) | cloud, clean-up off, August 2026 | 1.28 s | 8.7% |

[Published by the maker of Purr, a free dictation app](https://purr.arunbrahma.com/compare): everyday speech; latency from letting go of the key to the text.

| App | How | Latency | Words wrong |
| --- | --- | ---: | ---: |
| Purr | on the Mac | 0.22 s | 3.8% |
| Wispr Flow | free plan, cloud | 0.63 s | 3.4% |
| Superwhisper | free plan, on the Mac | 1.30 s | 9.0% |

[Published by Wispr, reported by 9to5Mac](https://9to5mac.com/2026/11/25/wispr-flow-improves-dictation-accuracy-with-new-canto-2-speech-to-text-model/): Wispr's own test on English dictations.

| App | How | Latency | Words wrong |
| --- | --- | ---: | ---: |
| Wispr Flow (paid) | cloud, Canto-2, November 2026 | – | 2.7% |

In Superwhisper's test, both paid cloud services got fewer words wrong than Parakeet v2, the speech model WhisperMax uses: 6.6% and 8.7% against 10.4%. In return your audio goes to a server, and the wait includes the trip over the network. Superwhisper can also run Parakeet on the Mac, and is then about as fast as the free apps.

The sources disagree about Wispr Flow. Its own 2.7% is for English with Canto-2, its newest speech model; the 8.7% is from before that model, on harder recordings. The 1.28 s was measured in late August 2026; Wispr Flow switched to a new speech model on September 3 and says it aims for under 0.7 s. The 0.63 s and our own waits fit that better. ([Wispr Flow's own account](https://wisprflow.ai/canto-1-results))

## How this was measured

- **Machine.** MacBook Pro, Apple M1 Max, 32 GB, macOS 26.7.3, on mains power, December 22, 2026. One Mac only; a newer chip is faster for every app.
- **Apps.** The version of each app that Homebrew installed on December 21, 2026, which comes from the project's own download, and WhisperMax's newest release. Each app runs the speech model it picks or recommends on first run, with its default settings. Versions and models are in the tables.
- **Recordings.** Fifteen public recordings of English speech: three each of about 5, 10, 20 and 30 seconds and one minute (4.6 to 5.7 s, 10.6 to 12.1 s, 20.8 to 23.4 s, 26.7 to 29.9 s, 50.8 to 59.5 s). The 10-second and longer ones are people dictating messages for apps such as Slack, Notion and Mail, some whispered or with fan noise. All are 16 kHz mono files, the same files for every app.
- **What the clock measures.** From handing an app a finished recording to getting its text back, with the speech model already loaded, as it is while a dictation app sits in the menu bar. Loading the model and the first, slower recognition after loading are left out for every app.
- **Rounds.** 10 rounds. In each round every app gets all fifteen recordings, and the apps take turns in an order that shifts by one place per round, so that whatever else the Mac is doing falls on all of them. The number shown for a recording is the middle (median) of its 10 times, and the three recordings of a length are then averaged. Times barely moved between rounds; every single time is in the raw data. The Whisper models got 5 rounds and Apple Speech one, because they take longer.
- **How each app was run.** Without its microphone, through the most direct route to its own speech engine: WhisperMax through its file mode; Hex through its windowless helper, including its default clean-up step; MacParakeet through the command-line tool inside the app; FluidVoice and OpenWhispr through the local interface of the running app. For those last two the time includes the app reading the audio file, which their interface does not report separately. macOS slows FluidVoice about thirty-fold once it has idled in the background for a minute (App Nap); that does not happen while an app records, so it was switched off for FluidVoice during the run.
- **Accuracy.** Word error rate on 110 English recordings (4,035 words) from five public sets: dictated messages, read books, read sentences, earnings calls and accented conversation. Text is normalized in the style of OpenAI's Whisper evaluation, so punctuation and capital letters do not count. Whether an app's gap to WhisperMax is larger than chance was checked with a paired bootstrap over the recordings.

The test Mac was not idle: its one-minute load average was between 12 and 24 during the run
(it has 10 processor cores). The times still barely moved from round to round. The fastest round,
for comparison with the middle one shown above:

| App | 5 s | 10 s | 20 s | 30 s | 1 min |
| --- | ---: | ---: | ---: | ---: | ---: |
| WhisperMax | 82 ms | 96 ms | 133 ms | 209 ms | 341 ms |
| FluidVoice | 90 ms | 107 ms | 194 ms | 244 ms | 532 ms |
| MacParakeet | 88 ms | 115 ms | 199 ms | 251 ms | 360 ms |
| OpenWhispr | 101 ms | 118 ms | 216 ms | 274 ms | 589 ms |
| Hex | 99 ms | 155 ms | 261 ms | 331 ms | 688 ms |

## What this does not show

- This is not the whole trip from key press to pasted text. Starting the microphone, catching the last syllable and typing into the front app are not timed, and they differ between apps. No app's microphone path was used.
- Start-up time, memory use and battery use are not measured.
- The recordings are transcribed one right after another, so every app's speech engine stays warm. In real use the chip idles between dictations and the first moments of the next one are slower, for every app.
- WhisperMax also transcribes at each pause while you are still talking, so after a long dictation there is less left to do when you stop. Other apps may do similar things. This benchmark gives every app the whole recording at once.
- Hex cuts recordings longer than 30 seconds into pieces, and in the accuracy run it lost parts of three long ones.
- OpenWhispr returned no text for the ten quietest accuracy recordings (it treats very quiet audio as silence), which is where its higher error rate comes from. A real microphone is louder than those recordings.
- This is a selection of dictation apps, not every one there is for the Mac.
- Fifteen recordings and one Mac. Differences of a few dozen milliseconds between apps are smaller than you can feel.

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
[Open an issue](https://github.com/maxko87/whispermax/issues).
