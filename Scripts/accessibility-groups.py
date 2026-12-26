#!/usr/bin/env python3
"""Keep every UI-test class in exactly one bounded accessibility audit group."""
import argparse
import collections
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
# Balanced on per-class times from the last four runs that reached the audits (8-10 November 2026).
# A group is expected to take 18-24 minutes of tests, and 20-25 when each class takes its longest
# time, plus about 2 minutes to start, inside the 35-minute step limit. The Workiz suites take
# 7-12 minutes each, so no group holds more than two: three together hit the limit (run
# 42831353943). JobTabAccessibilityTests takes about 19 minutes, plus three newer tests, so it
# runs alone. Classes added after those runs are estimates; replace them with real times after
# the next complete run. Unit Tests runs --check on pull requests: add a new class to a group in
# the PR that adds the class.
GROUPS = {
    "jobs": ["JobTabAccessibilityTests"],
    "workiz-dark": ["WorkizDarkAccessibilityTests", "WorkizLargestDarkAccessibilityTests"],
    # About 21 minutes of tests on 19 December 2026. The report screen's 5 were here too until then.
    # The booking model suite is estimated at 3 (one launch, 3 audits). With it the tests took 25
    # minutes on one run on 25 December 2026 and went past the job's 40 on another, on a slow
    # runner (one test 542 s where it had taken 216). It can't go to a tour group as it is: its
    # fixture keeps a booking and a document on a tour with the id of the one the trip facts test
    # ends, and on a simulator where it had run first that test failed five runs of six, and
    # passed the three where it hadn't (a Mac, 25 December 2026).
    "workiz-light": ["WorkizLightAccessibilityTests", "WorkizLargestLightAccessibilityTests",
                     "BookingModelUITests"],
    "signoff-settings": ["JobSignOffScreenshotTests", "SettingsAccessibilityTests",
                         "ProcedureStepScreenTests"],
    "day-debrief": ["GoalsActivityAccessibilityTests", "JobDebriefScreenshotTests",
                    "AdaptiveWorkspaceUITests", "PreparedCardUITests"],
    # 21 minutes for the whole job on 17 December 2026, the shortest then.
    "conversation-setup": ["OnboardingAccessibilityTests", "ManagedOnboardingUITests",
                           "SessionSurfaceAccessibilityTests", "ConversationPageTests",
                           "PrivateConversationUITests", "LiveHintsAccessibilityTests",
                           "RealtimeModelSetupUITests"],
    # The tour file suites, each alone. They were one suite in "conversation-setup" until 25
    # December 2026 and never finished there: on 22, 23 and 24 December 2026 the rest of the group
    # took 18 to 19 minutes, the suite's first four tests 16 more (the booking test 587 seconds of
    # its 600 on the 22nd), and the job hit its limit in the fifth. On a Mac on the 25th the five
    # tests at the default size took 6 to 7 minutes and the four at the largest 12 to 13. CI took
    # twice that on its first run of the two groups, 13 and 27 minutes, and the booking test's 619
    # seconds were over the 600 a test may have (635 on the second run). So that test's second half
    # is a suite of its own, which ran in "tours" until 26 December 2026. There it took 670 and 655
    # seconds on two pull requests, over the 600 again, so the group ran it twice each time, and on
    # one the second try hit the step's 40 minutes with every test passed. The tour file suite took
    # 1,166 and 1,029 seconds on those two. So the reminders suite is now three shorter tests
    # (estimated 6 to 10 minutes together) in a group of its own: with the tour file suite's 20
    # they would be past the 25 a group is meant to take at its longest.
    "tours": ["TourFileUITests"],
    "tours-reminders": ["TourBookingRemindersUITests"],
    "tours-large-text": ["TourFileLargeTextUITests"],
    # 18-19 minutes for the whole job on 2 and 13 December 2026. The glasses family suite is
    # estimated at 5 (3 launches, 8 audits), the chat list deletion suite at 1 (one launch, no audit).
    "vaults": ["VaultSetupUITests", "VaultLinkScreenshotTests", "VaultAuthoringUITests",
               "PublishedVaultRowUITests", "FieldAssistModeUITests",
               "DynamicTypeAccessibilityTests", "GlassesFamilyAccessibilityTests",
               "ChatListDeletionUITests"],
    # The import suite is 13 minutes on a Mac (seven tests, 19 audits), the report screen 5. The
    # import suite ran in "vaults" until 20 December 2026, when the two together hit the limit on
    # three runs. Plan NZ P6 added three tests and 11 audits (estimated 7 minutes) on 21 December
    # 2026; if the group nears the limit, the report screen moves to the shortest group.
    "import-report": ["AssistantImportUITests", "ReportScreenUITests"],
}


def validate():
    # Every class with its superclass, so a suite that inherits from a shared case (which
    # itself inherits from AccessibilityAuditCase) is found too.
    declaration = re.compile(r"^\s*(?:final\s+)?class\s+(\w+)\s*:\s*(\w+)", re.MULTILINE)
    parents = {}
    for path in (ROOT / "OpenGlassesUITests").glob("*.swift"):
        parents.update(declaration.findall(path.read_text()))

    def is_test_case(name, seen=()):
        parent = parents.get(name)
        if parent in ("AccessibilityAuditCase", "XCTestCase"):
            return True
        return parent in parents and parent not in seen and is_test_case(parent, seen + (name,))

    test_cases = {name for name in parents if is_test_case(name)}
    # A shared case that other suites subclass holds no tests of its own: selecting it would
    # run nothing, so its subclasses are what get grouped.
    bases = {parents[name] for name in test_cases}
    discovered = test_cases - bases
    discovered.discard("AccessibilityAuditCase")
    assigned = collections.Counter(name for names in GROUPS.values() for name in names)
    missing = sorted(discovered - assigned.keys())
    unknown = sorted(assigned.keys() - discovered)
    duplicates = sorted(name for name, count in assigned.items() if count != 1)
    if missing or unknown or duplicates:
        raise ValueError(f"UI test grouping is incomplete: missing={missing}, unknown={unknown}, duplicates={duplicates}")
    return discovered


TIMED_OUT = "Test exceeded execution time allowance"
# More than this many stalled tests is a runner in trouble, not one stalled audit.
MOST_RERUN = 2


def stalled_tests(summary):
    """The tests to run once more, or [] when the failure has to stand.

    Apple's audit call sometimes never returns: the app is idle, testmanagerd is busy in its
    contrast check, and the test runs out of time (19 and 20 December 2026, on two screens that
    pass in under two minutes). Nothing inside the test can end that call. Only a group whose every
    failure is a time-out is run again; one real finding and nothing is. A test that is simply too
    slow runs out of time again and fails.
    """
    failures = summary.get("testFailures", [])
    tests = sorted({failure.get("testIdentifierString", "") for failure in failures})
    if not failures or len(tests) > MOST_RERUN or summary.get("failedTests") != len(tests):
        return []
    if not all(failure.get("failureText", "").startswith(TIMED_OUT) for failure in failures):
        return []
    if not all(re.fullmatch(r"\w+/\w+\(\)", test) for test in tests):
        return []
    return [test[:-2] for test in tests]


def run(command, selectors):
    """xcodebuild's result, after running tests that only stalled a second time."""
    status = subprocess.call(command + selectors, cwd=ROOT)
    if status == 0 or "-resultBundlePath" not in command:
        return status
    at = command.index("-resultBundlePath") + 1
    result = command[at]
    try:
        summary = json.loads(subprocess.check_output(
            ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", result, "--compact"], cwd=ROOT))
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        print(f"[a11y-audit] couldn't read {result}: {error}", flush=True)
        return status
    tests = stalled_tests(summary)
    if not tests:
        return status
    print(f"[a11y-audit] only time-outs failed; running once more: {', '.join(tests)}", flush=True)
    again = list(command)
    again[at] = result.removesuffix(".xcresult") + "-second-try.xcresult"
    status = subprocess.call(again + ["-only-testing:OpenGlassesUITests/" + test for test in tests], cwd=ROOT)
    print(f"[a11y-audit] second try {'passed' if status == 0 else 'failed'}", flush=True)
    return status


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("--matrix", action="store_true")
    modes.add_argument("--check", action="store_true")
    modes.add_argument("--group", choices=GROUPS)
    parser.add_argument("command", nargs=argparse.REMAINDER,
                        help="Optional command after --; must start with xcodebuild")
    args = parser.parse_args()
    try:
        discovered = validate()
    except ValueError as error:
        parser.error(str(error))
    if args.matrix:
        print(json.dumps({"group": list(GROUPS)}))
    elif args.check:
        print(f"All {len(discovered)} UI-test classes assigned exactly once across {len(GROUPS)} groups.")
    else:
        selectors = ["-only-testing:OpenGlassesUITests/" + name for name in GROUPS[args.group]]
        command = args.command
        if command[:1] == ["--"]:
            command = command[1:]
        if not command:
            print(json.dumps(selectors))
            return 0
        if command[0] != "xcodebuild":
            parser.error("The group runner only accepts an xcodebuild command")
        return run(command, selectors)
    return 0


if __name__ == "__main__":
    sys.exit(main())
