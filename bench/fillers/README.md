# When is "like" only a filler?

"Make the button, like, full width" should lose the word; "tools like Docker" should not. `like.py` learns the
difference from about 7,000 examples in the open data set
[ductai199x/dictation-to-text](https://huggingface.co/datasets/ductai199x/dictation-to-text) (CC BY-SA 4.0), using only
the few words on each side, and writes the weights to `Sources/WhisperMaxCore/FillerLikeWeights.swift`.

On 860 examples it had not seen, being 70% sure before the word goes finds 306 of the 381 fillers and takes 33 real ones by mistake. WhisperMax adds a few plain rules on top ("he was like, no way", "like yours").
