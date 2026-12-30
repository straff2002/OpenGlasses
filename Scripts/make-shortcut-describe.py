#!/usr/bin/env python3
"""Makes Avenkin Describe Screenshot, which starts by itself when a screenshot is taken.

    Scripts/make-shortcut-describe.py                 write and sign it into the app's resources
    Scripts/make-shortcut-describe.py --unsigned DIR  write the unsigned file to DIR, to read or compare

The wearer adds it from Accessibility > Describe Screenshots and turns its automation on in Shortcuts. The
trigger hands over the screenshot, which goes to Avenkin's own action as it came. Run by hand it is handed
nothing, so it takes the latest screenshot instead.

It never takes a screenshot itself: the wearer does that, and sees it happen.

A change to the steps needs that day's date as VERSION. The name is DescribeScreenshotShortcut.name.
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

VERSION = 20261230
NAME = "Avenkin Describe Screenshot"
OUT = e.RESOURCES / "ShortcutDescribe"
HANDED = {"Type": "ExtensionInput"}


def workflow():
    steps = e.Steps({"id": "avenkin_describe_screenshot"})
    written = datetime.datetime.strptime(str(VERSION), "%Y%m%d").strftime("%Y.%m.%d")
    steps.add("comment", WFCommentActionText=f"{NAME}, version {written}. Made for the Avenkin app.\n\n"
              "When you take a screenshot, Avenkin tells you what is on the screen. Run by hand, it describes your "
              "latest screenshot.\n\n"
              "Everything on the screen in the screenshot goes to the AI model you use in Avenkin. Turn the automation "
              "off before a screen you want to keep private.")

    def describe(picture):
        relay.ours(steps, "DescribePictureIntent", "Description", picture=e.attachment(picture))

    def describe_the_latest():
        latest = steps.result("getlastscreenshot", "Latest Screenshots", WFGetLatestPhotoCount=1)
        steps.when(latest, e.HAS_NO_VALUE, lambda: steps.answer("There is no screenshot to describe."))
        steps.when(latest, e.HAS_VALUE, lambda: describe(latest))

    steps.when(HANDED, e.HAS_VALUE, lambda: describe(HANDED))
    steps.when(HANDED, e.HAS_NO_VALUE, describe_the_latest)
    e.never_given_nothing({"id": NAME}, steps.actions)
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
        "WFWorkflowHasShortcutInputVariables": True,
        "WFWorkflowHasOutputFallback": False,
        "WFWorkflowActions": steps.actions,
        "WFWorkflowTriggers": [{
            "WFTriggerIdentifier": "WFScreenshotTrigger",
            "WFTriggerUUID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{NAME}/trigger")).upper(),
            "WFTriggerSerializedParameters": {"ScreenshotLocations": ["photos", "files", "clipboard"]},
        }],
    }


def main(arguments):
    file_name = f"{NAME}.shortcut"
    data = plistlib.dumps(workflow(), fmt=plistlib.FMT_BINARY)
    if arguments[:1] == ["--unsigned"]:
        if len(arguments) != 2:
            sys.exit("--unsigned needs a folder")
        folder = pathlib.Path(arguments[1])
        folder.mkdir(parents=True, exist_ok=True)
        (folder / file_name).write_bytes(data)
        return
    with tempfile.TemporaryDirectory() as folder:
        source, signed = pathlib.Path(folder) / file_name, pathlib.Path(folder) / f"signed {file_name}"
        source.write_bytes(data)
        subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(source), "--output", str(signed)],
                       check=True, timeout=60)
        # Copied over whole, never signed on top of the file already there.
        OUT.mkdir(parents=True, exist_ok=True)
        (OUT / file_name).write_bytes(signed.read_bytes())
    print(f"{(OUT / file_name).relative_to(e.ROOT)}, {(OUT / file_name).stat().st_size} bytes")


if __name__ == "__main__":
    main(sys.argv[1:])
