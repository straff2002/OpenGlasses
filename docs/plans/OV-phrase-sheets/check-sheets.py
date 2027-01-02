#!/usr/bin/env python3
"""Check the spoken-command phrase sheets against the rules the app's phrase table holds.

A sheet is one language's phrases for every command, and the app's rows are written from it
(`write-rows.py`).
This reads the *.json beside it and fails on anything the table's own tests would
fail on, plus what only matters while the phrases are still a sheet (shape, case, empty lists).

    python3 -I docs/plans/OV-phrase-sheets/check-sheets.py [folder]

Exit 0 when every sheet passes. Warnings never fail the run; they are for the reader of a sheet.
"""
import json
import pathlib
import sys
import unicodedata

HERE = pathlib.Path(__file__).resolve().parent
FOLDER = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else HERE

# The lens's commands, by the view that has to be up, and the words each is made of. A sheet gives the
# words once, under `lens`; the English sheet, which has its own list for each command, does not.
LENS = json.loads((HERE / "lens/commands.json").read_text(encoding="utf-8"))
VIEW = {command: view for view, commands in LENS["views"].items() for command in commands}

# Groups that are one command to the wearer: a phrase may sit in more than one of them.
COMMANDS = {
    "stop": "stop", "interrupt": "stop",
    "goodbye": "goodbye", "photo": "photo", "photoLandscape": "photo", "photoSave": "photo", "newTopic": "newTopic",
    "narrationStopNarrating": "narrationStopNarrating", "narrationStop": "narrationStop",
    "narrationStartNarrating": "narrationStartNarrating", "narrationStart": "narrationStart",
    "cameraQuestion": "camera", "cameraPointing": "camera", "cameraShort": "camera",
    "captionsStart": "captionsStart", "captionsStop": "captionsStop",
    "hintsStart": "hintsStart", "hintsStop": "hintsStop", "hintsShow": "hintsShow", "hintsAbout": "hintsAbout",
    "talkThroughStart": "talkThroughStart", "talkThroughStop": "talkThroughStop",
    "talkThroughJustGo": "talkThroughJustGo",
    "liveStart": "liveStart", "liveStartMode": "liveStartMode",
    "stepNext": "stepNext", "stepRepeat": "sayAgain", "whatWasThat": "sayAgain",
}
# Matched as whole words, so "opens another command's phrase" is a real collision between them.
WORD_MATCHED = ["stop", "interrupt", "goodbye", "photo", "newTopic"]
NARRATION_STOPS = ["narrationStopNarrating", "narrationStop"]
NARRATION_STARTS = ["narrationStartNarrating", "narrationStart"]
# A command only as everything that was said, bar `wordsBefore` and `wordsAfter`. Read after narration
# and before every other command.
ONLY_MATCHED = ["captionsStart", "captionsStop", "hintsStart", "hintsStop", "hintsShow", "hintsAbout",
                "talkThroughStart", "talkThroughStop", "talkThroughJustGo", "liveStart", "liveStartMode"]
# A command only as everything that was said, and only while a procedure runs or just after a quiet turn,
# so they share words with the lens on purpose.
ONLY_THEN = ["stepNext", "stepRepeat", "whatWasThat"]
# Said over a reply, as everything that was said. They share words with the steps and the lens, which are
# not listened for then, and with an approval, which is asked first.
OVER_A_REPLY = ["replyNod", "replyWait", "replyGoOn"]
# One request, for whatever was said last: the answer on the lens, the step, or the reply not spoken.
SAY_AGAIN = {"readSayAgain", "stepRepeat", "whatWasThat"}
# Each of its phrases has one gap, written "…", for what the wearer names. No other group's has.
WITH_GAP = ["hintsAbout", "liveStartMode", "pageShowRow", "pageZoomInto", "pageDiagramAt"]
GAP = "\u2026"
CAMERA_INSIDE = ["cameraQuestion", "cameraPointing"]
MAY_BE_EMPTY = {"joinedEndings", "ambiguous", "questionWords", "thanks", "around", "articles", "wordsBefore", "wordsAfter"}
LISTS = MAY_BE_EMPTY | {"phrases", "whole", "questionOpenings", "notBefore"}
SCALARS = {"longestUtterance": int, "thanksMayFollowName": bool, "lastWordMayGoOn": bool}


def tokens(text):
    """The app's tokenizer: lowercase runs of letters, digits and the straight apostrophe."""
    out, word = [], []
    for ch in text.lower():
        if ch.isalpha() or ch.isdigit() or ch == "'" or unicodedata.category(ch).startswith("M"):
            word.append(ch)
        elif word:
            out.append("".join(word))
            word = []
    if word:
        out.append("".join(word))
    return out


def units(text, unspaced):
    words = tokens(text)
    return list("".join(words)) if unspaced else words


def lens_groups(lens):
    """The lens's groups, as `CommandPhrases.lens` makes them from a sheet's words."""
    groups = {}
    for commands in LENS["views"].values():
        for command, words in commands.items():
            groups[command] = {"phrases": [phrase for word in words for phrase in lens.get(word, [])]}
            if command in LENS["takesArticles"]:
                groups[command]["articles"] = lens.get("articles", [])
    return groups


def with_lens(sheet):
    if "lens" not in sheet:
        return sheet
    return {**sheet, "groups": {**sheet["groups"], **lens_groups(sheet["lens"])}}


def check_lens(sheet, english, errors):
    """No phrase for two commands that are listened for at once, in the language or beside English."""
    unspaced = bool(sheet.get("isUnspaced"))
    said = [(group, phrase, tuple(units(phrase, unspaced)))
            for source in ([sheet] if sheet.get("language") == "en" else [sheet, english])
            for group, body in source["groups"].items() for phrase in body.get("phrases", [])]
    for group, phrase, parts in said:
        for other, other_phrase, other_parts in said:
            # "Zoom in" and "zoom in on …" differ by the gap.
            if group >= other or parts != other_parts or (GAP in phrase) != (GAP in other_phrase):
                continue
            if {group, other} <= SAY_AGAIN:
                continue
            views = {VIEW.get(group), VIEW.get(other)}
            # In one view; anywhere, which is beside every view but the names in a gap; or a feature's,
            # which is read before the lens is asked. "Stop" on the teleprompter is only everyday's.
            if len(views) == 1 and views != {None} or "anywhere" in views and not views & {"places", "positions"} \
                    or None in views and {group, other} & set(ONLY_MATCHED):
                errors.append(f"{group} and {other}: the same phrase {phrase!r}")


def check_live_modes(sheet, english, errors, warnings):
    """Every live mode has a name, no name is two modes', and saying "start" with it is a command nothing
    else in the table takes: narration is read first, anywhere in what was said."""
    unspaced = bool(sheet.get("isUnspaced"))
    names = sheet.get("liveModes", {})
    groups = sheet.get("groups", {})
    if set(names) != set(english.get("liveModes", {})):
        errors.append(f"liveModes: not the modes of the English sheet: {sorted(set(names) ^ set(english['liveModes']))}")

    def text(phrase):
        parts = units(phrase, unspaced)
        return "".join(parts) if unspaced else f" {' '.join(parts)} "

    narration = [(phrase, text(phrase)) for group in NARRATION_STOPS + NARRATION_STARTS
                 for phrase in groups.get(group, {}).get("phrases", [])]
    others = {text(phrase): group for source in (sheet, english) for group, body in source["groups"].items()
              if group in COMMANDS and group != "liveStartMode" for phrase in body.get("phrases", [])}
    owners = {}
    for mode, said in names.items():
        if not said:
            errors.append(f"liveModes.{mode}: no names")
        for name in said:
            if name != name.strip().lower() or "\u2019" in name:
                errors.append(f"liveModes.{mode}: not lowercase, stray spaces or a typographic apostrophe: {name!r}")
            if owners.setdefault(tuple(units(name, unspaced)), mode) != mode:
                errors.append(f"liveModes: {name!r} is two modes' name")
        heard = 0
        for name in said:
            for phrase in groups.get("liveStartMode", {}).get("phrases", []):
                whole = phrase.replace(GAP, name)
                taken = next((other for other, inside in narration if inside in text(whole)), None) \
                    or others.get(text(whole))
                if taken:
                    warnings.append(f"liveModes.{mode}: {whole!r} is taken by {taken!r}, read first")
                else:
                    heard += 1
        if said and not heard:
            errors.append(f"liveModes.{mode}: nothing starts it")


APPROVAL = ["yes", "no", "always", "afterYes", "wholeHome", "around"]


def tiled(parts, words):
    """Whether `parts` is `words` and nothing else, in any order and number."""
    reached = {0}
    for index in range(len(parts)):
        if index in reached:
            reached |= {index + len(word) for word in words if word and parts[index:index + len(word)] == word}
    return len(parts) in reached


def check_approval(sheet, english, errors):
    """No answer to an approval can be read as another one, in the language or as the English beside it."""
    unspaced = bool(sheet.get("isUnspaced"))
    answers = sheet.get("approval", {})
    if set(answers) != set(APPROVAL):
        return errors.append(f"approval: not exactly {APPROVAL}")
    for key, phrases in answers.items():
        if not phrases or len(set(phrases)) != len(phrases):
            errors.append(f"approval.{key}: empty, or a phrase is listed twice")
        for phrase in phrases:
            if phrase != phrase.strip().lower() or "  " in phrase or "\u2019" in phrase or GAP in phrase:
                errors.append(f"approval.{key}: not lowercase, stray spaces, a typographic apostrophe or a gap: {phrase!r}")

    def said(source, key):
        return [tuple(units(phrase, unspaced)) for phrase in source["approval"][key]]

    for source in [sheet] if sheet.get("language") == "en" else [sheet, english]:
        beside = said(sheet, "around") if source is sheet else []
        for key, others in (("yes", ["no", "always", "afterYes", "wholeHome"]),
                            ("no", ["yes", "always", "afterYes", "wholeHome"]),
                            ("always", ["yes", "no", "afterYes", "wholeHome"]),
                            ("afterYes", ["yes", "no", "always", "wholeHome"]),
                            ("wholeHome", ["yes", "no", "always", "afterYes"])):
            for other in others:
                # An "always" may hold a yes: "always yes". It is read after the plain yes.
                for phrase in answers[key]:
                    if tiled(tuple(units(phrase, unspaced)), said(source, other) + beside):
                        errors.append(f"approval.{key}: {phrase!r} is also {other} ({source['language']})")


def check_over_a_reply(sheet, english, errors):
    """A nod, a wait and a go-on are three different things, and none of them is a stop or a no."""
    unspaced = bool(sheet.get("isUnspaced"))

    def said(source, group, field="phrases"):
        return [tuple(units(phrase, unspaced)) for phrase in source["groups"].get(group, {}).get(field, [])]

    for source in [sheet] if sheet.get("language") == "en" else [sheet, english]:
        stops = said(source, "stop") + said(source, "interrupt")
        alone = said(source, "stop", "whole") + said(source, "interrupt", "whole")
        refusals = [tuple(units(phrase, unspaced)) for phrase in source["approval"]["no"]]
        for group in OVER_A_REPLY:
            for phrase in sheet["groups"].get(group, {}).get("phrases", []):
                parts = tuple(units(phrase, unspaced))
                if parts in alone or any(parts[at:at + len(stop)] == stop for stop in stops for at in range(len(parts))):
                    errors.append(f"{group}: {phrase!r} holds a stop ({source['language']})")
                if group != "replyWait" and parts in refusals:
                    errors.append(f"{group}: {phrase!r} is also a no ({source['language']})")
                for other in OVER_A_REPLY:
                    if other != group and parts in said(source, other):
                        errors.append(f"{group} and {other}: the same phrase {phrase!r} ({source['language']})")


def check(sheet, english, name):
    errors, warnings = [], []
    unspaced = bool(sheet.get("isUnspaced"))
    if sheet.get("language") != "en":
        lens = sheet.get("lens", {})
        for word in LENS["words"]:
            if not lens.get(word) and word not in LENS["optional"]:
                errors.append(f"lens: no {word!r}")
        for word in lens:
            if word != "articles" and word not in LENS["words"]:
                errors.append(f"lens: unknown word {word!r}")
    sheet = with_lens(sheet)
    groups = sheet.get("groups", {})
    check_lens(sheet, english, errors)
    check_approval(sheet, english, errors)
    check_over_a_reply(sheet, english, errors)

    for key in ("language", "serves", "questionLeadIns", "wordsBefore", "wordsAfter", "groups", "notes", "uncertain"):
        if key not in sheet:
            errors.append(f"missing top-level key {key!r}")
    for group in english["groups"]:
        if group not in groups:
            errors.append(f"missing group {group!r}")
    for group in groups:
        if group not in english["groups"]:
            errors.append(f"unknown group {group!r}")

    for group, body in groups.items():
        phrases = body.get("phrases", [])
        if not phrases:
            errors.append(f"{group}: no phrases")
        for field, values in body.items():
            if field in SCALARS:
                if type(values) is not SCALARS[field]:
                    errors.append(f"{group}.{field}: not {SCALARS[field].__name__}: {values!r}")
                continue
            if field not in LISTS:
                errors.append(f"{group}: unknown field {field!r}")
                continue
            if not isinstance(values, list):
                errors.append(f"{group}.{field}: not a list")
                continue
            if not values and field not in MAY_BE_EMPTY and field != "phrases":
                warnings.append(f"{group}.{field}: empty")
            seen = set()
            for value in values:
                if not isinstance(value, str) or not value.strip():
                    errors.append(f"{group}.{field}: empty or non-text entry")
                    continue
                if value != value.strip() or "  " in value:
                    errors.append(f"{group}.{field}: stray spaces in {value!r}")
                if value != value.lower():
                    errors.append(f"{group}.{field}: not lowercase: {value!r}")
                if "\u2019" in value or "\u2018" in value:
                    errors.append(f"{group}.{field}: typographic apostrophe in {value!r}")
                if not units(value, unspaced):
                    errors.append(f"{group}.{field}: nothing left of {value!r} once tokenized")
                if value in seen:
                    errors.append(f"{group}.{field}: listed twice: {value!r}")
                seen.add(value)
                if unspaced and " " in value:
                    warnings.append(f"{group}.{field}: space in {value!r} for a script without spaces")

        for phrase in phrases:
            if phrase.count(GAP) != (1 if group in WITH_GAP else 0):
                errors.append(f"{group}: {phrase!r} has {phrase.count(GAP)} gaps")

    if groups.get("interrupt", {}).get("phrases"):
        first = groups["interrupt"]["phrases"][0]
        if len(units(first, unspaced)) != 1 and not unspaced:
            errors.append(f"interrupt: the first phrase must be the bare stop word, not {first!r}")

    # No phrase in two commands, in this language or against the English beside it.
    def said(source, source_unspaced):
        return [(COMMANDS[g], g, p, tuple(units(p, source_unspaced)))
                for g, body in source["groups"].items() if g in COMMANDS
                for p in body.get("phrases", [])]

    own = said(sheet, unspaced)
    beside = said(english, False) if sheet.get("language") != "en" else []
    for index, (command, group, phrase, parts) in enumerate(own):
        for other_command, other_group, other_phrase, other_parts in own[index + 1:] + beside:
            if command == other_command:
                continue
            if parts == other_parts:
                errors.append(f"{group} and {other_group}: the same phrase {phrase!r}")

    # A word that is a command only alone is one command's, and no other's phrase.
    alone = [(COMMANDS[g], g, p, tuple(units(p, unspaced)))
             for g, body in groups.items() if g in COMMANDS for p in body.get("whole", [])]
    for index, (command, group, phrase, parts) in enumerate(alone):
        for other_command, other_group, other_phrase, other_parts in alone[index + 1:] + own + beside:
            if parts != other_parts:
                continue
            if command != other_command:
                errors.append(f"{group}.whole and {other_group}: the same phrase {phrase!r}")
            elif group == other_group:
                errors.append(f"{group}: {phrase!r} is both whole and a phrase")

    # A short camera phrase longer than its own limit would never be heard.
    short = groups.get("cameraShort", {})
    longest = short.get("longestUtterance")
    if not longest:
        errors.append("cameraShort: no longestUtterance")
    else:
        for phrase in short.get("phrases", []):
            length = len(units(phrase, True)) if unspaced else len(phrase.split())
            if length > longest:
                errors.append(f"cameraShort: {phrase!r} is longer than longestUtterance, {longest}")

    # What starts a shipped mode: every mode, and no phrase for two of them.
    owners = {}
    for mode, phrases in sheet.get("modes", {}).items():
        if not phrases:
            errors.append(f"modes.{mode}: no phrases")
        for phrase in phrases:
            if phrase != phrase.strip().lower():
                errors.append(f"modes.{mode}: not lowercase or stray spaces: {phrase!r}")
            if owners.setdefault(tuple(units(phrase, unspaced)), mode) != mode:
                errors.append(f"modes: {phrase!r} starts two modes")

    check_live_modes(sheet, english, errors, warnings)

    # Among the commands matched as whole words, none opens another's phrase.
    worded = [entry for entry in own + beside if entry[1] in WORD_MATCHED]
    for command, group, phrase, parts in worded:
        for other_command, other_group, other_phrase, other_parts in worded:
            if command == other_command or len(parts) >= len(other_parts):
                continue
            if other_parts[:len(parts)] == parts:
                errors.append(f"{group} {phrase!r} opens {other_group} {other_phrase!r}")

    # Words that make a photo command a landscape one. One that every photo command holds, or that a
    # stop or a goodbye is, would turn the wrong thing on its side.
    for phrase, parts in ((p, units(p, unspaced)) for p in groups.get("photoLandscape", {}).get("phrases", [])):
        for other_group in ("stop", "interrupt", "goodbye", "newTopic"):
            if parts in [units(p, unspaced) for p in groups.get(other_group, {}).get("phrases", [])]:
                errors.append(f"photoLandscape {phrase!r} is also {other_group}")

    # Narration is matched inside the sentence, stops before starts.
    def joined(group):
        return [(p, "".join(units(p, True)) if unspaced else " ".join(units(p, False)))
                for p in groups.get(group, {}).get("phrases", [])]

    for stop_group in NARRATION_STOPS:
        for stop, stop_text in joined(stop_group):
            for start_group in NARRATION_STARTS:
                for start, start_text in joined(start_group):
                    if stop_text and stop_text in start_text:
                        errors.append(f"{stop_group} {stop!r} is inside {start_group} {start!r}")

    # The camera lists are matched inside the sentence too: a very short one fires on ordinary talk.
    floor = 2 if unspaced else 5
    for group in CAMERA_INSIDE:
        for phrase, text in joined(group):
            if len(text) < floor:
                warnings.append(f"{group}: {phrase!r} is short for text matched inside a sentence")
    for group in CAMERA_INSIDE:
        for phrase, text in joined(group):
            for stop, stop_text in joined("stop") + joined("interrupt"):
                if text and text == stop_text:
                    errors.append(f"{group} {phrase!r} is also a stop phrase")

    # Narration is read first, anywhere in what was said, so it would take a feature's command.
    for group in ONLY_MATCHED + ONLY_THEN + OVER_A_REPLY + list(VIEW):
        for phrase, text in joined(group):
            for other_group in NARRATION_STOPS + NARRATION_STARTS:
                for other, other_text in joined(other_group):
                    inside = other_text in text if unspaced else f" {other_text} " in f" {text} "
                    if other_text and inside:
                        errors.append(f"{other_group} {other!r} is inside {group} {phrase!r}")

    # The words around a feature's command: as a recogniser writes them, and no command themselves.
    commands = {tuple(units(phrase, unspaced)) for group in ONLY_MATCHED + list(VIEW)
                for phrase in groups.get(group, {}).get("phrases", [])}
    for key in ("wordsBefore", "wordsAfter"):
        words = sheet.get(key, [])
        if not words:
            errors.append(f"{key}: empty")
        if len(set(words)) != len(words):
            errors.append(f"{key}: a word is listed twice")
        for word in words:
            if word != word.strip().lower() or "  " in word or "\u2019" in word:
                errors.append(f"{key}: not lowercase, stray spaces or a typographic apostrophe: {word!r}")
            if not units(word, unspaced):
                errors.append(f"{key}: nothing left of {word!r} once tokenized")
            if tuple(units(word, unspaced)) in commands:
                errors.append(f"{key}: {word!r} is a command")

    # A lead-in that opens one of the language's own commands would demote the command itself.
    for lead_in in sheet.get("questionLeadIns", []):
        lead = tuple(units(lead_in, unspaced))
        for command, group, phrase, parts in own:
            if group in ("goodbye", "photo") and parts[:len(lead)] == lead:
                errors.append(f"lead-in {lead_in!r} opens {group} {phrase!r}")

    for entry in sheet.get("notes", []) + sheet.get("uncertain", []):
        if not isinstance(entry, dict) or "group" not in entry:
            errors.append("notes and uncertain entries are objects with a group")
            break

    return errors, warnings


def main():
    english_path = FOLDER / "en.json"
    if not english_path.exists():
        print(f"no English sheet at {english_path}")
        return 2
    english = json.loads(english_path.read_text(encoding="utf-8"))
    failed = False
    for path in sorted(FOLDER.glob("*.json")):
        try:
            sheet = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as error:
            print(f"{path.name}: not JSON: {error}")
            failed = True
            continue
        errors, warnings = check(sheet, english, path.stem)
        # A lens word counts once, however many commands it is part of.
        count = sum(len(body.get("phrases", [])) for body in sheet.get("groups", {}).values())
        count += sum(len(phrases) for word, phrases in sheet.get("lens", {}).items() if word != "articles")
        state = "FAIL" if errors else "ok"
        print(f"{path.name}: {state}, {count} phrases, {len(errors)} errors, {len(warnings)} warnings, "
              f"{len(sheet.get('uncertain', []))} flagged uncertain")
        for line in errors:
            print(f"  error: {line}")
        for line in warnings:
            print(f"  warning: {line}")
        failed = failed or bool(errors)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
