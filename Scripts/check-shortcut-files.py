#!/usr/bin/env python3
"""Checks that the signed Shortcuts in the app are the ones the scripts make, and are well formed.

    Scripts/check-shortcut-files.py

A signed file can't be read in a diff, so a change to a script that was never signed, or a file signed
from something else, looks the same as a good one. This opens each file and compares its steps with
freshly made ones, then checks what Shortcuts itself only reports on the phone: blocks that don't close,
a result used where it can't be seen, a variable nothing sets, text whose blanks don't line up. It also stops one that takes a screenshot, a
photo, a video or a recording, and one that speaks by itself.

Needs a Mac (`aea` and `aa`), but no iCloud account: nothing is signed or sent. The signature is checked
against the certificate inside the file, which shows the file is whole, not who made it.
"""
import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
RESOURCES = HERE.parent / "OpenGlasses/Sources/Resources"
MAKERS = {
    "Shortcuts": "make-shortcut-entries.py",
    "ShortcutChecks": "make-shortcut-checks.py",
    "ShortcutDescribe": "make-shortcut-describe.py",
    "ShortcutNotifications": "make-shortcut-notifications.py",
    "ShortcutRelay": "make-shortcut-relay.py",
    "ShortcutRunChecks": "make-shortcut-run-checks.py",
}
ACTIONS, NAME, GIVEN = "WFWorkflowActions", "WFWorkflowActionIdentifier", "WFWorkflowActionParameters"
START, END = 0, 2
# No Shortcut in the app takes a picture or records: the wearer does that, or the app by its own rules.
CAPTURES = {"takescreenshot", "takephoto", "takevideo", "recordaudio"}
SPEAKS = "speaktext"


def signed_workflow(path):
    """The Shortcut inside a signed file."""
    data = path.read_bytes()
    if data[:4] != b"AEA1":
        raise ValueError("it is not a signed Shortcut")
    header = plistlib.loads(data[12:12 + int.from_bytes(data[8:12], "little")])

    def run(*command, given=None):
        return subprocess.run(command, input=given, check=True, capture_output=True, timeout=60).stdout

    public = run("openssl", "x509", "-inform", "DER", "-pubkey", "-noout", given=header["SigningCertificateChain"][0])
    point = run("openssl", "pkey", "-pubin", "-outform", "DER", given=public)[-65:]
    archive = run("aea", "decrypt", "-i", str(path), "-sign-pub-value", f"hex:{point.hex()}")
    with tempfile.TemporaryDirectory() as folder:
        run("aa", "extract", "-d", folder, given=archive)
        return plistlib.loads((pathlib.Path(folder) / "Shortcut.wflow").read_bytes())


def parts(value):
    """Every dictionary inside `value`."""
    if isinstance(value, dict):
        yield value
        for inner in value.values():
            yield from parts(inner)
    elif isinstance(value, list):
        for inner in value:
            yield from parts(inner)


def problems(workflow):
    """What is wrong with the steps, one line each."""
    found, blocks, visible, ids = [], [], set(), set()
    actions = workflow[ACTIONS]
    names = {action[GIVEN]["WFVariableName"] for action in actions
             if action[NAME].endswith((".setvariable", ".appendvariable"))}
    for number, action in enumerate(actions, 1):
        given, kind = action[GIVEN], action[NAME].split(".actions.")[-1]

        def wrong(what):
            found.append(f"step {number} ({kind}): {what}")

        if kind.lower() in CAPTURES:
            wrong("captures something, which no Shortcut in the app may do")
        if kind.lower() == SPEAKS:
            wrong("speaks through the phone's own speaker: only Avenkin's own action may speak")
        mode, group = given.get("WFControlFlowMode"), given.get("GroupingIdentifier")
        if mode == START:
            blocks.append((kind, group, set(visible)))
        elif mode is not None:
            if not blocks or blocks[-1][:2] != (kind, group):
                wrong("closes a block that isn't open")
            else:
                visible = set(blocks[-1][2])
                if mode == END:
                    blocks.pop()
        for part in parts(given):
            if part.get("Type") == "ActionOutput" and part["OutputUUID"] not in visible:
                wrong(f"uses {part.get('OutputName', 'a result')} where it can't be seen")
            if part.get("Type") == "Variable" and "VariableName" in part:
                name = part["VariableName"]
                in_a_loop = name == "Repeat Item" and any(block[0] == "repeat.each" for block in blocks)
                if name not in names and not in_a_loop:
                    wrong(f"uses {name}, which nothing sets")
            if part.get("WFSerializationType") == "WFTextTokenString":
                string = part["Value"]["string"]
                # Shortcuts counts as Apple's strings do: an emoji is two.
                blanks = {f"{{{len(string[:at].encode('utf-16-le')) // 2}, 1}}"
                          for at, character in enumerate(string) if character == "\ufffc"}
                if blanks != set(part["Value"].get("attachmentsByRange", {})):
                    wrong("has text whose blanks don't line up with what goes in them")
        if "UUID" in given:
            if given["UUID"] in ids:
                wrong("has an id another step has")
            ids.add(given["UUID"])
            visible.add(given["UUID"])
    if blocks:
        found.append(f"{len(blocks)} block(s) never close")
    return found


def compare(signed, made):
    """How the signed Shortcut differs from the one just made."""
    if signed[ACTIONS] == made[ACTIONS]:
        return [] if signed.get("WFWorkflowTriggers", []) == made.get("WFWorkflowTriggers", []) else [
            "its trigger is not the one the script makes: sign it again"]
    at = next((number for number, (a, b) in enumerate(zip(signed[ACTIONS], made[ACTIONS]), 1) if a != b),
              min(len(signed[ACTIONS]), len(made[ACTIONS])) + 1)
    return [f"its steps are not the ones the script makes, from step {at}: sign it again"]


def check(resources=RESOURCES):
    """Every problem in the app's Shortcuts, and how many files were looked at."""
    found, count = [], 0
    listed = {entry["source"]["file"] for entry in json.loads((resources / "ShortcutEntries.json").read_text())["entries"]
              if "file" in entry["source"]}
    for folder, maker in MAKERS.items():
        with tempfile.TemporaryDirectory() as made_in:
            subprocess.run([sys.executable, str(HERE / maker), "--unsigned", made_in], check=True,
                           stdout=subprocess.DEVNULL, timeout=120)
            made = {path.name: plistlib.loads(path.read_bytes()) for path in pathlib.Path(made_in).glob("*.shortcut")}
        signed = {path.name: path for path in (resources / folder).glob("*.shortcut")}
        for name in sorted(made.keys() | signed.keys()):
            if name not in signed:
                found.append(f"{name}: never signed")
                continue
            count += 1
            if name not in made:
                found.append(f"{name}: no script makes it")
                continue
            if folder == "Shortcuts" and name not in listed:
                found.append(f"{name}: not in the manifest")
            try:
                workflow = signed_workflow(signed[name])
            except (ValueError, KeyError, OSError, subprocess.SubprocessError, plistlib.InvalidFileException) as error:
                found.append(f"{name}: can't be opened: {error}")
                continue
            found += [f"{name}: {what}" for what in compare(workflow, made[name]) + problems(workflow)]
    return found, count


if __name__ == "__main__":
    wrong, looked_at = check()
    for line in wrong:
        print(line)
    print(f"{looked_at} signed Shortcuts checked, {len(wrong)} problem(s).")
    sys.exit(1 if wrong or not looked_at else 0)
