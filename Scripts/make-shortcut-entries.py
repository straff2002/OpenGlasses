#!/usr/bin/env python3
"""Makes the ready-made Shortcuts the app offers, from the bundled manifest.

    Scripts/make-shortcut-entries.py                 write and sign every entry
    Scripts/make-shortcut-entries.py low_power       only these ids
    Scripts/make-shortcut-entries.py --unsigned DIR  write unsigned files to DIR, to read or compare

The names and versions come from OpenGlasses/Sources/Resources/ShortcutEntries.json; the steps are
below, one function per entry id. A change to an entry's steps needs a higher version in the
manifest, or a phone that has the old one is never offered the new one.

Signing needs a Mac signed in to iCloud: `shortcuts sign` sends each file to Apple. The signed files
go in OpenGlasses/Sources/Resources/Shortcuts. The file's name is the name Shortcuts gives it.

Every entry keeps one contract: text in, text out; the test input answers "<name> <version>" before
any work is done; with nothing, or the wrong thing, it says what it needs and changes nothing.
"""
import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "OpenGlasses/Sources/Resources"
TEST_INPUT = "avenkin-test"
IS, HAS_VALUE, HAS_NO_VALUE = 4, 100, 101
DO_NOT_DISTURB = {"Identifier": "com.apple.donotdisturb.mode.default", "DisplayString": "Do Not Disturb"}


class Steps:
    """The actions of one Shortcut, in order. Ids are made from the entry, so a rebuild is the same."""

    def __init__(self, entry):
        self.entry = entry
        self.actions = []

    def _id(self):
        return str(uuid.uuid5(uuid.NAMESPACE_URL, f"{self.entry['id']}/{len(self.actions)}")).upper()

    def add(self, identifier, **parameters):
        self.actions.append({"WFWorkflowActionIdentifier": "is.workflow.actions." + identifier,
                             "WFWorkflowActionParameters": parameters})

    def result(self, identifier, name, **parameters):
        """Adds an action and gives a reference to what it returns."""
        action_id = self._id()
        self.add(identifier, UUID=action_id, **parameters)
        return {"OutputUUID": action_id, "Type": "ActionOutput", "OutputName": name}

    def when(self, value, condition, then, text=None):
        """If `value` meets `condition`, does `then`."""
        group = self._id()
        extra = {} if text is None else {"WFConditionalActionString": text}
        self.add("conditional", GroupingIdentifier=group, WFControlFlowMode=0, WFCondition=condition,
                 WFInput={"Type": "Variable", "Variable": attachment(value)}, **extra)
        then()
        self.add("conditional", GroupingIdentifier=group, WFControlFlowMode=2, UUID=self._id())

    def answer(self, *parts):
        """Stops, handing back text."""
        self.add("output", WFOutput=text(*parts), WFNoOutputSurfaceBehavior="Do Nothing")

    def value(self, dictionary, key):
        return self.result("getvalueforkey", "Dictionary Value", WFInput=attachment(dictionary), WFDictionaryKey=key)


def attachment(reference):
    return {"Value": reference, "WFSerializationType": "WFTextTokenAttachment"}


def text(*parts):
    """Text with references in it."""
    string, attachments = "", {}
    for part in parts:
        if isinstance(part, dict):
            attachments["{%d, 1}" % len(string)] = part
            string += "\ufffc"
        else:
            string += part
    return {"Value": {"string": string, "attachmentsByRange": attachments}, "WFSerializationType": "WFTextTokenString"}


# The steps of each entry, after the test answer. `given` is the input as text.

def current_focus(steps, given):
    focus = steps.result("dnd.getfocus", "Current Focus")
    steps.when(focus, HAS_VALUE, lambda: steps.answer("The Focus that is on is ", focus, "."))
    steps.answer("No Focus is on.")


def on_or_off(steps, given, subject, turn_on, turn_off):
    needs = f"Say whether {subject} should be on or off."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    state = steps.value(asked, "state")
    steps.when(state, IS, lambda: turn_on(asked), text="on")
    steps.when(state, IS, lambda: turn_off(asked), text="off")
    steps.answer(needs)


def low_power(steps, given):
    def turn(on, word):
        def then(_):
            steps.add("lowpowermode.set", OnValue=on)
            steps.answer(f"Low Power Mode is {word}.")
        return then
    on_or_off(steps, given, "Low Power Mode", turn(True, "on"), turn(False, "off"))


def set_focus(steps, given):
    def turn_on(asked):
        until = steps.value(asked, "until")

        def with_an_end():
            end = steps.result("date", "Date", WFDateActionMode="Specified Date", WFDateActionDate=text(until))
            steps.add("dnd.set", Enabled=1, FocusModes=DO_NOT_DISTURB, AssertionType="Time", Time=text(end))
            steps.answer("Do Not Disturb is on until ", end, ".")

        steps.when(until, HAS_VALUE, with_an_end)
        steps.add("dnd.set", Enabled=1, FocusModes=DO_NOT_DISTURB, AssertionType="Turned Off")
        steps.answer("Do Not Disturb is on.")

    def turn_off(_):
        steps.add("dnd.set", Enabled=0, FocusModes=DO_NOT_DISTURB)
        steps.answer("Do Not Disturb is off.")

    on_or_off(steps, given, "Do Not Disturb", turn_on, turn_off)


BUILDERS = {"current_focus": current_focus, "low_power": low_power, "set_focus": set_focus}


def workflow(entry):
    steps = Steps(entry)
    name, version = entry["shortcutName"], entry["version"]
    steps.add("comment", WFCommentActionText=f"{name}, version {version}. Made for the Avenkin app.\n\n"
              f"{entry['touches']}\n\nGiven the text {TEST_INPUT}, it answers with its name and version and does "
              "nothing else. Keep the name as it is: Avenkin runs this Shortcut by its name.")
    given = steps.result("gettext", "Text", WFTextActionText=text({"Type": "ExtensionInput"}))
    steps.when(given, IS, lambda: steps.answer(f"{name} {version}"), text=TEST_INPUT)
    BUILDERS[entry["id"]](steps, given)
    return {
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowClientVersion": "3607.0.2",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4274264319, "WFWorkflowIconGlyphNumber": 59511},
        "WFWorkflowImportQuestions": [],
        "WFWorkflowTypes": [],
        "WFQuickActionSurfaces": [],
        "WFWorkflowInputContentItemClasses": ["WFStringContentItem"],
        "WFWorkflowOutputContentItemClasses": ["WFStringContentItem"],
        "WFWorkflowHasShortcutInputVariables": True,
        "WFWorkflowHasOutputFallback": False,
        "WFWorkflowActions": steps.actions,
    }


def main(arguments):
    unsigned = None
    if arguments[:1] == ["--unsigned"]:
        if len(arguments) < 2:
            sys.exit("--unsigned needs a folder")
        unsigned, arguments = pathlib.Path(arguments[1]), arguments[2:]
        unsigned.mkdir(parents=True, exist_ok=True)
    entries = [entry for entry in json.loads((RESOURCES / "ShortcutEntries.json").read_text())["entries"]
               if "file" in entry["source"]]
    unknown = set(arguments) - {entry["id"] for entry in entries}
    if unknown:
        sys.exit(f"not in the manifest: {', '.join(sorted(unknown))}")
    for entry in entries:
        if arguments and entry["id"] not in arguments:
            continue
        if entry["id"] not in BUILDERS:
            sys.exit(f"{entry['id']} is in the manifest and has no steps here")
        data = plistlib.dumps(workflow(entry), fmt=plistlib.FMT_BINARY)
        file_name = entry["source"]["file"]
        if unsigned:
            (unsigned / file_name).write_bytes(data)
            continue
        out = RESOURCES / "Shortcuts" / file_name
        out.parent.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory() as folder:
            source = pathlib.Path(folder) / file_name
            source.write_bytes(data)
            subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(source), "--output", str(out)],
                           check=True, timeout=60)
        print(f"{entry['id']}: {out.relative_to(ROOT)}, {out.stat().st_size} bytes")


if __name__ == "__main__":
    main(sys.argv[1:])
