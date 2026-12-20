#!/usr/bin/env python3
"""Builds the synthetic clip set the speech bench plays to every engine.

    python3 Scripts/speech-engine-bench/make-clips.py <out-dir>

Three parts, all 16 kHz mono 16-bit:
  main/   45 technician phrases (30 with a digit, 15 without, seed 7) from the committed local tool
          corpus, four macOS voices, clean and at 5 dB SNR: 360 clips. The same phrases, voices and
          noise recipe as the 2026-12-12 Mac test, so the two can be set side by side.
  pause/  ten phrases with a pause in the middle (0.7 s or 1.2 s), same voices and noise: 80 clips.
          They test whether an end-of-turn detector cuts somebody off who stops to read a label.
  tails/  for every clip, 3 s of what follows the speech: near-silence after a clean clip, more of
          the same rumble after a noisy one. An end-of-turn detector needs audio after the speech.
Writes manifest.json beside them with each clip's text, speech start and speech end.
Needs macOS (`say`), ffmpeg and numpy. The clips are not committed.
"""
import json, os, random, re, subprocess, sys, wave
from concurrent.futures import ThreadPoolExecutor
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
CORPUS = os.path.join(HERE, "..", "local-tool-eval", "corpus", "local-tool-corpus.v2.jsonl")
VOICES = {"us": "Samantha", "gb": "Daniel", "au": "Karen", "in": "Rishi"}
SR, TAIL_SECONDS = 16000, 3.0

PAUSE = [  # (before, pause in ms, after)
    ("The board is flashing", 700, "E 2 2 8"),
    ("The model number is", 1200, "S L P 99 U H 0 70"),
    ("Manifold pressure is", 700, "3.5 inches"),
    ("I'm reading the label now, it says", 1200, "208 volts"),
    ("Log the static at", 700, "0.62"),
    ("The return air is 71 and the supply is", 1200, "124"),
    ("Order a new inducer motor", 700, "and a pressure switch"),
    ("I've checked the condensate drain", 1200, "it was blocked"),
    ("Remind me on Tuesday", 700, "to call the customer back"),
    ("What does it mean when", 1200, "the light stays red"),
]


def phrases():
    turns = set()
    for line in open(CORPUS):
        line = line.strip()
        if not line.startswith("{"):
            continue
        turn = json.loads(line).get("turn")
        if isinstance(turn, str) and 4 <= len(turn.split()) <= 25:
            turns.add(turn)
    turns = sorted(turns)
    random.seed(7)
    digits = [t for t in turns if re.search(r"\d", t)]
    plain = [t for t in turns if not re.search(r"\d", t)]
    return random.sample(digits, 30) + random.sample(plain, 15)


def vocabulary():
    """The 100 job terms the 2026-12-12 test offered each engine as hints, built the same way."""
    terms = {"manifold", "inducer", "CO2", "SLP99", "w.c.", "LP", "propane", "condensate", "rollout", "Lennox"}
    for line in open(CORPUS):
        line = line.strip()
        turn = json.loads(line).get("turn") if line.startswith("{") else None
        if isinstance(turn, str):
            terms |= set(re.findall(r"\b[A-Z]{0,6}\d{2,}[A-Z0-9]*\b", turn))
    return sorted(terms)[:100]


def app_words():
    """What the app hands Apple's recognisers on a heating job with one furnace on it: the job's models,
    then the trade glossary, read from the app's own source (`DictationVocabulary`)."""
    swift = open(os.path.join(HERE, "..", "..", "OpenGlasses/Sources/Services/ASR/DictationVocabulary.swift")).read()
    block = re.search(r"refrigerationHVACGlossary: \[String\] = \[(.*?)\n    \]", swift, re.S).group(1)
    glossary = re.findall(r'"([^"]+)"', re.sub(r"//.*", "", block))
    models = {m for m in vocabulary() if re.fullmatch(r"\d{3}XV\d\d[A-Z]", m)}
    return ["SLP99UH", "Lennox SLP99UH", "Lennox"] + sorted(models) + glossary


def code_words():
    """The best case for a word list: the same, with every fault code in the corpus ahead of it."""
    codes = {c for line in open(CORPUS) if line.startswith("{")
             for c in re.findall(r"\bE\d{3}\b", str(json.loads(line).get("turn")))}
    return (sorted(codes) + app_words())[:250]


def read(path):
    with wave.open(path) as w:
        return np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(np.float64) / 32768


def write(path, x):
    with wave.open(path, "wb") as w:
        w.setnchannels(1), w.setsampwidth(2), w.setframerate(SR)
        w.writeframes((np.clip(x, -1, 32767 / 32768) * 32768).round().astype("<i2").tobytes())


def rumble(rng, n, rms):
    """Low rumble like a fan or plant room, plus a little hiss, at the given level."""
    b = np.cumsum(rng.standard_normal(n))
    b -= np.convolve(b, np.ones(400) / 400, "same")
    x = b / np.std(b) + 0.3 * rng.standard_normal(n)
    return x * rms / np.std(x)


def bounds(x):
    """Start and end of the speech, in seconds: 10 ms frames above -45 dB of the clip's loudest."""
    f = x[: len(x) // 160 * 160].reshape(-1, 160)
    e = np.sqrt((f ** 2).mean(1))
    on = np.nonzero(e > e.max() * 10 ** (-45 / 20))[0]
    return round(float(on[0]) / 100, 2), round(float(on[-1] + 1) / 100, 2)


def main(out):
    for d in ("main", "pause", "tails"):
        os.makedirs(os.path.join(out, d), exist_ok=True)
    rng, tail_rng, manifest = np.random.default_rng(1), np.random.default_rng(2), []

    jobs = [("main", i, v, s, s, rng, {}) for i, s in enumerate(phrases()) for v in VOICES]
    jobs += [("pause", i, v, f"{a} [[slnc {ms}]] {b}", f"{a} {b}", tail_rng, {"pauseMs": ms})
             for i, (a, ms, b) in enumerate(PAUSE) for v in VOICES]

    def speak(job):
        part, i, voice_key, spoken = job[:4]
        base = os.path.join(out, f"{part}/{i:02d}-{voice_key}")
        subprocess.run(["say", "-v", VOICES[voice_key], "-o", base + ".aiff", spoken], check=True)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", base + ".aiff", "-ar", str(SR), "-ac", "1",
                        base + "-tmp.wav"], check=True)
        os.remove(base + ".aiff")

    # Synthesis is the slow part and draws no random numbers, so it runs four at a time. The noise
    # below is drawn in job order, which keeps every clip the same from run to run.
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(speak, jobs))

    for part, i, voice_key, _, ref, noise_rng, extra in jobs:
        base = f"{part}/{i:02d}-{voice_key}"
        tmp = os.path.join(out, base + "-tmp.wav")
        x = read(tmp)
        os.remove(tmp)
        rms = np.sqrt(np.mean(x ** 2) / 10 ** (5 / 10))
        n_tail = int(TAIL_SECONDS * SR)
        start, end = bounds(x)
        for cond, body, tail in (
            ("clean", x, tail_rng.standard_normal(n_tail) * 10 ** (-70 / 20)),
            ("noisy", x + rumble(noise_rng, len(x), rms), rumble(tail_rng, n_tail, rms)),
        ):
            path, tail_path = f"{base}-{cond}.wav", f"tails/{part}-{i:02d}-{voice_key}-{cond}.wav"
            write(os.path.join(out, path), body), write(os.path.join(out, tail_path), tail)
            manifest.append({"id": f"{part}-{i:02d}", "part": part, "voice": voice_key, "cond": cond, "path": path,
                             "tail": tail_path, "ref": ref, "speechStart": start, "speechEnd": end,
                             "seconds": round(len(body) / SR, 3), **extra})

    json.dump(vocabulary(), open(os.path.join(out, "vocabulary.json"), "w"))
    json.dump(app_words(), open(os.path.join(out, "words-app.json"), "w"))
    json.dump(code_words(), open(os.path.join(out, "words-codes.json"), "w"))
    json.dump(manifest, open(os.path.join(out, "manifest.json"), "w"), indent=0)
    minutes = sum(m["seconds"] for m in manifest) / 60
    print(len(manifest), "clips,", round(minutes, 1), "minutes of audio")


if __name__ == "__main__":
    main(sys.argv[1])
