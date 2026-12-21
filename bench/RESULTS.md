# Results: six free dictation apps for Mac

How long six free, open-source dictation apps for Mac take to turn speech into text, measured on the
same recordings on the same Mac. The same results as a web page are at <https://whispermax.app/benchmark>.

<table>
<thead>
<tr><th rowspan="2" align="left">App</th><th colspan="4">Latency after dictation</th><th colspan="2">Accuracy (words wrong)</th><th colspan="1">Size</th></tr>
<tr><th align="right">10&nbsp;s</th><th align="right">20&nbsp;s</th><th align="right">1&nbsp;min</th><th align="right">Average</th><th align="right">All&nbsp;recordings</th><th align="right">Dictated&nbsp;messages</th><th align="right">Download</th></tr>
</thead>
<tbody>
<tr><td><b>WhisperMax</b>&nbsp;1.0.8<br><sub>Parakeet v2</sub></td><td align="right"><b>103&nbsp;ms</b></td><td align="right"><b>139&nbsp;ms</b></td><td align="right"><b>367&nbsp;ms</b></td><td align="right"><b>209&nbsp;ms</b></td><td align="right">7.5%</td><td align="right">6.1%</td><td align="right"><b>3.5&nbsp;MB</b></td></tr>
<tr><td>FluidVoice&nbsp;1.6.15<br><sub>Parakeet v3</sub></td><td align="right">114&nbsp;ms</td><td align="right">206&nbsp;ms</td><td align="right">570&nbsp;ms</td><td align="right">250&nbsp;ms</td><td align="right">7.9%</td><td align="right">7.0%</td><td align="right">83&nbsp;MB</td></tr>
<tr><td>OpenWhispr&nbsp;1.12.7<br><sub>Ribbon 1</sub></td><td align="right">125&nbsp;ms</td><td align="right">226&nbsp;ms</td><td align="right">619&nbsp;ms</td><td align="right">272&nbsp;ms</td><td align="right">12.8%*</td><td align="right">6.0%</td><td align="right">374&nbsp;MB</td></tr>
<tr><td>MacParakeet&nbsp;0.8.10<br><sub>Parakeet v3</sub></td><td align="right">126&nbsp;ms</td><td align="right">205&nbsp;ms</td><td align="right">385&nbsp;ms</td><td align="right">214&nbsp;ms</td><td align="right">7.4%</td><td align="right">6.7%</td><td align="right">181&nbsp;MB</td></tr>
<tr><td>Handy&nbsp;0.10.3<br><sub>Parakeet Unified</sub></td><td align="right">142&nbsp;ms</td><td align="right">253&nbsp;ms</td><td align="right">662&nbsp;ms</td><td align="right">292&nbsp;ms</td><td align="right"><b>6.8%</b></td><td align="right"><b>5.0%</b></td><td align="right">15&nbsp;MB</td></tr>
<tr><td>Hex&nbsp;3.9.1<br><sub>Parakeet Unified + clean-up</sub></td><td align="right">168&nbsp;ms</td><td align="right">292&nbsp;ms</td><td align="right">766&nbsp;ms</td><td align="right">340&nbsp;ms</td><td align="right">8.0%</td><td align="right">6.7%</td><td align="right">50&nbsp;MB</td></tr>
<tr><td colspan="8"><i>Paid apps, not run on our recordings</i></td></tr>
<tr><td>Wispr&nbsp;Flow&nbsp;(paid)<br><sub>1.6.1898, cloud</sub></td><td align="right">547&nbsp;ms†</td><td align="right">727&nbsp;ms†</td><td align="right">871&nbsp;ms†</td><td align="right">655&nbsp;ms†</td><td align="right">–</td><td align="right">–</td><td align="right">335&nbsp;MB</td></tr>
<tr><td>Superwhisper&nbsp;(paid)<br><sub>3.9.1, S1 Voice, cloud</sub></td><td align="right">0.41&nbsp;s‡</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">38&nbsp;MB</td></tr>
</tbody>
</table>

*Latency after dictation: how long you wait for your text after you stop talking, for dictations of 10 seconds, 20 seconds and 1 minute, and on average over all fifteen test recordings (5 seconds to 1 minute long). Accuracy: the share of words each app got wrong on 110 English recordings, and on the 30 dictated messages among them. Size: the installer you download. Lower is better in every column; the best of the six apps we measured is in bold. Each app with its default speech model, on a MacBook Pro, Apple M1 Max, 32 GB, December 21, 2026.*

\* OpenWhispr returned no text for ten very quiet recordings, which count as all words wrong. On the 100 it did transcribe it gets 7.7% wrong, the same as WhisperMax (7.7%).

† From our own everyday use of Wispr Flow on the same Mac: the median wait it recorded itself for 166 dictations of about these lengths in the 30 days to December 20, 2026. It includes the trip to its servers and its clean-up of the text.

‡ Published by Superwhisper for its cloud service, from other recordings. It can also run a speech model on the Mac, with 0.07 s published for a newer Mac than ours.

The paid apps are a rough guide next to the rows above, and accuracy on other recordings cannot be put in the same column. Prices: Wispr Flow $15 a month and Superwhisper $8.49 a month; both also have a limited free plan. [More on the paid apps](#paid-apps).

We make WhisperMax, one of the six we measured. Everything here can be checked: the recordings are public, the
scripts are in this folder, and the raw numbers are in `results/`.

MacBook Pro, Apple M1 Max, 32 GB · macOS 26.7.3 · December 21, 2026 · median of 10 rounds

## Latency after dictation

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="charts/wait-20s-dark.svg">
  <img alt="Bar chart: latency after a 20-second dictation (time until the text is ready), for six apps" src="charts/wait-20s-light.svg" width="760">
</picture>

*Time from the end of a finished 20-second recording to its text, speech model already loaded, each app
with its default model. Lower is better.*

After a 20-second dictation, WhisperMax has the text ready in 139 ms; the other five take 205 ms to 292 ms. The apps spread out on long dictations. After a minute of speech the wait runs from 367 ms (WhisperMax) to 766 ms (Hex). WhisperMax is not the fastest at every length: at 30 seconds it is fifth of six (348 ms, against 261 ms for MacParakeet).

Short dictations are close: after 10 seconds all six apps have the text ready in 103 ms to 168 ms, a gap of 64 ms, less than a blink.

Latency by dictation length, for every length that was timed. "Average" is over all fifteen
recordings, and "Faster than speech" is how many times faster than speech that works out to.

| App | Speech model | 5 s | 10 s | 20 s | 30 s | 1 min | Average | Faster than speech |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **WhisperMax 1.0.8** | Parakeet v2 | 85 ms | 103 ms | 139 ms | 348 ms | 367 ms | 209 ms | 116x |
| FluidVoice 1.6.15 | Parakeet v3 | 97 ms | 114 ms | 206 ms | 263 ms | 570 ms | 250 ms | 97x |
| OpenWhispr 1.12.7 | Ribbon 1 | 106 ms | 125 ms | 226 ms | 286 ms | 619 ms | 272 ms | 89x |
| MacParakeet 0.8.10 | Parakeet v3 | 94 ms | 126 ms | 205 ms | 261 ms | 385 ms | 214 ms | 113x |
| Handy 0.10.3 | Parakeet Unified | 91 ms | 142 ms | 253 ms | 310 ms | 662 ms | 292 ms | 83x |
| Hex 3.9.1 | Parakeet Unified + clean-up | 107 ms | 168 ms | 292 ms | 368 ms | 766 ms | 340 ms | 71x |

Other speech models in the same apps:

| App | Speech model | 5 s | 10 s | 20 s | 30 s | 1 min | Average | Faster than speech |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| WhisperMax | Parakeet v3 | 84 ms | 108 ms | 188 ms | 241 ms | 466 ms | 217 ms | 112x |
| WhisperMax | Apple Speech (fed at speaking speed, one round) | 120 ms | 150 ms | 130 ms | 273 ms | 333 ms | 201 ms | n/a |
| Hex | Whisper Turbo + clean-up | 714 ms | 753 ms | 803 ms | 850 ms | 2.00 s | 1.02 s | 24x |
| WhisperMax | Whisper Turbo | 812 ms | 1.02 s | 1.27 s | 1.41 s | 3.24 s | 1.55 s | 16x |

Whisper models are slower than Parakeet models in both apps that offer them. On our 20 Russian recordings Whisper Turbo got about 3% of words wrong and Parakeet v3 5.6%. Apple Speech, built into macOS, works while you talk, so little is left to do when you stop; it was the least accurate option in the accuracy test.

## Download size

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="charts/download-dark.svg">
  <img alt="Bar chart: installer download size of six apps" src="charts/download-light.svg" width="760">
</picture>

*Size of the installer each project publishes for Apple silicon. Lower is better.*

WhisperMax is a 3.5 MB download. The next smallest is Handy at 15 MB, and the largest is 374 MB. Every app also fetches a speech model of 464 to 802 MB on first run.

| App | Version | Download | App on disk | Speech model on disk | License |
| --- | --- | ---: | ---: | ---: | --- |
| **[WhisperMax](https://github.com/maxko87/whispermax)** | 1.0.8 | 3.5 MB | 6.7 MB | 464 MB (Parakeet v2) | MIT |
| [Handy](https://github.com/cjpais/Handy) | 0.10.3 | 15 MB | 34 MB | 731 MB (Parakeet Unified) | MIT |
| [Hex](https://github.com/anomalyco/hex) | 3.9.1 | 50 MB | 123 MB | 802 MB (Parakeet Unified + clean-up) | MIT |
| [FluidVoice](https://github.com/altic-dev/FluidVoice) | 1.6.15 | 83 MB | 219 MB | 483 MB (Parakeet v3) | GPL-3.0 |
| [MacParakeet](https://github.com/moona3k/macparakeet) | 0.8.10 | 181 MB | 442 MB | 483 MB (Parakeet v3) | GPL-3.0 |
| [OpenWhispr](https://github.com/OpenWhispr/openwhispr) | 1.12.7 | 374 MB | 943 MB | 636 MB (Ribbon 1) | MIT |

## Accuracy

How many words each app gets wrong on 110 English recordings
(4,035 words). This depends on the speech model far more than on the
app: two apps with the same model score almost the same. Lower is better.
Compared with WhisperMax on the same recordings, only Handy is clearly more accurate and only OpenWhispr clearly less; for the other three the gap is within chance.

| App | Speech model | Words wrong, all recordings | Dictated messages only |
| --- | --- | ---: | ---: |
| Handy | Parakeet Unified | 6.8% | 5.0% |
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

We did not run Wispr Flow and Superwhisper on our recordings. What we have is the waits Wispr Flow saved while we used it every day on the same Mac, and figures other people published.

Our own waits with Wispr Flow (median): 471 ms for about 5 seconds, 547 ms for about 10 seconds, 727 ms for about 20 seconds, 661 ms for about 30 seconds and 871 ms for about 1 minute. These are real dictations, not test recordings, 166 in all. Over our whole history since October the figure for about 10 seconds was lower, 473 ms. The medians are in
[`results/summary/wispr-flow-history.json`](results/summary/wispr-flow-history.json), worked out by
[`tools/flow_history.py`](tools/flow_history.py), which reads only the timing columns.

The published figures below come from other recordings and other Macs, so compare them within a group, not with our tables.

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

In Superwhisper's test, both paid cloud services got fewer words wrong than Parakeet v2, the speech model WhisperMax uses: 6.6% and 8.7% against 10.4%. In return your audio goes to a server, and the wait includes the trip over the network. Superwhisper can also run Parakeet on the Mac, and is then about as fast as the free apps.

The two sources disagree about Wispr Flow. The 1.28 s was measured in late August 2026; Wispr Flow switched to a new speech model on September 3 and says it aims for under 0.7 s. The 0.63 s and our own waits fit that better. ([Wispr Flow's own account](https://wisprflow.ai/canto-1-results))

## How this was measured

- **Machine.** MacBook Pro, Apple M1 Max, 32 GB, macOS 26.7.3, on mains power, December 21, 2026. One Mac only; a newer chip is faster for every app.
- **Apps.** The version of each app that Homebrew installed on that day, which comes from the project's own download, and WhisperMax's newest release. Each app runs the speech model it picks or recommends on first run, with its default settings. Versions and models are in the tables.
- **Recordings.** Fifteen public recordings of English speech: three each of about 5, 10, 20 and 30 seconds and one minute (4.6 to 5.7 s, 10.6 to 12.1 s, 20.8 to 23.4 s, 26.7 to 29.9 s, 50.8 to 59.5 s). The 10-second and longer ones are people dictating messages for apps such as Slack, Notion and Mail, some whispered or with fan noise. All are 16 kHz mono files, the same files for every app.
- **What the clock measures.** From handing an app a finished recording to getting its text back, with the speech model already loaded, as it is while a dictation app sits in the menu bar. Loading the model and the first, slower recognition after loading are left out for every app.
- **Rounds.** 10 rounds. In each round every app gets all fifteen recordings, and the apps take turns in an order that shifts by one place per round, so that whatever else the Mac is doing falls on all of them. The number shown for a recording is the middle (median) of its 10 times, and the three recordings of a length are then averaged. Times barely moved between rounds; every single time is in the raw data. The Whisper models got 5 rounds and Apple Speech one, because they take longer.
- **How each app was run.** Without its microphone, through the most direct route to its own speech engine: WhisperMax through its file mode; Handy through the hidden worker process the app uses itself (the text before Handy's filler-word removal); Hex through its windowless helper, including its default clean-up step; MacParakeet through the command-line tool inside the app; FluidVoice and OpenWhispr through the local interface of the running app. For those last two the time includes the app reading the audio file, which their interface does not report separately. macOS slows FluidVoice about thirty-fold once it has idled in the background for a minute (App Nap); that does not happen while an app records, so it was switched off for FluidVoice during the run.
- **Accuracy.** Word error rate on 110 English recordings (4,035 words) from five public sets: dictated messages, read books, read sentences, earnings calls and accented conversation. Text is normalized in the style of OpenAI's Whisper evaluation, so punctuation and capital letters do not count. Whether an app's gap to WhisperMax is larger than chance was checked with a paired bootstrap over the recordings.

The test Mac was not idle: its one-minute load average was between 9 and 13 during the run
(it has 10 processor cores). The times still barely moved from round to round. The fastest round,
for comparison with the middle one shown above:

| App | 5 s | 10 s | 20 s | 30 s | 1 min |
| --- | ---: | ---: | ---: | ---: | ---: |
| WhisperMax | 84 ms | 100 ms | 133 ms | 336 ms | 353 ms |
| FluidVoice | 94 ms | 112 ms | 202 ms | 254 ms | 553 ms |
| OpenWhispr | 103 ms | 121 ms | 219 ms | 278 ms | 601 ms |
| MacParakeet | 92 ms | 118 ms | 198 ms | 255 ms | 370 ms |
| Handy | 82 ms | 135 ms | 234 ms | 290 ms | 615 ms |
| Hex | 105 ms | 166 ms | 284 ms | 359 ms | 755 ms |

## What this does not show

- This is not the whole trip from key press to pasted text. Starting the microphone, catching the last syllable and typing into the front app are not timed, and they differ between apps. No app's microphone path was used.
- Start-up time, memory use and battery use are not measured.
- The recordings are transcribed one right after another, so every app's speech engine stays warm. In real use the chip idles between dictations and the first moments of the next one are slower, for every app.
- WhisperMax transcribes a long dictation in pieces while you are still talking, so its real wait after a long dictation is shorter than shown here. Other apps may do similar things. This benchmark gives every app the whole recording at once.
- Hex cuts recordings longer than 30 seconds into pieces, and in the accuracy run it lost parts of three long ones.
- OpenWhispr returned no text for the ten quietest accuracy recordings (it treats very quiet audio as silence), which is where its higher error rate comes from. A real microphone is louder than those recordings.
- Fifteen recordings and one Mac. Differences of a few dozen milliseconds between apps are smaller than you can feel.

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
python3 tools/publish.py               # this file, the charts, the web page and the summary on the home page and README
```

How each app has to be installed and set up is in the notes of the `engines-*.json` files and at the
top of the scripts in `tools/`. Found a mistake, or think an app was measured unfairly?
[Open an issue](https://github.com/maxko87/whispermax/issues).
