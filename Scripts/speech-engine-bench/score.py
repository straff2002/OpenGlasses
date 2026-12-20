#!/usr/bin/env python3
"""Scores the files the bench wrote to Documents/results.

    python3 Scripts/speech-engine-bench/score.py <results-dir> [--misses <engine>] [--window 2.0]

"Codes right" is the share of codes, model numbers and values in the reference that are found in the
transcript once spaces and punctuation are ignored.
  as written   the rule of the 2026-12-12 Mac test, unchanged.
  as spoken    number words are turned into digits first ("e two twenty eight" -> "e228"), for every
               engine alike. Some engines write numbers as words; this separates hearing from writing.
Word error rate is given after the same number step.
"""
import collections, glob, json, os, re, statistics as st, sys

UNITS = {w: i for i, w in enumerate("zero one two three four five six seven eight nine ten eleven twelve thirteen "
                                    "fourteen fifteen sixteen seventeen eighteen nineteen".split())}
UNITS["oh"] = 0
TENS = {w: 10 * i for i, w in enumerate("twenty thirty forty fifty sixty seventy eighty ninety".split(), 2)}


def digits(text):
    """Number words to digits, read the way people say codes: "two twenty eight" is 228."""
    words = re.findall(r"[a-z0-9.%']+|[^\w\s]", text.lower().replace("-", " ").replace("–", " "))
    out, run = [], []  # run: pieces of one spoken number

    def flush():
        if run:
            out.append("".join(str(p) for p in run))
            run.clear()

    for i, w in enumerate(words):
        nxt = words[i + 1] if i + 1 < len(words) else ""
        prev = words[i - 1] if i else ""
        if w == "oh" and not (prev in UNITS or prev in TENS or prev == "point" or nxt in UNITS or nxt in TENS):
            flush(), out.append(w)
        elif w in UNITS:
            v = UNITS[w]
            if run and prev in TENS and 0 < v < 10:
                run[-1] += v
            elif run and prev in ("hundred", "thousand") and isinstance(run[-1], int):
                run[-1] += v
            else:
                run.append(v)
        elif w in TENS:
            if run and prev in ("hundred", "thousand") and isinstance(run[-1], int):
                run[-1] += TENS[w]
            else:
                run.append(TENS[w])
        elif w == "hundred" and run and isinstance(run[-1], int):
            run[-1] *= 100
        elif w == "thousand" and run and isinstance(run[-1], int):
            run[-1] *= 1000
        elif w == "and" and prev == "hundred" and (nxt in UNITS or nxt in TENS):
            words[i] = "hundred"  # "two hundred and eight"
        elif w == "point" and (nxt in UNITS or nxt in TENS):
            run.append(".")
        else:
            flush(), out.append(w)
    flush()
    return " ".join(out)


def compact(s):
    return re.sub(r"[^a-z0-9.]", "", s.lower())


def terms(ref):
    return [t for t in re.findall(r"[A-Za-z0-9.]*\d[A-Za-z0-9.]*", ref.replace("–", " ")) if len(compact(t).strip(".")) >= 2]


def found(term, hyp, spoken):
    t = compact(term).strip(".")
    if t in compact(hyp):
        return True
    if not spoken:
        return False
    h = compact(digits(hyp))
    return t in h or (t.startswith("0.") and t[1:] in h)


def words(s):
    s = re.sub(r"[^\w\s.%]", "", digits(s).replace("/", " "))
    return re.sub(r"(?<!\d)\.|\.(?!\d)", " ", s).split()


def edits(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        prev, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (x != y))
    return row[-1]


def pct(a, b):
    return f"{100 * a / b:.1f} %" if b else "-"


def table(head, rows):
    print("| " + " | ".join(head) + " |\n|" + "---|" * len(head))
    for r in rows:
        print("| " + " | ".join(str(c) for c in r) + " |")
    print()


def quant(values, q):
    v = sorted(values)
    return v[min(len(v) - 1, int(q * len(v)))] if v else float("nan")


def text_rows(report, keep):
    rows = [r for r in report["rows"] if keep(r["clip"])]
    hit = {False: 0, True: 0}
    total = errors = n = empty = 0
    for r in rows:
        hyp, ref = (r.get("outcome") or {}).get("text", ""), r["clip"]["ref"]
        empty += not hyp.strip()
        for t in terms(ref):
            total += 1
            for spoken in hit:
                hit[spoken] += found(t, hyp, spoken)
        a = words(ref)
        errors, n = errors + edits(a, words(hyp)), n + len(a)
    return dict(clips=len(rows), written=pct(hit[False], total), spoken=pct(hit[True], total), wer=pct(errors, n), empty=empty, terms=total)


def main():
    folder = sys.argv[1]
    option = lambda f, d: sys.argv[sys.argv.index(f) + 1] if f in sys.argv else d
    window = float(option("--window", "2.0"))
    reports = [json.load(open(f)) for f in sorted(glob.glob(os.path.join(folder, "*.json")))]
    by = collections.defaultdict(list)
    for r in reports:
        by[(r["source"], r["phase"])].append(r)

    for (source, phase), group in by.items():
        if phase == "accuracy":
            conds = sorted({r["clip"]["cond"] for g in group for r in g["rows"]})
            for part in sorted({r["clip"]["part"] for g in group for r in g["rows"]}):
                rows = []
                for g in group:
                    for c in conds:
                        s = text_rows(g, lambda k: k["part"] == part and k["cond"] == c)
                        rows.append([g["engine"], c, s["clips"], s["written"], s["spoken"], s["wer"], s["empty"]])
                print(f"### {source}: {part}\n")
                table(["Engine", "Condition", "Clips", "Codes right, as written", "as spoken", "WER", "Empty"], rows)
            voices = sorted({r["clip"]["voice"] for g in group for r in g["rows"]})
            print(f"### {source}: codes right as spoken, by voice\n")
            table(["Engine"] + voices, [[g["engine"]] + [text_rows(g, lambda k: k["voice"] == v)["spoken"] for v in voices] for g in group])
        if phase in ("accuracy", "paced"):
            print(f"### {source}: {phase}, time and phone\n")
            rows = []
            for g in group:
                f = [r["outcome"]["finalSeconds"] for r in g["rows"] if r.get("outcome")]
                m = g.get("meters") or {}
                if not f:
                    rows.append([g["engine"], g.get("error", "no rows")] + [""] * 7)
                    continue
                rows.append([g["engine"], f"{st.median(f):.2f}", f"{quant(f, .9):.2f}", f"{g.get('loadSeconds') or 0:.1f}",
                             f"{m['startFootprintMB']:.0f}", f"{m['peakFootprintMB']:.0f}", f"{m['peakNeuralMB']:.0f}",
                             f"{m['startSystemFreeMB'] - m['lowestSystemFreeMB']:.0f}",
                             f"{m['thermalStart']} > {m['thermalWorst']} > {m['thermalEnd']}"])
            table(["Engine", "Final text, median s", "p90 s", "Load s", "App MB before", "App MB peak", "Neural MB peak",
                   "Phone free MB used", "Heat start > worst > end"], rows)
        if phase == "paced":
            rows = []
            for g in group:
                early = n = 0
                for r in g["rows"]:
                    k, p = r["clip"], (r.get("outcome") or {}).get("partials") or []
                    if not p or not k.get("speechEnd"):
                        continue
                    at = [x["at"] for x in p]
                    n += 1
                    early += any(b - a > window for a, b in zip(at, at[1:]))
                if n:
                    rows.append([g["engine"], n, early])
            print(f"### {source}: running text that stalls past {window} s mid-phrase (a silence timer would cut in)\n")
            table(["Engine", "Clips", "Cut"], rows)
        if phase == "turns":
            rows = []
            for g in group:
                for label, keep in (("no pause", lambda k: not k.get("pauseMs")), ("with a pause", lambda k: k.get("pauseMs"))):
                    for c in sorted({r["clip"]["cond"] for r in g["rows"]}):
                        sel = [r for r in g["rows"] if keep(r["clip"]) and r["clip"]["cond"] == c and r.get("turn")]
                        if not sel:
                            continue
                        end = lambda r: r["clip"].get("speechEnd") or r["clip"].get("split") or r["clip"]["seconds"]
                        ended = [r for r in sel if r["turn"].get("endedAt") is not None]
                        early = [r for r in ended if r["turn"]["endedAt"] < end(r)]
                        late = [r["turn"]["endedAt"] - end(r) for r in ended if r["turn"]["endedAt"] >= end(r)]
                        rows.append([g["engine"], g["debounceMs"], label, c, len(sel), pct(len(early), len(sel)),
                                     pct(len(sel) - len(ended), len(sel)), f"{quant(late, .5):.2f}", f"{quant(late, .9):.2f}",
                                     pct(sum(x > 2 for x in late), len(sel))])
            print(f"### {source}: when the streaming model calls the turn over\n")
            table(["Engine", "Wait ms", "Phrases", "Condition", "Clips", "Too early", "Never (3 s after)", "Delay, median s", "p90 s",
                   "Over 2 s late"], rows)
        if phase == "companion":
            rows = []
            for g in group:
                n = g.get("numbers") or {}
                row = [g["engine"]]
                for kind in ("paced", "flat out"):
                    pairs = [(n[f"{kind} {i} model alone, tok/s"], n[f"{kind} {i} together, tok/s"])
                             for i in range(1, 9) if f"{kind} {i} together, tok/s" in n]
                    change = [100 * (b / a - 1) for a, b in pairs if a]
                    row += [f"{st.median(a for a, _ in pairs):.1f} > {st.median(b for _, b in pairs):.1f}" if pairs else "-",
                            f"{st.median(change):+.0f} % ({min(change):+.0f} to {max(change):+.0f})" if change else "-"]
                rows.append(row + [f"{n.get(k, float('nan')):.2f}" for k in ("engine alone, flat out, median s", "together, flat out, median s",
                                                                               "together, paced, median s")]
                            + [f"{g['meters']['peakFootprintMB']:.0f}", f"{g['meters']['thermalStart']} > {g['meters']['thermalWorst']}"])
            table(["Engine", "Speaking speed: model tok/s alone > together", "change by pair", "Flat out: alone > together", "change by pair",
                   "Engine alone s", "together flat out s", "together paced s", "Peak app MB", "Heat"], rows)
        if phase == "facts":
            for g in group:
                table(["Load", "Seconds"], [[k, f"{v:.1f}"] for k, v in sorted((g.get("numbers") or {}).items())])
                table(["Model", "Core ML plan, operations"], list((g.get("facts") or {}).items()))
                table(["Languages on this phone", "Count", "Which"], [[k, len(v), " ".join(v)] for k, v in (g.get("languages") or {}).items()])

    if "--misses" in sys.argv:
        name = option("--misses", "")
        for g in by.get(("synthetic", "accuracy"), []) + by.get(("recordings", "accuracy"), []):
            if g["engine"] == name:
                for r in g["rows"]:
                    hyp = (r.get("outcome") or {}).get("text", "")
                    lost = [t for t in terms(r["clip"]["ref"]) if not found(t, hyp, True)]
                    if lost:
                        print(r["clip"]["path"], lost, "->", hyp)


if __name__ == "__main__":
    main()
