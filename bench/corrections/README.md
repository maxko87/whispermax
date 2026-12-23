# Spoken corrections

When someone says "in the shed, scratch that, in the basement", `SpokenCorrections.swift` decides how far
back the correction reaches. It scores every possible place with about 1,500 small weights, learned from
[dictation-to-text](https://huggingface.co/datasets/ductai199x/dictation-to-text) (CC BY-SA 4.0) and from
short made-up examples (`made.py`).

`python3 made.py && python3 fit.py train.parquet` learns the weights again and writes
`SpokenCorrectionWeights.swift`. The signs in `feat.py` and `feat2.py` must match the ones in the Swift file.
