#!/usr/bin/env python3
"""Makes the relay Shortcut, with its notification trigger and title filter inside.

    Scripts/make-shortcut-relay.py                 write and sign it into the app's resources
    Scripts/make-shortcut-relay.py --unsigned DIR  write the unsigned file to DIR, to read or compare

The wearer adds it from Agentic Features > Ready-made Shortcuts > Run in the Background and turns the
automation on. After that Avenkin posts a quiet notification, the trigger starts the relay, and the
relay asks Avenkin for one run at a time: run it, hand back the result, ask again, up to RUNS times.

It stops at a Shortcut that fails, which Shortcuts does and nothing here can catch, so it never holds
more than one run. Given the test input it answers with its name and version and does nothing else.

A change to the steps needs a higher VERSION here and in ShortcutRelayStandings. The name and the
title filter are AutomationShortcutRelay.shortcutName and ShortcutRelayNotification.title, and never
change. An app's actions are named by its bundle id and team, so a copy of the app signed as another
one needs its own file.
"""
import importlib.util
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import uuid

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("entries", HERE / "make-shortcut-entries.py")
entries = importlib.util.module_from_spec(spec)
spec.loader.exec_module(entries)

NAME, VERSION, RUNS = "Avenkin Relay", 1, 10
TITLE = "Avenkin Relay"
APP = {"BundleIdentifier": "com.openglasses.app", "Name": "Avenkin", "TeamIdentifier": "B9L8ANZQZX"}
OUT = entries.RESOURCES / "ShortcutRelay" / f"{NAME}.shortcut"
TITLE_CONTAINS = 0  # what the editor saves for the notification trigger's "Title contains"


def ours(steps, intent, name, **parameters):
    """One of Avenkin's own actions, and a reference to what it returns."""
    action_id = steps._id()
    steps.actions.append({"WFWorkflowActionIdentifier": f"{APP['BundleIdentifier']}.{intent}",
                          "WFWorkflowActionParameters": {"UUID": action_id, **parameters,
                                                         "AppIntentDescriptor": {**APP, "AppIntentIdentifier": intent}}})
    return {"OutputUUID": action_id, "Type": "ActionOutput", "OutputName": name}


def workflow():
    steps = entries.Steps({"id": "avenkin_relay"})
    text, attachment = entries.text, entries.attachment
    steps.add("comment", WFCommentActionText=f"{NAME}, version {VERSION}. Made for the Avenkin app.\n\n"
              "Runs the Shortcuts your assistant asks for, without opening Shortcuts. A quiet notification from Avenkin "
              "starts it. It asks Avenkin what to run, runs that one Shortcut, gives Avenkin the result, and asks again "
              "until nothing is waiting. It changes nothing itself.\n\n"
              f"Given the text {entries.TEST_INPUT}, it answers with its name and version and does nothing else. Keep the "
              "name as it is: Avenkin tests this Shortcut by its name.")
    given = steps.result("gettext", "Text", WFTextActionText=text({"Type": "ExtensionInput"}))
    steps.when(given, entries.IS, lambda: steps.answer(f"{NAME} {VERSION}"), text=entries.TEST_INPUT)

    group = steps._id()
    steps.add("repeat.count", GroupingIdentifier=group, WFControlFlowMode=0, WFRepeatCount=RUNS)
    waiting = ours(steps, "GetNextShortcutRunIntent", "Get Next Shortcut to Run", relayVersion=VERSION)
    asked = steps.result("detect.dictionary", "Dictionary", WFInput=attachment(waiting))
    steps.when(steps.value(asked, "name"), entries.HAS_NO_VALUE, lambda: steps.answer("Nothing is waiting."))
    run, name = steps.text(steps.value(asked, "id")), steps.text(steps.value(asked, "name"))
    given_to_it = steps.value(asked, "input")
    result = steps.result("runworkflow", "Shortcut Result", WFWorkflow=attachment(name),
                          WFWorkflowName=attachment(name), WFInput=attachment(given_to_it))
    ours(steps, "HandBackShortcutResultIntent", "Hand Back Shortcut Result", run=text(run), result=text(result))
    steps.add("repeat.count", GroupingIdentifier=group, WFControlFlowMode=2, UUID=steps._id())

    return {
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowClientVersion": "5301.0.1",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4274264319, "WFWorkflowIconGlyphNumber": 59511},
        "WFWorkflowImportQuestions": [],
        "WFWorkflowTypes": [],
        "WFQuickActionSurfaces": [],
        "WFWorkflowInputContentItemClasses": ["WFStringContentItem"],
        "WFWorkflowOutputContentItemClasses": ["WFStringContentItem"],
        "WFWorkflowHasShortcutInputVariables": True,
        "WFWorkflowHasOutputFallback": False,
        "WFWorkflowActions": steps.actions,
        "WFWorkflowTriggers": [{
            "WFTriggerIdentifier": "WFNotificationTrigger",
            "WFTriggerUUID": str(uuid.uuid5(uuid.NAMESPACE_URL, "avenkin_relay/trigger")).upper(),
            "WFTriggerSerializedParameters": {
                "SelectedApps": APP,
                "Conditions": {"WFSerializationType": "WFContentPredicateTableTemplate", "Value": {
                    "WFActionParameterFilterPrefix": 1, "WFContentPredicateBoundedDate": False,
                    "WFActionParameterFilterTemplates": [{"Operator": TITLE_CONTAINS, "Property": "Title",
                                                          "Removable": True, "Values": {"Title": TITLE}}]}}}}],
    }


def main(arguments):
    data = plistlib.dumps(workflow(), fmt=plistlib.FMT_BINARY)
    if arguments[:1] == ["--unsigned"]:
        if len(arguments) != 2:
            sys.exit("--unsigned needs a folder")
        folder = pathlib.Path(arguments[1])
        folder.mkdir(parents=True, exist_ok=True)
        (folder / OUT.name).write_bytes(data)
        return
    OUT.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        source, signed = pathlib.Path(folder) / OUT.name, pathlib.Path(folder) / f"signed {OUT.name}"
        source.write_bytes(data)
        subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(source), "--output", str(signed)],
                       check=True, timeout=60)
        # Copied over whole, never signed on top of the file already there.
        OUT.write_bytes(signed.read_bytes())
    print(f"{OUT.relative_to(entries.ROOT)}, {OUT.stat().st_size} bytes")


if __name__ == "__main__":
    main(sys.argv[1:])
