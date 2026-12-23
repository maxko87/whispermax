# Unusual dictations

1,100 things people really dictate that trip up dictation apps: numbers said on their own, one-word
answers, file names and commands, changes of mind ("12 chairs, no, 15 chairs"), and sentences that use
the same words literally ("don't scratch that").

`cases.json` holds what is said and every acceptable way to type it. `run.sh PATH/TO/WhisperMax` says each
one in three computer voices, transcribes the recordings, and prints how many came out right.
`python3 judge.py out/typed.txt show numbers` lists the ones that did not.

Computer voices mispronounce some words, so compare versions with each other rather than reading the
percentage as accuracy with real speech.
