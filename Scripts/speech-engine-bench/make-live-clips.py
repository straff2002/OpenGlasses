#!/usr/bin/env python3
"""The same clips as a live microphone would deliver them: room sound before and after the speech.

    make-live-clips.py <clips folder>

make-clips.py's files start on the first syllable and stop soon after the last, which suits a
recogniser given a whole file. A streaming one needs the sound that follows a word to finish it, and
a microphone always supplies some. This writes live/ beside the originals, each clip with 0.5 s of
its own background in front and 1 s behind, the rest of the background as its tail, and a
manifest-live.json. To run it, put that file on the phone as clips/manifest.json and pass
`--source live`, which names the result files; put the original manifest back afterwards.
"""
import json, os, sys, wave
import numpy as np

SR, LEAD, AFTER = 16000, 0.5, 1.0


def read(path):
    with wave.open(path) as w:
        return np.frombuffer(w.readframes(w.getnframes()), np.int16)


def write(path, x):
    with wave.open(path, "wb") as w:
        w.setnchannels(1), w.setsampwidth(2), w.setframerate(SR), w.writeframes(x.tobytes())


def main(folder):
    os.makedirs(os.path.join(folder, "live"), exist_ok=True)
    clips, cut = json.load(open(os.path.join(folder, "manifest.json"))), int(AFTER * SR)
    for c in clips:
        body, tail = read(os.path.join(folder, c["path"])), read(os.path.join(folder, c["tail"]))
        # The lead-in is the opening of the same background played backwards, so it joins without a step in level.
        live = np.concatenate([tail[: int(LEAD * SR)][::-1], body, tail[:cut]])
        stem = "live/" + c["path"].replace("/", "-")[:-4]
        write(os.path.join(folder, stem + ".wav"), live)
        write(os.path.join(folder, stem + "-tail.wav"), tail[cut:])
        c.update(path=stem + ".wav", tail=stem + "-tail.wav", seconds=round(len(live) / SR, 3),
                 speechStart=c["speechStart"] + LEAD, speechEnd=c["speechEnd"] + LEAD)
    json.dump(clips, open(os.path.join(folder, "manifest-live.json"), "w"), indent=0)
    print(len(clips), "clips, longest", max(c["seconds"] for c in clips), "s,", sum(c["seconds"] > 15 for c in clips), "over 15 s")


main(sys.argv[1])
