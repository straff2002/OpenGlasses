#!/usr/bin/env python3
"""Makes the ready-made Shortcuts the app offers, from the bundled manifest.

    Scripts/make-shortcut-entries.py                 write and sign every entry
    Scripts/make-shortcut-entries.py low_power       only these ids
    Scripts/make-shortcut-entries.py --unsigned DIR  write unsigned files to DIR, to read or compare

The names and versions come from OpenGlasses/Sources/Resources/ShortcutEntries.json; the steps are
below, one function per entry id.

A version is the day the entry's steps last changed, 20261226, written 2026.12.26 in the Shortcut. A
change to the steps needs a new date, or a phone that has the old one is never offered the new one. An
entry that did not change keeps its date, whatever the app's version: a new one means the wearer has to
delete it, add it and answer Shortcuts' questions again. A second change on the day a version shipped
takes the next day's date.

Signing needs a Mac signed in to iCloud: `shortcuts sign` sends each file to Apple. The signed files
go in OpenGlasses/Sources/Resources/Shortcuts. The file's name is the name Shortcuts gives it.
Scripts/check-shortcut-files.py then says whether every signed file holds the steps made here; CI runs it.

Every entry keeps one contract: text in, text out; with nothing, or the wrong thing, it says what it
needs and changes nothing. An entry does its own job and nothing else: no steps for the app to test it.
"""
import datetime
import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "OpenGlasses/Sources/Resources"
IS, IS_NOT, CONTAINS, LACKS, HAS_VALUE, HAS_NO_VALUE = 4, 5, 99, 999, 100, 101
COMPARISONS = (IS, IS_NOT, CONTAINS, LACKS)
MARK = "="  # goes before both sides of a comparison, so that neither is empty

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
    """The actions of one Shortcut, in order. Ids are made from the entry, so a rebuild is the same.

    Shortcuts stops with "Please choose a value for each parameter in this action" when a step is
    given nothing, and most of what is read here can be nothing: an input that was not said, a message
    with no words, a sender with no name. So a step that compares, searches or counts never is.
    """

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
        """If `value` meets `condition`, does `then`. `text` that is worked out must not be empty when
        the condition is CONTAINS or LACKS: ask first whether it has a value."""
        if condition in COMPARISONS:
            value = self.text(MARK, value)
        group = self._id()
        extra = {}
        if text is not None:
            parts = (MARK, text) if condition in (IS, IS_NOT) else (text,)
            extra["WFConditionalActionString"] = as_text(*parts)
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
        counted = f"{name} counted"
        self.set(counted, self.text("0"))
        self.when(variable(name), HAS_VALUE, lambda: self.set(counted, self.text(
            self.result("count", "Count", WFCountType="Items", Input=attachment(variable(name))))))
        return variable(counted)

    def joined(self, name, separator="\n"):
        return self.result("text.combine", "Combined Text", WFTextSeparator="Custom",
                           WFTextCustomSeparator=separator, text=attachment(variable(name)))

    def first(self, name):
        return self.result("getitemfromlist", "Item from List", WFItemSpecifier="First Item",
                           WFInput=attachment(variable(name)))

    def first_of(self, items):
        return self.result("getitemfromlist", "Item from List", WFItemSpecifier="First Item", WFInput=attachment(items))

    def number(self, value):
        """A number for a find step. One written straight into the step is dropped without a word."""
        return self.result("number", "Number", WFNumberActionNumber=value)

    def number_in(self, value):
        return self.first_of(self.result("detect.number", "Numbers", WFInput=attachment(self.text(value))))

    def matches(self, value, pattern):
        """What in `value` fits the pattern: no value when nothing does. Never minds capitals. A line
        break is added at the end, where `$` still fits before it."""
        return self.result("text.match", "Matches", WFMatchTextCaseSensitive=False,
                           WFMatchTextPattern=pattern, text=text(value, "\n"))

    def replaced(self, value, pattern, replacement):
        return self.result("text.replace", "Updated Text", WFInput=text(value), WFReplaceTextFind=pattern,
                           WFReplaceTextReplace=replacement, WFReplaceTextRegularExpression=True,
                           WFReplaceTextCaseSensitive=False)

    def one_line(self, value):
        """On one line, so no message can pass itself off as two, and without the invisible
        characters that pad the start of a mail."""
        padded = self.replaced(self.text(value, "\n"), r"[\s\x0B\x85\u200B-\u200F\u034F\uFEFF\u00AD\uFFFC]+", " ")
        return self.replaced(padded, " $", "")

    def value(self, dictionary, key):
        """What `dictionary` has for `key`: no value when it has none. Never a path like "person.name":
        Shortcuts stops with "Could not evaluate the key path" when the first part of one is missing."""
        if "." in key:
            raise SystemExit(f"{key}: a path stops the Shortcut when a part is missing. Ask for one key at a time.")
        return self.result("getvalueforkey", "Dictionary Value", WFInput=attachment(dictionary), WFDictionaryKey=key)


def variable(name):
    return {"Type": "Variable", "VariableName": name}


ITEM = variable("Repeat Item")


def field(item, name, identifier):
    """One field of a found item: its shown name and the id the app that owns it gives it."""
    return {**item, "Aggrandizements": [{
        "Type": "WFPropertyVariableAggrandizement", "PropertyName": name,
        "PropertyUserInfo": {"WFLinkEntityContentPropertyUserInfoPropertyIdentifier": identifier}}]}


def item_property(item, name):
    """One property of what Shortcuts itself hands over, such as a notification, by its shown name."""
    return {**item, "Aggrandizements": [{"Type": "WFPropertyVariableAggrandizement", "PropertyName": name}]}


def app_action(bundle, name, identifier):
    """What Shortcuts keeps beside an action that belongs to another of Apple's apps."""
    return {"TeamIdentifier": "0000000000", "BundleIdentifier": bundle, "Name": name, "AppIntentIdentifier": identifier}


def as_text(*parts):
    return "".join(parts) if all(isinstance(part, str) for part in parts) else text(*parts)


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


# The steps of each entry. `given` is the input as text.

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
        start = steps.matches(field(ITEM, "Body", "content"), r"^[\s\S]{1,550}")
        steps.collect("Found", steps.text(NOTE_NAME, " (changed ", changed, "):\n", start))

    steps.for_each(variable("Notes"), read)
    steps.answer("The notes that fit, the last changed first, 3 at most and each cut short:\n\n",
                 steps.joined("Found", "\n\n"))


def one_note(steps, wanted, nothing_done, then):
    """Does `then` with the one note `wanted` names. With several, only with the one of that very title."""
    steps.set("Notes", notes(steps, 10, Name=wanted))
    steps.when(variable("Notes"), HAS_NO_VALUE,
               lambda: steps.answer(f"No note has that in its title, so {nothing_done}."))

    def look():
        name = steps.text(NOTE_NAME)
        steps.collect("Titles", name)
        steps.when(name, IS, lambda: steps.collect("Exact", ITEM), text=wanted)

    steps.for_each(variable("Notes"), look)

    def with_first(name):
        def do():
            note = steps.first(name)
            then(note, steps.text({**note, "Aggrandizements": NOTE_NAME["Aggrandizements"]}))
        return do

    # Two notes with the very title asked for are not chosen between, and nor are several near ones.
    steps.when(steps.count("Exact"), IS, with_first("Exact"), text="1")
    steps.when(steps.count("Notes"), IS, with_first("Notes"), text="1")
    steps.answer(f"More than one note fits, so {nothing_done}. Say the full title:\n", steps.joined("Titles"))


def add_to_note(steps, given):
    needs = "Say which note, by its title, and what to add to it."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    wanted, words = steps.value(asked, "note"), steps.value(asked, "text")
    steps.when(wanted, HAS_NO_VALUE, lambda: steps.answer(needs))
    steps.when(words, HAS_NO_VALUE, lambda: steps.answer(needs))

    def add(note, title):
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

    one_note(steps, wanted, "nothing was added", add)


def tick_item(steps, given):
    needs = "Say which note, by its title, and which item on its checklist."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    wanted, item = steps.value(asked, "note"), steps.value(asked, "item")
    steps.when(wanted, HAS_NO_VALUE, lambda: steps.answer(needs))
    steps.when(item, HAS_NO_VALUE, lambda: steps.answer(needs))

    def tick(note, title):
        def change(operation, said):
            def then():
                steps.add(f"{NOTES}.SetChecklistItemCheckedLinkActionv2", changeOperation=operation,
                          note=attachment(note), matchingText=attachment(steps.text(item)), ShowWhenRun=False,
                          AppIntentDescriptor=app_action(NOTES, "Notes", "SetChecklistItemCheckedLinkActionv2"))
                steps.answer(f"Asked Notes to {said} “", item, "” in the note ", title,
                             ". Notes doesn't say whether that item was there.")
            return then
        steps.when(steps.value(asked, "state"), IS, change("uncheck", "untick"), text="not done")
        change("check", "tick")()

    one_note(steps, wanted, "nothing was ticked", tick)


def make_note(steps, given):
    needs = "Say what the note should say."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    title, words = steps.value(asked, "title"), steps.value(asked, "text")
    steps.when(words, HAS_NO_VALUE, lambda: steps.answer(needs))

    def make(**name):
        steps.add(f"{NOTES}.SharingExtension", WFCreateNoteInput=text(words), interpretAsMarkdown=True,
                  OpenWhenRun=False, ShowWhenRun=False,
                  AppIntentDescriptor=app_action(NOTES, "Notes", "CreateNoteLinkAction"), **name)

    def with_title():
        make(name=text(title))
        steps.answer("Made the note ", title, ".")

    steps.when(title, HAS_VALUE, with_title)
    make()
    steps.answer("Made a note.")


def pin_note(steps, given):
    needs = "Say which note, by its title, and whether to pin or unpin it."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    wanted = steps.value(asked, "note")
    steps.when(wanted, HAS_NO_VALUE, lambda: steps.answer(needs))

    def pin(note, title):
        def change(operation, said):
            def then():
                steps.add(f"{NOTES}.PinNotesLinkAction", operation=operation, entities=attachment(note), ShowWhenRun=False,
                          AppIntentDescriptor=app_action(NOTES, "Notes", "PinNotesLinkAction"))
                steps.answer(f"{said} the note ", title, ".")
            return then
        steps.when(steps.value(asked, "state"), IS, change("remove", "Unpinned"), text="unpin")
        change("add", "Pinned")()

    one_note(steps, wanted, "nothing was changed", pin)


# Messages and mail.
#
# What is left out is left out here, inside the Shortcut, so it never reaches Avenkin.

# A sender Messages has a name for. It gives none for one in Unknown Senders; a bare number or an
# address is nobody the wearer has saved either.
KNOWN_SENDER = r"^(?!.*@).*\p{L}"

# A sign-in or payment code: 4 to 8 digits, perhaps in two halves, near a word for one.
CODE_WORD = (r"(?:code|passwor[dt]|passwort|(?<!\p{L})(?:otp|pin|tan|2fa|kod)(?!\p{L})|verif|c[oó]digo|codice|κωδικ|"
             r"код|пароль|コード|認証|验证码|驗證碼|確認碼|校验码|인증|비밀번호|رمز|קוד|कोड|ओटीपी|รหัส|mã xác)")
CODE_DIGITS = r"(?<![\d.,])\d(?:[ -]?\d){3,7}(?!\d)"
CODE = f"{CODE_WORD}[\\s\\S]{{0,60}}?{CODE_DIGITS}|{CODE_DIGITS}[\\s\\S]{{0,60}}?{CODE_WORD}"

# How Shortcuts writes yes and no as text.
YES, NO = r"^\s*(yes|true|1)\s*$", r"^\s*(no|false|0)\s*$"


def find_dated(steps, bundle, app, entity, output, date, days, limit):
    """The newest `limit` items of the last `days` days, by the find that belongs to one of Apple's apps."""
    return steps.result(
        f"{bundle}.{entity}", output,
        AppIntentDescriptor={**app_action(bundle, app, entity), "ActionRequiresAppInstallation": True},
        WFContentItemSortProperty=date, WFContentItemSortOrder="Latest First",
        WFContentItemLimitEnabled=True, WFContentItemLimitNumber=text(steps.number(limit)),
        WFContentItemFilter={"WFSerializationType": "WFContentPredicateTableTemplate", "Value": {
            "WFActionParameterFilterPrefix": 1, "WFContentPredicateBoundedDate": False,
            "WFActionParameterFilterTemplates": [{
                "Operator": 1001, "Property": date, "Removable": True,
                "Values": {"Unit": 16, "Number": text(days)}}]}})


def asked_for(steps, given):
    """The input as a dictionary, for an entry that needs nothing said: run by hand it is given no text."""
    steps.set("Asked", steps.text("{}"))
    steps.when(steps.matches(given, r"\S"), HAS_VALUE, lambda: steps.set("Asked", given))
    return steps.result("detect.dictionary", "Dictionary", WFInput=attachment(variable("Asked")))


def person_asked(steps, asked):
    """Who was asked for, their name and their addresses: no value when nobody was."""
    who = steps.value(asked, "person")

    def named():
        steps.set("Person", steps.value(who, "name"))
        steps.set("Addresses", steps.value(who, "handles"))

    steps.when(who, HAS_VALUE, named)
    return variable("Person"), variable("Addresses")


def days_asked(steps, asked, usual):
    steps.set("Days", steps.number(usual))
    given = steps.value(asked, "days")
    steps.when(given, HAS_VALUE, lambda: steps.set("Days", steps.number_in(given)))
    return variable("Days")


def drop(steps):
    steps.set("Keep", steps.text("no"))


def drop_the_read(steps, asked):
    """When only unread was asked for, drops what is read, and notes it when the phone's answer can't be told."""
    def only_unread():
        state = steps.text(field(ITEM, "isRead", "isRead"))

        def not_unread():
            drop(steps)
            steps.when(steps.matches(state, YES), HAS_NO_VALUE, lambda: steps.collect("Unclear", steps.text("1")))

        steps.when(steps.matches(state, NO), HAS_NO_VALUE, not_unread)

    steps.when(steps.value(asked, "which"), IS, only_unread, text="unread")


def when_it_came(steps, identifier):
    return steps.result("format.date", "Formatted Date", WFDateFormatStyle="Custom", WFDateFormat="yyyy-MM-dd HH:mm",
                        WFDate=text(field(ITEM, identifier, identifier)))


def keep_unless_a_code(steps, words, keep):
    code = steps.matches(words, CODE)
    steps.when(code, HAS_VALUE, lambda: steps.collect("Codes", steps.text("1")))
    steps.when(code, HAS_NO_VALUE, keep)


def hand_over(steps, what, days, left_out):
    """The header is always one line and each item is one line after it: Avenkin orders them by that."""
    steps.when(steps.count("Unclear"), IS_NOT, lambda: steps.answer(
        "This phone doesn't say which are read in a way this Shortcut knows. Ask again for all of them."), text="0")
    steps.when(steps.count("Found"), IS, lambda: steps.answer(
        f"No {what} fits, from the last ", days, " days. ", *left_out), text="0")
    steps.answer(f"From the last ", days, " days. ", *left_out, "\n", steps.joined("Found"))


def read_messages(steps, given):
    asked = asked_for(steps, given)
    (person, _), wanted = person_asked(steps, asked), steps.value(asked, "words")
    days = days_asked(steps, asked, 2)
    # They don't come newest first, so many are fetched and Avenkin orders what is handed over.
    found = find_dated(steps, "com.apple.MobileSMS", "Messages", "MessageEntity", "Messages", "date", days, 100)

    def look():
        sender = steps.text(field(ITEM, "author", "author"))
        words = steps.one_line(field(ITEM, "body", "body"))
        conversation = steps.one_line(field(ITEM, "conversation", "conversation"))
        steps.set("Who", sender)
        steps.when(steps.matches(conversation, r"\S"), HAS_VALUE, lambda: steps.when(
            conversation, IS_NOT, lambda: steps.set("Who", steps.text(sender, " in ", conversation)), text=sender))
        steps.set("Keep", steps.text("yes"))
        steps.when(person, HAS_VALUE, lambda: steps.when(variable("Who"), LACKS, lambda: drop(steps), text=person))
        steps.when(wanted, HAS_VALUE, lambda: steps.when(words, LACKS, lambda: drop(steps), text=wanted))
        drop_the_read(steps, asked)

        def keep():
            start = steps.matches(words, r"^ ?\S[^\n]{0,149}")
            steps.set("Words", steps.text("(no words, such as a photo)"))
            steps.when(start, HAS_VALUE, lambda: steps.set("Words", steps.text(start)))
            steps.collect("Found", steps.text(when_it_came(steps, "date"), " | ", variable("Who"), " | ", variable("Words")))

        def judge():
            known = steps.matches(sender, KNOWN_SENDER)
            steps.when(known, HAS_NO_VALUE, lambda: steps.collect("Unknown", steps.text("1")))
            steps.when(known, HAS_VALUE, lambda: keep_unless_a_code(steps, words, keep))

        steps.when(variable("Keep"), IS, judge, text="yes")

    steps.for_each(found, look)
    hand_over(steps, "message", days, ["Left out: ", steps.count("Unknown"), " from unknown senders, ",
                                       steps.count("Codes"), " that looked like a sign-in code."])


def find_mail(steps, given):
    asked = asked_for(steps, given)
    person, addresses = person_asked(steps, asked)
    wanted = steps.value(asked, "words")
    days = days_asked(steps, asked, 7)
    found = find_dated(steps, "com.apple.mobilemail", "Mail", "MailMessageEntity", "Emails", "dateReceived", days, 50)

    def look():
        sender = steps.set("Sender", field(ITEM, "sender", "sender"))
        name = steps.one_line(sender)
        address = steps.text(item_property(sender, "Email Addresses"))
        subject = steps.one_line(field(ITEM, "subject", "subject"))
        body = steps.one_line(field(ITEM, "body", "body"))
        steps.set("Keep", steps.text("yes"))

        def by_person():
            drop(steps)
            steps.when(steps.text(name, " ", address), CONTAINS, lambda: steps.set("Keep", steps.text("yes")), text=person)
            steps.when(steps.matches(address, r"\S"), HAS_VALUE, lambda: steps.when(
                addresses, CONTAINS, lambda: steps.set("Keep", steps.text("yes")), text=address))

        steps.when(person, HAS_VALUE, by_person)
        steps.when(wanted, HAS_VALUE, lambda: steps.when(
            steps.text(subject, " ", body), LACKS, lambda: drop(steps), text=wanted))
        steps.when(steps.matches(field(ITEM, "isJunk", "isJunk"), YES), HAS_VALUE, lambda: drop(steps))
        drop_the_read(steps, asked)

        def keep():
            start = steps.matches(body, r"^ ?\S[^\n]{0,199}")
            steps.collect("Found", steps.text(when_it_came(steps, "dateReceived"), " | ", name, " <", address, "> | ",
                                              subject, " | ", start))

        # Only the start is handed over, so only a little past it is looked at for a code.
        steps.when(variable("Keep"), IS, lambda: keep_unless_a_code(
            steps, steps.text(subject, " ", steps.matches(body, r"^[^\n]{1,300}")), keep), text="yes")

    steps.for_each(found, lambda: steps.when(steps.count("Found"), IS_NOT, look, text="6"))
    hand_over(steps, "mail", days, ["6 at most, each cut short. Left out: ", steps.count("Codes"),
                                    " that looked like a sign-in code."])


def mark_conversation(steps, given):
    needs = "Say which conversation, by its full name in Messages, and whether it is read or unread."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    name = steps.value(asked, "conversation")
    steps.when(name, HAS_NO_VALUE, lambda: steps.answer(needs))
    bundle = "com.apple.MobileSMS"
    steps.set("Conversations", steps.result(
        f"{bundle}.ConversationEntity", "Conversations",
        AppIntentDescriptor={**app_action(bundle, "Messages", "ConversationEntity"), "ActionRequiresAppInstallation": True},
        WFContentItemFilter={"WFSerializationType": "WFContentPredicateTableTemplate", "Value": {
            "WFActionParameterFilterPrefix": 1, "WFContentPredicateBoundedDate": False,
            "WFActionParameterFilterTemplates": [{"Operator": IS, "Property": "displayName", "Removable": True,
                                                  "Values": {"String": text(name)}}]}}))

    def mark(word, unread):
        def then():
            state = steps.set("State", steps.text(unread))
            steps.add(f"{bundle}.MarkConversationAsUnreadIntent", operation="mark", OpenWhenRun=False,
                      conversation=attachment(steps.first("Conversations")), unreadState=attachment(state),
                      AppIntentDescriptor=app_action(bundle, "Messages", "MarkConversationAsUnreadIntent"))
            steps.answer("The conversation ", name, f" is marked as {word}.")
        return then

    def the_one():
        state = steps.value(asked, "state")
        steps.when(state, IS, mark("read", "false"), text="read")
        steps.when(state, IS, mark("unread", "true"), text="unread")
        steps.answer(needs)

    many = steps.count("Conversations")
    steps.when(many, IS, the_one, text="1")
    steps.when(many, IS, lambda: steps.answer("No conversation has that name, so nothing was changed."), text="0")
    steps.answer("More than one conversation has that name, so nothing was changed.")


# Sound, calls, the screen and accessibility.

def silent_mode(steps, given):
    def turn(on):
        state = steps.set("State", steps.text("true" if on else "false"))
        steps.add("com.apple.shortcuts.SetSilentModeAction", operation="turn", state=attachment(state), ShowWhenRun=False,
                  AppIntentDescriptor=app_action("com.apple.shortcuts", "Shortcuts", "SetSilentModeAction"))
    switch(steps, given, "Silent Mode", turn)


def announce_notifications(steps, given):
    switch(steps, given, "Announce Notifications",
           lambda on: steps.add("announcenotifications.set", operation="set", OnValue=on, ShowWhenRun=False))


def silence_unknown_callers(steps, given):
    switch(steps, given, "Silence Unknown Callers",
           lambda on: steps.add("silenceunknowncallers.set", operation="set", OnValue=on, ShowWhenRun=False))


VOLUMES = {"ringtone": "Ringtone", "alarms and timers": "Alarms & Timers", "alerts": "Alerts & System Sounds", "media": "Media"}


def volume(steps, given):
    needs = "Say which volume, and how loud from 0 to 100 in tens."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    which, level = steps.value(asked, "which"), steps.value(asked, "level")
    # The assistant is heard at the media volume, so silencing that would cut it off.
    steps.when(which, IS, lambda: steps.when(level, IS, lambda: steps.answer(
        "The assistant speaks at the media volume, so it isn't turned down to nothing here. 10 is the lowest."), text="0"),
        text="media")
    for tens in range(11):
        steps.when(level, IS, lambda: steps.set("Level", steps.number(tens / 10)), text=str(tens * 10))
    steps.when(variable("Level"), HAS_NO_VALUE, lambda: steps.answer(needs))

    def set_it(setting, said):
        def then():
            steps.add("setvolume", WFVolumeSetting=setting, WFVolume=attachment(variable("Level")))
            steps.answer(f"The volume for {said} is ", level, " out of 100.")
        return then

    for said, setting in VOLUMES.items():
        steps.when(which, IS, set_it(setting, said), text=said)
    steps.answer(needs)


def chosen_switch(steps, given, needs, options):
    """One on or off entry over several settings. Each option adds its action for True or False."""
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    setting, state = steps.value(asked, "setting"), steps.value(asked, "state")

    def option(name, turn):
        def turned(on):
            def then():
                turn(on)
                steps.answer(f"{name[0].upper()}{name[1:]} is {'on' if on else 'off'}.")
            return then

        def then():
            steps.when(state, IS, turned(True), text="on")
            steps.when(state, IS, turned(False), text="off")
        return then

    for name, turn in options.items():
        steps.when(setting, IS, option(name, turn), text=name)
    steps.answer(needs)


def screen(steps, given):
    chosen_switch(steps, given, "Say orientation lock or dark appearance, and on or off.", {
        "orientation lock": lambda on: steps.add("orientationlock.set", operation="set", OnValue=on, ShowWhenRun=False),
        "dark appearance": lambda on: steps.add("appearance", operation="set", style="dark" if on else "light",
                                                ShowWhenRun=False),
    })


ACCESSIBILITY = {
    "Live Captions": "LiveCaptions", "LED flash for alerts": "LEDFlash", "mono audio": "MonoAudio",
    "audio descriptions": "AudioDescriptions", "vehicle motion cues": "VehicleMotionCues",
    "increase contrast": "Contrast", "reduce white point": "WhitePoint", "smart invert": "SmartInvert",
    "classic invert": "ClassicInvert", "colour filters": "ColorFilters", "reduce motion": "ReduceMotion",
}


def accessibility(steps, given):
    def turning(stored):
        def turn(on):
            state = steps.set("State", steps.text("true" if on else "false"))
            steps.add(f"com.apple.AccessibilityUtilities.AXSettingsShortcuts.AXToggle{stored}Intent",
                      state=attachment(state))
        return turn
    chosen_switch(steps, given, "Say which setting, and on or off: " + ", ".join(ACCESSIBILITY) + ".",
                  {name: turning(stored) for name, stored in ACCESSIBILITY.items()})


# The Clock.

def clock_step(steps, action, output=None, **parameters):
    descriptor = app_action("com.apple.mobiletimer", "Clock", action)
    return steps.result(f"com.apple.mobiletimer.{action}", output or action, ShowWhenRun=False,
                        AppIntentDescriptor=descriptor, **parameters)


def clock_alarms(steps, given):
    alarms = steps.result("com.apple.mobiletimer-framework.MobileTimerIntents.MTGetAlarmsIntent", "Alarms",
                          AppIntentDescriptor=app_action("com.apple.mobiletimer", "Clock", "AlarmEntity"))

    def look():
        days = steps.result("text.combine", "Combined Text", WFTextSeparator="Custom", WFTextCustomSeparator=", ",
                            text=attachment(field(ITEM, "Repeat Days", "repeatDays")))
        steps.collect("Found", steps.text(
            "hour ", field(ITEM, "Hours", "hours"), ", minute ", field(ITEM, "Minutes", "minutes"),
            " | ", field(ITEM, "Label", "label"), " | on: ", field(ITEM, "Is Enabled", "enabled"), " | repeats: ", days))

    steps.for_each(alarms, look)
    steps.when(steps.count("Found"), IS, lambda: steps.answer("There are no alarms in Clock."), text="0")
    steps.answer("The alarms in Clock:\n", steps.joined("Found"))


WEEK = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
REPEATS = {"every day": WEEK, "weekdays": WEEK[:5], "weekends": WEEK[5:], **{day: [day] for day in WEEK}}


def new_clock_alarm(steps, given):
    needs = "Say the time as hours and minutes on the 24-hour clock, such as 06:45."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    time, name, repeat = steps.value(asked, "time"), steps.value(asked, "name"), steps.value(asked, "repeat")
    steps.when(steps.matches(time, r"^\s*([01]?\d|2[0-3]):[0-5]\d\s*$"), HAS_NO_VALUE, lambda: steps.answer(needs))
    at = steps.result("detect.date", "Dates", WFInput=attachment(steps.text(time)))

    def make(**repeats):
        steps.add("com.apple.mobiletimer-framework.MobileTimerIntents.MTCreateAlarmIntent", OpenWhenRun=False,
                  name=text(name), dateComponents=text(at), **repeats,
                  AppIntentDescriptor=app_action("com.apple.mobiletimer", "Clock", "CreateAlarmIntent"))

    def repeating(option, days):
        def then():
            split = steps.result("text.split", "Split Text", WFTextSeparator="New Lines", text=text("\n".join(days)))
            make(repeats=attachment(split))
            steps.answer("An alarm is set in Clock for ", time, f", {option}.")
        return then

    for option, days in REPEATS.items():
        steps.when(repeat, IS, repeating(option, days), text=option)
    make()
    steps.answer("An alarm is set in Clock for ", time, ", once.")


def clock_timer(steps, given):
    needs = "Say start with a number of minutes, or pause, resume, cancel or check."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    do, minutes = steps.value(asked, "do"), steps.value(asked, "minutes")

    def start():
        steps.when(minutes, HAS_NO_VALUE, lambda: steps.answer(needs))
        steps.add("timer.start", ShowWhenRun=False,
                  WFDuration={"Value": {"Unit": "min", "Magnitude": steps.number_in(minutes)},
                              "WFSerializationType": "WFQuantityFieldValue"},
                  AppIntentDescriptor=app_action("com.apple.mobiletimer", "Clock", "INCreateTimerIntent"))
        steps.answer("A timer for ", minutes, " minutes is running in Clock.")

    steps.when(do, IS, start, text="start")
    left = steps.text(clock_step(steps, "GetCurrentTimerDetailsIntent", "Remaining Time", mode="remainingTime"))
    steps.when(steps.matches(left, r"[1-9]"), HAS_NO_VALUE, lambda: steps.answer("No timer is running in Clock."))

    def then(action, *said):
        def run():
            clock_step(steps, action)
            steps.answer(*said)
        return run

    steps.when(do, IS, lambda: steps.answer("The timer in Clock has ", left, " left."), text="check")
    steps.when(do, IS, then("PauseTimerIntent", "The timer in Clock is paused with ", left, " left."), text="pause")
    steps.when(do, IS, then("ResumeTimerIntent", "The timer in Clock is running again with ", left, " left."), text="resume")
    steps.when(do, IS, then("CancelTimerIntent", "The timer in Clock is cancelled."), text="cancel")
    steps.answer(needs)


def stopwatch(steps, given):
    needs = "Say start, lap, stop or reset."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    do = steps.value(steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given)), "do")

    def then(action, said):
        def run():
            clock_step(steps, action, **({} if action == "StartStopwatchIntent" else {"OpenWhenRun": False}))
            steps.answer(said)
        return run

    steps.when(do, IS, then("StartStopwatchIntent", "The stopwatch is running."), text="start")
    steps.when(do, IS, then("LapStopwatchIntent", "Lap taken."), text="lap")
    steps.when(do, IS, then("StopStopwatchIntent", "The stopwatch is stopped."), text="stop")
    steps.when(do, IS, then("ResetStopwatchIntent", "The stopwatch is back to zero."), text="reset")
    steps.answer(needs)


# The phone itself, and things written or kept.

def network(steps, given):
    wifi = steps.text(steps.result("getwifi", "Network Details", WFNetworkDetailsNetwork="Wi-Fi",
                                   WFWiFiDetail="Network Name"))
    vpn = steps.text(steps.result("vpn.get", "Current VPN"))
    steps.set("Wi-Fi", steps.text("Not on Wi-Fi."))
    steps.when(steps.matches(wifi, r"\S"), HAS_VALUE, lambda: steps.set("Wi-Fi", steps.text("On the Wi-Fi network ", wifi, ".")))
    steps.set("VPN", steps.text("No VPN is connected."))
    steps.when(steps.matches(vpn, r"\S"), HAS_VALUE, lambda: steps.set("VPN", steps.text("Connected to the VPN ", vpn, ".")))
    steps.answer(variable("Wi-Fi"), " ", variable("VPN"))


PERIODS = {"today": "today", "yesterday": "yesterday", "this week": "thisWeek", "last week": "lastWeek", "this month": "thisMonth"}


def app_time(steps, given):
    asked = asked_for(steps, given)
    period, wanted = steps.value(asked, "when"), steps.value(asked, "app")
    steps.set("Period", steps.text("today"))
    steps.set("Said", steps.text("today"))

    def choose(said, stored):
        def then():
            steps.set("Period", steps.text(stored))
            steps.set("Said", steps.text(said))
        return then

    for said, stored in PERIODS.items():
        if said != "today":
            steps.when(period, IS, choose(said, stored), text=said)
    kind = steps.set("Kind", steps.text("all"))
    name = "CalculateAppUsageIntent"
    usage = steps.result(
        "com.apple.intelligenceplatform.IntelligencePlatform."
        f"IntelligencePlatformDataActionsAppIntentsExtension.{name}", "App Usage",
        during=attachment(variable("Period")), activityType=attachment(kind),
        AppIntentDescriptor=app_action("com.apple.intelligenceplatform.IntelligencePlatform."
                                       "IntelligencePlatformDataActionsAppIntentsExtension", "Apple Intelligence", name))

    def look():
        what = steps.one_line(steps.text(field(ITEM, "app", "app"), " ", field(ITEM, "url", "url")))
        steps.set("Keep", steps.text("yes"))
        steps.when(wanted, HAS_VALUE, lambda: steps.when(what, LACKS, lambda: drop(steps), text=wanted))
        steps.when(variable("Keep"), IS, lambda: steps.collect("Found", steps.text(
            what, ": ", field(ITEM, "totalDuration", "totalDuration"))), text="yes")

    steps.for_each(usage, look)
    steps.when(steps.count("Found"), IS, lambda: steps.answer("Screen Time has nothing that fits, for ", variable("Said"), "."),
               text="0")
    steps.answer("Time in apps and on sites, ", variable("Said"), ":\n", steps.joined("Found"))


def journal_entry(steps, given):
    needs = "Say what the journal entry should say."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    title, words = steps.value(asked, "title"), steps.value(asked, "text")
    steps.when(words, HAS_NO_VALUE, lambda: steps.answer(needs))
    steps.add("com.apple.journal.CreateEntryIntent", title=text(title), message=text(words),
              entryDate=text({"Type": "CurrentDate"}), entryBookmark=False, OpenWhenRun=False, ShowWhenRun=False,
              AppIntentDescriptor=app_action("com.apple.journal", "Journal", "CreateEntryIntent"))
    steps.answer("The journal has a new entry.")


def add_to_file(steps, given):
    needs = "Say the file's name, without a folder, and what to add to it."
    steps.when(given, HAS_NO_VALUE, lambda: steps.answer(needs))
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(given))
    name, words = steps.value(asked, "file"), steps.value(asked, "text")
    steps.when(words, HAS_NO_VALUE, lambda: steps.answer(needs))
    # Only ever a .txt file at the top of iCloud Drive: text added to any other kind would spoil it.
    steps.when(steps.matches(name, r"^[^./\\:\n][^/\\:\n]{0,79}$"), HAS_NO_VALUE, lambda: steps.answer(needs))
    plain = steps.replaced(name, r"\.txt$", "")
    steps.add("file.append", WFInput=text(words), WFAppendFileWriteMode="Append", WFAppendOnNewLine=True,
              WFFilePath=text(plain, ".txt"),
              WFFile={"fileLocation": {"relativeSubpath": "com~apple~CloudDocs", "WFFileLocationType": "iCloud"},
                      "filename": "com~apple~CloudDocs", "displayName": "iCloud Drive"})
    steps.answer("Added to ", plain, ".txt in iCloud Drive.")


def reading_list(steps, given):
    bundle = "com.apple.mobilesafari"
    items = steps.result(
        f"{bundle}.ReadingListItemEntity", "Reading List Items",
        AppIntentDescriptor={**app_action(bundle, "Safari", "ReadingListItemEntity"), "ActionRequiresAppInstallation": True},
        WFContentItemLimitEnabled=True, WFContentItemLimitNumber=text(steps.number(20)),
        WFContentItemFilter={"WFSerializationType": "WFContentPredicateTableTemplate", "Value": {
            "WFActionParameterFilterPrefix": 1, "WFContentPredicateBoundedDate": False,
            "WFActionParameterFilterTemplates": []}})
    steps.for_each(items, lambda: steps.collect("Found", steps.one_line(
        steps.text(field(ITEM, "title", "title"), " | ", field(ITEM, "url", "url")))))
    steps.when(steps.count("Found"), IS, lambda: steps.answer("The Reading List is empty."), text="0")
    steps.answer("On the Reading List, 20 at most:\n", steps.joined("Found"))


BUILDERS = {
    "current_focus": current_focus,
    "set_focus": set_focus,
    "low_power": low_power,
    "hotspot": hotspot,
    "background_sounds": background_sounds,
    "clock_alarm": clock_alarm,
    "find_notes": find_notes,
    "add_to_note": add_to_note,
    "tick_item": tick_item,
    "make_note": make_note,
    "pin_note": pin_note,
    "read_messages": read_messages,
    "find_mail": find_mail,
    "mark_conversation": mark_conversation,
    "silent_mode": silent_mode,
    "volume": volume,
    "announce_notifications": announce_notifications,
    "silence_unknown_callers": silence_unknown_callers,
    "screen": screen,
    "accessibility": accessibility,
    "clock_alarms": clock_alarms,
    "new_clock_alarm": new_clock_alarm,
    "clock_timer": clock_timer,
    "stopwatch": stopwatch,
    "network": network,
    "app_time": app_time,
    "journal_entry": journal_entry,
    "add_to_file": add_to_file,
    "reading_list": reading_list,
}


def never_given_nothing(entry, actions):
    """Stops on a step written by hand that would compare, search or replace what may be empty."""
    texts = {action["WFWorkflowActionParameters"].get("UUID"): action["WFWorkflowActionParameters"]["WFTextActionText"]
             for action in actions if action["WFWorkflowActionIdentifier"].endswith(".gettext")}
    for action in actions:
        name, given = action["WFWorkflowActionIdentifier"].split(".")[-1], action["WFWorkflowActionParameters"]
        if name == "conditional" and given.get("WFCondition") in COMPARISONS:
            compared = texts.get(given["WFInput"]["Variable"]["Value"].get("OutputUUID"))
            fine = compared is not None and compared["Value"]["string"].startswith(MARK)
        elif name == "match":
            fine = given["text"]["Value"]["string"].endswith("\n")
        else:
            continue
        if not fine:
            raise SystemExit(f"{entry['id']}: a step may be given nothing")


def workflow(entry):
    steps = Steps(entry)
    name, version = entry["shortcutName"], str(entry["version"])
    version = datetime.datetime.strptime(version, "%Y%m%d").strftime("%Y.%m.%d")  # stops on what is no date
    steps.add("comment", WFCommentActionText=f"{name}, version {version}. Made for the Avenkin app.\n\n"
              f"{entry['touches']}\n\nKeep the name as it is: Avenkin runs this Shortcut by its name.")
    given = steps.result("gettext", "Text", WFTextActionText=text({"Type": "ExtensionInput"}))
    BUILDERS[entry["id"]](steps, given)
    # Only the comment names the Shortcut. A step that knows its own name is one that answers the app.
    if name in repr(steps.actions[1:]):
        raise SystemExit(f"{entry['id']}: a step answers with the Shortcut's own name")
    never_given_nothing(entry, steps.actions)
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
