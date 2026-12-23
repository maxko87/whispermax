"""Lists what to say in which voice. Usage: speak.py VOICES_PER_CASE"""
import json, random, sys, zlib, os
C = json.load(open("cases.json")); V = [l.rstrip("\n").split("\t") for l in open("voices.tsv")]; os.makedirs("wav", exist_ok=True)
clear = [v for v in V if v[0] in ("Samantha", "Daniel", "Karen", "Moira")]; rest = [v for v in V if v[0] in ("Tessa", "Rishi", "Aman", "Tara")]; n = int(sys.argv[1]); who = {}
with open("jobs.tsv", "w") as f:
    for i, x in C.items():
        r = random.Random(zlib.crc32(i.encode()))
        for k, v in enumerate(r.sample(clear, 2) + r.sample(rest, max(0, n - 2))): f.write(f"wav/{i}-{k}.wav\t{v[1]}\t{r.choice([.46, .5, .54])}\t{x['say']}\n"); who[f"{i}-{k}"] = v[0]
json.dump(who, open("voices.json", "w")); print(len(C), "cases,", len(who), "recordings", [v[0] for v in clear + rest])
