#!/usr/bin/env python3
"""Name the screens that were open, from Apple crash logs (Plan MB P4).

    python3 -I Scripts/crash-log-screens.py <log.crash | log.ips | folder> ...

A folder (an .xccrashpoint, say) is searched for logs. The app spells the open screens as function
names on one parked thread; this reads them back, newest first, joined by " / ". A log has to be
symbolicated: Organizer's are, or symbolicate one against its dSYM first. Builds without
CrashScreenMarker have nothing to read.
"""
import json
import os
import re
import sys

SPECIAL = {"_underscore": "_", "__then": "/", "__other": "?"}
SYMBOL = re.compile(r"^_?screen_(_underscore|__then|__other|[A-Za-z0-9])$")
FRAME = re.compile(r"^\d+\s+.+?\s+0x[0-9a-fA-F]+\s+(\S+)")


def letter(symbol):
    match = SYMBOL.match(symbol or "")
    return SPECIAL.get(match.group(1), match.group(1)) if match else None


def spelled(symbols):
    return "".join(filter(None, map(letter, symbols))).replace("/", " / ")


def threads(text):
    """Each thread's frame symbols, innermost first, from an .ips (JSON) or .crash (text) log."""
    if text.startswith("{"):
        body = json.loads(text.split("\n", 1)[1])
        return [[frame.get("symbol") for frame in thread.get("frames", [])]
                for thread in body.get("threads", [])]
    found, current = [], None
    for line in text.splitlines():
        if re.match(r"^Thread \d+( Crashed)?:", line):
            current = []
            found.append(current)
        elif not line.strip():
            current = None
        elif current is not None:
            match = FRAME.match(line)
            if match:
                current.append(match.group(1))
    return found


def logs(paths):
    for path in paths:
        if os.path.isdir(path):
            for folder, _, names in os.walk(path):
                for name in sorted(names):
                    if name.endswith((".crash", ".ips")):
                        yield os.path.join(folder, name)
        else:
            yield path


def main(paths):
    if not paths:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    for path in logs(paths):
        with open(path, encoding="utf-8", errors="replace") as file:
            try:
                names = [name for name in map(spelled, threads(file.read())) if name]
            except (ValueError, IndexError) as error:
                print(f"{os.path.basename(path)}: unreadable ({error})")
                continue
        print(f"{os.path.basename(path)}: {'; '.join(names) or 'no screen names'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
