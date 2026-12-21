"""When a failed audit group may run its stalled tests a second time."""
import importlib.util
from pathlib import Path
import unittest
from unittest import mock

PATH = Path(__file__).resolve().parents[1] / "accessibility-groups.py"
spec = importlib.util.spec_from_file_location("accessibility_groups", PATH)
groups = importlib.util.module_from_spec(spec)
spec.loader.exec_module(groups)

STALL = "Test exceeded execution time allowance of 5 minutes"
FINDING = "failed - Job tab: 1 accessibility audit issue(s)."


def summary(*failures, failed=None):
    return {"failedTests": len({test for test, _ in failures}) if failed is None else failed,
            "testFailures": [{"testIdentifierString": test, "failureText": text} for test, text in failures]}


class StalledTests(unittest.TestCase):
    def test_a_stall_alone_runs_again(self):
        self.assertEqual(groups.stalled_tests(summary(("A/testOne()", STALL))), ["A/testOne"])

    def test_a_real_finding_stops_the_second_try(self):
        self.assertEqual(groups.stalled_tests(summary(("A/testOne()", STALL), ("A/testTwo()", FINDING))), [])
        self.assertEqual(groups.stalled_tests(summary(("A/testOne()", STALL), ("A/testOne()", FINDING))), [])
        self.assertEqual(groups.stalled_tests(summary(("A/testOne()", FINDING))), [])

    def test_what_is_not_understood_stays_failed(self):
        self.assertEqual(groups.stalled_tests({}), [])
        self.assertEqual(groups.stalled_tests(summary(("A/testOne()", STALL), failed=2)), [])
        self.assertEqual(groups.stalled_tests(summary(("A.testOne", STALL))), [])
        many = [(f"A/test{i}()", STALL) for i in range(groups.MOST_RERUN + 1)]
        self.assertEqual(groups.stalled_tests(summary(*many)), [])


class Run(unittest.TestCase):
    COMMAND = ["xcodebuild", "-resultBundlePath", "Results.xcresult"]

    def run_group(self, statuses, record):
        with mock.patch.object(groups.subprocess, "call", side_effect=statuses) as call, \
                mock.patch.object(groups.subprocess, "check_output", return_value=groups.json.dumps(record)):
            return groups.run(self.COMMAND, ["-only-testing:OpenGlassesUITests/A"]), call.call_args_list

    def test_only_the_stalled_test_runs_again_into_its_own_results(self):
        status, calls = self.run_group([65, 0], summary(("A/testOne()", STALL)))
        self.assertEqual(status, 0)
        self.assertEqual(calls[1].args[0], ["xcodebuild", "-resultBundlePath", "Results-second-try.xcresult",
                                            "-only-testing:OpenGlassesUITests/A/testOne"])

    def test_a_second_stall_fails(self):
        self.assertEqual(self.run_group([65, 65], summary(("A/testOne()", STALL)))[0], 65)

    def test_a_finding_and_a_pass_run_once(self):
        self.assertEqual(len(self.run_group([65], summary(("A/testOne()", FINDING)))[1]), 1)
        self.assertEqual(len(self.run_group([0], summary())[1]), 1)


if __name__ == "__main__":
    unittest.main()
