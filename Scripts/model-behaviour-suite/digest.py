#!/usr/bin/env python3
"""The model behaviour suite's version and privacy checks, without Xcode.

    python3 Scripts/model-behaviour-suite/digest.py            # print the case files' digest
    python3 Scripts/model-behaviour-suite/digest.py --write    # a new suite version when the cases changed
    python3 Scripts/model-behaviour-suite/digest.py --check    # the privacy rules ModelSuiteTests applies

The digest is SHA-256 over each case file listed in suite.json, in order: its path, a newline,
its bytes, a newline. `ModelSuite.casesSha256` computes the same, and `ModelSuiteTests` fails when
it differs from the last entry in suite.json's history. Python 3 standard library only.
"""
import hashlib
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MANIFEST = os.path.join(HERE, "suite.json")


def load_manifest():
    with open(MANIFEST, encoding="utf-8") as f:
        return json.load(f)


def cases_sha256(files):
    h = hashlib.sha256()
    for name in files:
        h.update(name.encode("utf-8") + b"\n")
        with open(os.path.join(HERE, name), "rb") as f:
            h.update(f.read())
        h.update(b"\n")
    return h.hexdigest()


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, list):
        for item in value:
            yield from strings(item)
    elif isinstance(value, dict):
        for item in value.values():
            yield from strings(item)


EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
PHONE = re.compile(r"\+?\d[\d \-()]{5,}\d")
STAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2})?(?:[+-]\d{2}:\d{2}|Z)?")
CAPITALISED = re.compile(r"(?<![.!?:\"“]\s)(?<![\n\"“(\[])\b[A-Z][a-z]+(?:'[a-z]+)?\b")


def privacy_problems(manifest):
    privacy = manifest["privacy"]
    allowed = set(privacy["allowedNames"]) | set(privacy["allowedWords"])
    allowed_phone = re.sub(r"\D", "", privacy["allowedPhone"])
    problems = []
    for name in manifest["files"]:
        with open(os.path.join(HERE, name), encoding="utf-8") as f:
            data = json.load(f)
        for text in strings(data):
            if EMAIL.search(text):
                problems.append(f"{name}: an email address in {text[:60]!r}")
            clean = STAMP.sub(" ", text)
            for match in PHONE.finditer(clean):
                digits = re.sub(r"\D", "", match.group(0))
                if len(digits) >= 7 and digits != allowed_phone:
                    problems.append(f"{name}: a phone number in {text[:60]!r}")
            for match in CAPITALISED.finditer(text):
                if match.start() == 0:
                    continue
                word = match.group(0)
                if word not in allowed and word.split("'")[0] not in allowed:
                    problems.append(f"{name}: {word!r} is not an allowed name or word (in {text[:60]!r})")
    return problems


def main(argv):
    manifest = load_manifest()
    digest = cases_sha256(manifest["files"])
    if "--check" in argv:
        problems = privacy_problems(manifest)
        for problem in problems:
            print(problem)
        print("privacy: ok" if not problems else f"privacy: {len(problems)} problem(s)")
        return 1 if problems else 0
    if "--write" in argv:
        history = manifest.setdefault("history", [])
        if history and history[-1]["casesSha256"] == digest:
            print(f"unchanged: suite version {manifest['suiteVersion']}")
            return 0
        version = (history[-1]["suiteVersion"] + 1) if history else 1
        manifest["suiteVersion"] = version
        history.append({"suiteVersion": version, "casesSha256": digest})
        with open(MANIFEST, "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=2, ensure_ascii=False)
            f.write("\n")
        print(f"suite version {version}: {digest}")
        return 0
    print(digest)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
