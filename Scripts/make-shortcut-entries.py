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
IS, CONTAINS, HAS_VALUE, HAS_NO_VALUE = 4, 99, 100, 101

# The Focuses iOS comes with, by the name it stores. One the wearer made has an id of its own on each
# phone, so it can be turned off here and not on.
FOCUSES = {
    "Do Not Disturb": "com.apple.donotdisturb.mode.default",
    "Sleep": "com.apple.sleep.sleep-mode",
    "Work": "com.apple.focus.work",
    "Personal": "com.apple.focus.personal-time",
    "Driving": "com.apple.donotdisturb.mode.driving",
    "Fitness": "com.apple.donotdisturb.mode.workout",
    "Gaming": "com.apple.focus.gaming",
    "Mindfulness": "com.apple.focus.mindfulness",
    "Reading": "com.apple.focus.reading",
    "Reduce Interruptions": "com.apple.focus.reduce-interruptions",
}


class Steps:
    """The actions of one Shortcut, in order. Ids are made from the entry, so a rebuild is the same."""

    def __init__(self, entry):
        self.entry = entry
        self.actions = []

    def _id(self):
        return str(uuid.uuid5(uuid.NAMESPACE_URL, f"{self.entry['id']}/{len(self.actions)}")).upper()

    def add(self, identifier, **parameters):
        """`identifier` is one of Shortcuts' own actions by its short name, or another's in full."""
        full = identifier if identifier.startswith("com.apple.") else "is.workflow.actions." + identifier
        self.actions.append({"WFWorkflowActionIdentifier": full,
                             "WFWorkflowActionParameters": parameters})

    def result(self, identifier, name, **parameters):
        """Adds an action and gives a reference to what it returns."""
        action_id = self._id()
        self.add(identifier, UUID=action_id, **parameters)
        return {"OutputUUID": action_id, "Type": "ActionOutput", "OutputName": name}

    def when(self, value, condition, then, text=None):
        """If `value` meets `condition`, does `then`."""
        group = self._id()
        extra = {} if text is None else {"WFConditionalActionString": as_text(text)}
        self.add("conditional", GroupingIdentifier=group, WFControlFlowMode=0, WFCondition=condition,
                 WFInput={"Type": "Variable", "Variable": attachment(value)}, **extra)
        then()
        self.add("conditional", GroupingIdentifier=group, WFControlFlowMode=2, UUID=self._id())

    def answer(self, *parts):
        """Stops, handing back text."""
        self.add("output", WFOutput=text(*parts), WFNoOutputSurfaceBehavior="Do Nothing")

    def for_each(self, items, do):
        """Runs `do` for each of `items`, which is `ITEM` inside it."""
        group = self._id()
        self.add("repeat.each", GroupingIdentifier=group, WFControlFlowMode=0, WFInput=attachment(items))
        do()
        self.add("repeat.each", GroupingIdentifier=group, WFControlFlowMode=2, UUID=self._id())

    def set(self, name, value):
        self.add("setvariable", WFVariableName=name, WFInput=attachment(value))
        return variable(name)

    def collect(self, name, value):
        self.add("appendvariable", WFVariableName=name, WFInput=attachment(value))

    def text(self, *parts):
        return self.result("gettext", "Text", WFTextActionText=text(*parts))

    def count(self, name):
        """How many `name` holds, as text, so it is compared as text."""
        return self.text(self.result("count", "Count", WFCountType="Items", Input=attachment(variable(name))))

    def joined(self, name, separator="\n"):
        return self.result("text.combine", "Combined Text", WFTextSeparator="Custom",
                           WFTextCustomSeparator=separator, text=attachment(variable(name)))

    def first(self, name):
        return self.result("getitemfromlist", "Item from List", WFItemSpecifier="First Item",
                           WFInput=attachment(variable(name)))

    def value(self, dictionary, key):
        return self.result("getvalueforkey", "Dictionary Value", WFInput=attachment(dictionary), WFDictionaryKey=key)


def variable(name):
    return {"Type": "Variable", "VariableName": name}


ITEM = variable("Repeat Item")


def field(item, name, identifier):
    """One field of a found item: its shown name and the id the app that owns it gives it."""
    return {**item, "Aggrandizements": [{
        "Type": "WFPropertyVariableAggrandizement", "PropertyName": name,
        "PropertyUserInfo": {"WFLinkEntityContentPropertyUserInfoPropertyIdentifier": identifier}}]}


def app_action(bundle, name, identifier):
    """What Shortcuts keeps beside an action that belongs to another of Apple's apps."""
    return {"TeamIdentifier": "0000000000", "BundleIdentifier": bundle, "Name": name, "AppIntentIdentifier": identifier}


def as_text(value):
    return value if isinstance(value, str) else text(value)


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


def switch(steps, given, subject, turn):
    """An on or off entry with nothing else to it. `turn` adds the action for True or False."""
    def turned(on):
        def then(_):
            turn(on)
            steps.answer(f"{subject} is {'on' if on else 'off'}.")
        return then
    on_or_off(steps, given, subject, turned(True), turned(False))


def low_power(steps, given):
    switch(steps, given, "Low Power Mode",
           lambda on: steps.add("lowpowermode.set", operation="set", OnValue=on, ShowWhenRun=False))


def hotspot(steps, given):
    switch(steps, given, "Personal Hotspot",
           lambda on: steps.add("personalhotspot.set", operation="set", OnValue=on, ShowWhenRun=False))


def background_sounds(steps, given):
    def turn(on):
        state = steps.set("State", steps.text("true" if on else "false"))
        steps.add("com.apple.AccessibilityUtilities.AXSettingsShortcuts.AXToggleBackgroundSoundsIntent",
                  state=attachment(state))
    switch(steps, given, "Background Sounds", turn)


def set_focus(steps, given):
    def turn_on(asked):
        until, name = steps.value(asked, "until"), steps.value(asked, "focus")

        def turn_on_one(focus):
            mode = {"Identifier": FOCUSES[focus], "DisplayString": focus}

            def with_an_end():
                end = steps.result("date", "Date", WFDateActionMode="Specified Date", WFDateActionDate=text(until))
                steps.add("dnd.set", Operation="Turn", Enabled=True, FocusModes=mode, AssertionType="Time", Time=text(end))
                steps.answer(f"{focus} is on until ", end, ".")

            steps.when(until, HAS_VALUE, with_an_end)
            steps.add("dnd.set", Operation="Turn", Enabled=True, FocusModes=mode, AssertionType="Turned Off")
            steps.answer(f"{focus} is on.")

        steps.when(name, HAS_NO_VALUE, lambda: turn_on_one("Do Not Disturb"))
        for focus in FOCUSES:
            steps.when(name, IS, lambda: turn_on_one(focus), text=focus)
        steps.answer("That Focus can't be turned on here. These can: " + ", ".join(FOCUSES) + ".")

    def turn_off(_):
        current = steps.result("dnd.getfocus", "Current Focus")
        steps.when(current, HAS_NO_VALUE, lambda: steps.answer("No Focus is on."))
        was = steps.text(current)
        steps.add("dnd.set", Operation="Turn", Enabled=False, FocusModes=attachment(current))
        steps.answer(was, " is off.")

    on_or_off(steps, given, "the Focus", turn_on, turn_off)


def clock_alarm(steps, given):
    needs = "Say which alarm, by its name or by its hour and minute, and whether it should be on or off."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    name, wanted_time = steps.value(asked, "name"), steps.text(steps.value(asked, "hour"), ":", steps.value(asked, "minute"))
    alarms = steps.result("com.apple.mobiletimer-framework.MobileTimerIntents.MTGetAlarmsIntent", "Alarms",
                          AppIntentDescriptor=app_action("com.apple.mobiletimer", "Clock", "AlarmEntity"))

    def look():
        label = steps.text(field(ITEM, "Label", "label"))
        time = steps.text(field(ITEM, "Hours", "hours"), ":", field(ITEM, "Minutes", "minutes"))

        def fits():
            steps.collect("Fits", ITEM)
            steps.collect("Names", steps.text(label, " (", time, ")"))

        steps.when(name, HAS_VALUE, lambda: steps.when(label, CONTAINS, fits, text=name))
        steps.when(name, HAS_NO_VALUE, lambda: steps.when(time, IS, fits, text=wanted_time))

    steps.for_each(alarms, look)
    many = steps.count("Fits")
    steps.when(many, IS, lambda: steps.answer("No alarm fits, so nothing was changed. ", needs), text="0")

    def switch_it():
        found = steps.joined("Names")

        def turned(word, stored):
            def then():
                state = steps.set("State", steps.text(stored))
                steps.add("com.apple.mobiletimer-framework.MobileTimerIntents.MTToggleAlarmIntent", operation="turn",
                          alarm=attachment(steps.first("Fits")), state=attachment(state), ShowWhenRun=False,
                          AppIntentDescriptor=app_action("com.apple.mobiletimer", "Clock", "ToggleAlarmIntent"))
                steps.answer("The alarm ", found, f" is {word}.")
            return then

        state = steps.value(asked, "state")
        steps.when(state, IS, turned("on", "true"), text="on")
        steps.when(state, IS, turned("off", "false"), text="off")
        steps.answer(needs)

    steps.when(many, IS, switch_it, text="1")
    steps.answer("More than one alarm fits, so nothing was changed:\n", steps.joined("Names"))


NOTES = "com.apple.mobilenotes"


def notes(steps, limit, **contains):
    """The notes whose Name or Body contains some text, the last changed first."""
    templates = [{"Operator": CONTAINS, "Property": name, "Removable": True, "Values": {"String": text(value)}}
                 for name, value in contains.items()]
    return steps.result(
        "filter.notes", "Notes",
        AppIntentDescriptor={**app_action(NOTES, "Notes", "NoteEntity"), "ActionRequiresAppInstallation": True},
        WFContentItemSortProperty="Last Modified Date", WFContentItemSortOrder="Latest First",
        WFContentItemLimitEnabled=True, WFContentItemLimitNumber=limit,
        WFContentItemFilter={"WFSerializationType": "WFContentPredicateTableTemplate", "Value": {
            "WFActionParameterFilterPrefix": 1, "WFContentPredicateBoundedDate": False,
            "WFActionParameterFilterTemplates": templates}})


NOTE_NAME = field(ITEM, "Name", "name")


def find_notes(steps, given):
    needs = "Say some words that are in the note or in its title."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    words, title = steps.value(asked, "words"), steps.value(asked, "title")

    def find(**contains):
        return lambda: steps.set("Notes", notes(steps, 3, **contains))

    # A find that is given empty text might find every note, so each way of asking has its own.
    def by_words():
        steps.when(title, HAS_VALUE, find(Body=words, Name=title))
        steps.when(title, HAS_NO_VALUE, find(Body=words))

    def by_title():
        steps.when(title, HAS_NO_VALUE, lambda: steps.answer(needs))
        find(Name=title)()

    steps.when(words, HAS_VALUE, by_words)
    steps.when(words, HAS_NO_VALUE, by_title)
    steps.when(variable("Notes"), HAS_NO_VALUE, lambda: steps.answer("No note fits."))

    def read():
        changed = steps.result("format.date", "Formatted Date", WFDateFormatStyle="Custom", WFDateFormat="yyyy-MM-dd HH:mm",
                               WFDate=text(field(ITEM, "Last Modified Date", "modificationDate")))
        start = steps.result("text.match", "Matches", WFMatchTextCaseSensitive=False,
                             WFMatchTextPattern="^[\\s\\S]{1,550}", text=text(field(ITEM, "Body", "content")))
        steps.collect("Found", steps.text(NOTE_NAME, " (changed ", changed, "):\n", start))

    steps.for_each(variable("Notes"), read)
    steps.answer("The notes that fit, the last changed first, 3 at most and each cut short:\n\n",
                 steps.joined("Found", "\n\n"))


def add_to_note(steps, given):
    needs = "Say which note, by its title, and what to add to it."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    wanted, words = steps.value(asked, "note"), steps.value(asked, "text")
    steps.when(wanted, HAS_NO_VALUE, lambda: steps.answer(needs))
    steps.when(words, HAS_NO_VALUE, lambda: steps.answer(needs))
    steps.set("Notes", notes(steps, 10, Name=wanted))
    steps.when(variable("Notes"), HAS_NO_VALUE,
               lambda: steps.answer("No note has that in its title, so nothing was added."))

    def look():
        name = steps.text(NOTE_NAME)
        steps.collect("Titles", name)
        steps.when(name, IS, lambda: steps.collect("Exact", ITEM), text=wanted)

    steps.for_each(variable("Notes"), look)

    def add_to(name):
        def then():
            note = steps.first(name)
            title = steps.text({**note, "Aggrandizements": NOTE_NAME["Aggrandizements"]})

            def as_checklist():
                steps.add("com.apple.mobilenotes.CreateChecklistItemLinkAction", name=text(words),
                          noteEntity=attachment(note), OpenWhenRun=False, ShowWhenRun=False,
                          AppIntentDescriptor=app_action(NOTES, "Notes", "CreateChecklistItemLinkAction"))
                steps.answer("Added a checklist item to the note ", title, ".")

            steps.when(steps.value(asked, "as"), IS, as_checklist, text="checklist item")
            steps.add("appendnote", WFNote=attachment(note), WFInput=text(words), operation="append",
                      ignoreWhitespace=True, ShowWhenRun=False,
                      AppIntentDescriptor=app_action(NOTES, "Notes", "AppendToNoteLinkAction"))
            steps.answer("Added to the note ", title, ".")
        return then

    # Two notes with the very title asked for are not chosen between, and nor are several near ones.
    steps.when(steps.count("Exact"), IS, add_to("Exact"), text="1")
    steps.when(steps.count("Notes"), IS, add_to("Notes"), text="1")
    steps.answer("More than one note fits, so nothing was added. Say the full title:\n", steps.joined("Titles"))


BUILDERS = {
    "current_focus": current_focus,
    "set_focus": set_focus,
    "low_power": low_power,
    "hotspot": hotspot,
    "background_sounds": background_sounds,
    "clock_alarm": clock_alarm,
    "find_notes": find_notes,
    "add_to_note": add_to_note,
}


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
            source, signed = pathlib.Path(folder) / file_name, pathlib.Path(folder) / f"signed {file_name}"
            source.write_bytes(data)
            subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(source), "--output", str(signed)],
                           check=True, timeout=60)
            # A copy, never the signing tool's own file: those disappeared from the folder later.
            out.write_bytes(signed.read_bytes())
        print(f"{entry['id']}: {out.relative_to(ROOT)}, {out.stat().st_size} bytes")


if __name__ == "__main__":
    main(sys.argv[1:])
