#!/usr/bin/env python3
"""Makes Avenkin Check Email and Avenkin Check Messages, each with its daily time inside.

    Scripts/make-shortcut-checks.py                 write and sign both into the app's resources
    Scripts/make-shortcut-checks.py --unsigned DIR  write unsigned files to DIR, to read or compare

The wearer adds them from Automation & Agents > Email and Message Checks, sets the time and turns the
automation on. Each finds what is unread from the last day and hands it to Avenkin's own review action,
which leaves a quiet notification when something needs the wearer. With nothing to hand over, Avenkin is
not called.

What looks like a sign-in code, junk mail, and messages from unknown senders never leave Shortcuts. The
time's repeat is left out on purpose: Shortcuts reads that as every day, and the value it would store
holds the calendar and region of whoever made the file.

A change to the steps needs that day's date as VERSION. The names are AutomationCheck.shortcutName.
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

VERSION, DAYS, MOST = 20261227, 1, 25
OUT = e.RESOURCES / "ShortcutChecks"


def drop_what_is_read(steps):
    """Only what the phone clearly says is read, so an answer in words not known here is still checked."""
    steps.when(steps.matches(e.field(e.ITEM, "isRead", "isRead"), e.YES), e.HAS_VALUE, lambda: e.drop(steps))


def check_messages(steps, days):
    found = e.find_dated(steps, "com.apple.MobileSMS", "Messages", "MessageEntity", "Messages", "date", days, 100)

    def look():
        sender = steps.text(e.field(e.ITEM, "author", "author"))
        words = steps.one_line(e.field(e.ITEM, "body", "body"))
        conversation = steps.one_line(e.field(e.ITEM, "conversation", "conversation"))
        steps.set("Keep", steps.text("yes"))
        drop_what_is_read(steps)
        steps.when(steps.matches(sender, e.KNOWN_SENDER), e.HAS_NO_VALUE, lambda: e.drop(steps))
        start = steps.matches(words, r"^ ?\S[^\n]{0,199}")
        steps.when(start, e.HAS_NO_VALUE, lambda: e.drop(steps))
        steps.when(e.variable("Keep"), e.IS, lambda: e.keep_unless_a_code(steps, words, lambda: steps.collect(
            "Found", steps.text(e.when_it_came(steps, "date"), " | from ", sender, " | in ", conversation, " | ", start))),
            text="yes")

    return found, look


def check_email(steps, days):
    found = e.find_dated(steps, "com.apple.mobilemail", "Mail", "MailMessageEntity", "Emails", "dateReceived", days, 50)

    def look():
        name = steps.one_line(e.field(e.ITEM, "sender", "sender"))
        subject = steps.one_line(e.field(e.ITEM, "subject", "subject"))
        body = steps.one_line(e.field(e.ITEM, "body", "body"))
        steps.set("Keep", steps.text("yes"))
        drop_what_is_read(steps)
        steps.when(steps.matches(e.field(e.ITEM, "isJunk", "isJunk"), e.YES), e.HAS_VALUE, lambda: e.drop(steps))
        # Only the start is handed over, so only a little past it is looked at for a code.
        steps.when(e.variable("Keep"), e.IS, lambda: e.keep_unless_a_code(
            steps, steps.text(subject, " ", steps.matches(body, r"^[^\n]{1,400}")), lambda: steps.collect(
                "Found", steps.text(e.when_it_came(steps, "dateReceived"), " | from ", name, " | ", subject, " | ",
                                    steps.matches(body, r"^ ?\S[^\n]{0,299}")))), text="yes")

    return found, look


CHECKS = [
    ("Avenkin Check Email", "Reads your unread mail from the last day, but no junk and nothing that looks like a "
     "sign-in code, and hands the start of each to Avenkin.", check_email, "ReviewEmailIntent", "emails"),
    ("Avenkin Check Messages", "Reads your unread messages from the last day, but none from unknown senders and "
     "nothing that looks like a sign-in code, and hands the start of each to Avenkin.",
     check_messages, "ReviewMessagesIntent", "messages"),
]


def workflow(name, touches, find, intent, parameter):
    steps = e.Steps({"id": name.lower().replace(" ", "_")})
    written = datetime.datetime.strptime(str(VERSION), "%Y%m%d").strftime("%Y.%m.%d")
    steps.add("comment", WFCommentActionText=f"{name}, version {written}. Made for the Avenkin app.\n\n{touches} "
              "Avenkin leaves a quiet notification when something needs you, and says nothing when nothing does.\n\n"
              "Set the time you want, then turn on Enabled.")
    steps.set("Days", steps.number(DAYS))
    found, look = find(steps, e.variable("Days"))
    steps.for_each(found, lambda: steps.when(steps.count("Found"), e.IS_NOT, look, text=str(MOST)))
    steps.when(steps.count("Found"), e.IS_NOT, lambda: relay.ours(
        steps, intent, "Review", **{parameter: e.text(steps.joined("Found"))}), text="0")
    e.never_given_nothing({"id": name}, steps.actions)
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
            "WFTriggerUUID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{name}/trigger")).upper(),
            "WFTriggerSerializedParameters": {"WFTimeEvent": "time", "WFTimeComponents": {"hour": 8, "minute": 0}},
        }],
    }


def main(arguments):
    unsigned = None
    if arguments[:1] == ["--unsigned"]:
        if len(arguments) != 2:
            sys.exit("--unsigned needs a folder")
        unsigned = pathlib.Path(arguments[1])
    (unsigned or OUT).mkdir(parents=True, exist_ok=True)
    for check in CHECKS:
        file_name = f"{check[0]}.shortcut"
        data = plistlib.dumps(workflow(*check), fmt=plistlib.FMT_BINARY)
        if unsigned:
            (unsigned / file_name).write_bytes(data)
            continue
        with tempfile.TemporaryDirectory() as folder:
            source, signed = pathlib.Path(folder) / file_name, pathlib.Path(folder) / f"signed {file_name}"
            source.write_bytes(data)
            subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(source), "--output", str(signed)],
                           check=True, timeout=60)
            # Copied over whole, never signed on top of the file already there.
            (OUT / file_name).write_bytes(signed.read_bytes())
        print(f"{(OUT / file_name).relative_to(e.ROOT)}, {(OUT / file_name).stat().st_size} bytes")


if __name__ == "__main__":
    main(sys.argv[1:])
