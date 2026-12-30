#!/usr/bin/env python3
"""Makes Avenkin Read Notifications, which starts by itself when a notification arrives.

    Scripts/make-shortcut-notifications.py                 write and sign it into the app's resources
    Scripts/make-shortcut-notifications.py --unsigned DIR  write the unsigned file to DIR, to read or compare

The wearer adds it from Automation & Agents > Read Notifications Aloud, then chooses the app and turns its
automation on in Shortcuts. The trigger hands over the notification, and its words go to Avenkin's own
action, which says them or stays silent.

What looks like a sign-in code never leaves Shortcuts. Nothing here speaks or shows the words:
Shortcuts' own Speak Text uses the phone's speaker.

A change to the steps needs that day's date as VERSION. The name is ReadNotificationsShortcut.name.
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
NAME = "Avenkin Read Notifications"
OUT = e.RESOURCES / "ShortcutNotifications"
HANDED = {"Type": "ExtensionInput"}


def workflow():
    steps = e.Steps({"id": "avenkin_read_notifications"})
    written = datetime.datetime.strptime(str(VERSION), "%Y%m%d").strftime("%Y.%m.%d")
    steps.add("comment", WFCommentActionText=f"{NAME}, version {written}. Made for the Avenkin app.\n\n"
              "When a notification arrives from an app you choose, Avenkin says it in your glasses or headphones. It "
              "uses a voice on your iPhone, and never the iPhone's own speaker unless Speaker Mode is on in Avenkin.\n\n"
              "A notification that looks like a sign-in code is not handed to Avenkin. Choose only apps whose "
              "notifications you are happy to have said aloud.")
    steps.when(HANDED, e.HAS_NO_VALUE, lambda: steps.answer("There is no notification to read."))
    # The words are the notification as text, seen on a phone. Its properties have not been read on one,
    # so nothing depends on them: each may be empty.
    words = steps.one_line(HANDED)
    # "Your code" can be the title and the digits the message, so the title is looked at too.
    code = steps.matches(steps.text(e.item_property(HANDED, "Title"), " ", e.item_property(HANDED, "Subtitle"), " ",
                                    words), e.CODE)
    steps.when(code, e.HAS_NO_VALUE, lambda: relay.ours(
        steps, "ReadNotificationIntent", "Said", text=e.text(words), app=e.text(e.item_property(HANDED, "App"))))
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
            "WFTriggerIdentifier": "WFNotificationTrigger",
            "WFTriggerUUID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{NAME}/trigger")).upper(),
            # Which app is the wearer's choice, made in Shortcuts.
            "WFTriggerSerializedParameters": {},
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
