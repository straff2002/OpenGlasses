#!/usr/bin/env python3
"""Makes Avenkin Run Checks, with its daily time inside.

    Scripts/make-shortcut-run-checks.py                 write and sign it into the app's resources
    Scripts/make-shortcut-run-checks.py --unsigned DIR  write the unsigned file to DIR, to read or compare

The wearer adds it from Everyday > Watching, sets the time and turns the automation on. Its one action
has Avenkin run whatever checks are due: what it is watching for, price watches, reminders that keep
asking. The time is in the file as make-shortcut-checks.py puts it.

A change to the steps needs that day's date as VERSION. The name is RunChecksShortcut.name.
"""
import datetime
import importlib.util
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import uuid

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("relay", HERE / "make-shortcut-relay.py")
relay = importlib.util.module_from_spec(spec)
spec.loader.exec_module(relay)
e = relay.entries

NAME, VERSION = "Avenkin Run Checks", 20261231
OUT = e.RESOURCES / "ShortcutRunChecks" / f"{NAME}.shortcut"


def workflow():
    steps = e.Steps({"id": "avenkin_run_checks"})
    written = datetime.datetime.strptime(str(VERSION), "%Y%m%d").strftime("%Y.%m.%d")
    steps.add("comment", WFCommentActionText=f"{NAME}, version {written}. Made for the Avenkin app.\n\n"
              "Has Avenkin run the checks that are due: what you asked it to watch for, and your price watches. "
              "Nothing opens, and you hear from Avenkin only if it finds something.\n\n"
              "Set the time you want, then turn on Enabled.")
    relay.ours(steps, "RunChecksIntent", "Run Avenkin's Checks")
    return {
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowClientVersion": "5301.0.1",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4274264319, "WFWorkflowIconGlyphNumber": 59511},
        "WFWorkflowImportQuestions": [],
        "WFWorkflowTypes": [],
        "WFQuickActionSurfaces": [],
        "WFWorkflowInputContentItemClasses": [],
        "WFWorkflowOutputContentItemClasses": [],
        "WFWorkflowHasShortcutInputVariables": False,
        "WFWorkflowHasOutputFallback": False,
        "WFWorkflowActions": steps.actions,
        "WFWorkflowTriggers": [{
            "WFTriggerIdentifier": "WFTimeOfDayTrigger",
            "WFTriggerUUID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{NAME}/trigger")).upper(),
            "WFTriggerSerializedParameters": {"WFTimeEvent": "time", "WFTimeComponents": {"hour": 8, "minute": 0}},
        }],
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
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        source, signed = pathlib.Path(folder) / OUT.name, pathlib.Path(folder) / f"signed {OUT.name}"
        source.write_bytes(data)
        subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(source), "--output", str(signed)],
                       check=True, timeout=60)
        # Copied over whole, never signed on top of the file already there.
        OUT.write_bytes(signed.read_bytes())
    print(f"{OUT.relative_to(e.ROOT)}, {OUT.stat().st_size} bytes")


if __name__ == "__main__":
    main(sys.argv[1:])
