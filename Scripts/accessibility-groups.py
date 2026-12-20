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
    "workiz-light": ["WorkizLightAccessibilityTests", "WorkizLargestLightAccessibilityTests"],
    "signoff-settings": ["JobSignOffScreenshotTests", "SettingsAccessibilityTests",
                         "ProcedureStepScreenTests"],
    "day-debrief": ["GoalsActivityAccessibilityTests", "JobDebriefScreenshotTests",
                    "AdaptiveWorkspaceUITests", "PreparedCardUITests"],
    # 21 minutes for the whole job on 17 December 2026, the shortest then. The tour file suite is
    # estimated at 4 (4 launches, 2 audits).
    "conversation-setup": ["OnboardingAccessibilityTests", "ManagedOnboardingUITests",
                           "SessionSurfaceAccessibilityTests", "ConversationPageTests",
                           "PrivateConversationUITests", "LiveHintsAccessibilityTests",
                           "RealtimeModelSetupUITests", "TourFileUITests"],
    # 18-19 minutes for the whole job on 2 and 13 December 2026. The glasses family suite is
    # estimated at 5 (3 launches, 8 audits).
    "vaults": ["VaultSetupUITests", "VaultLinkScreenshotTests", "VaultAuthoringUITests",
               "PublishedVaultRowUITests", "FieldAssistModeUITests",
               "DynamicTypeAccessibilityTests", "GlassesFamilyAccessibilityTests"],
    # The import suite is 13 minutes on a Mac (seven tests, 19 audits), the report screen 5. The
    # import suite ran in "vaults" until 20 December 2026, when the two together hit the limit on
    # three runs.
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
        return subprocess.call(command + selectors, cwd=ROOT)
    return 0


if __name__ == "__main__":
    sys.exit(main())
