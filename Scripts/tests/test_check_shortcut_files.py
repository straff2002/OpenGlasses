"""The signed-Shortcut check finds what it is there to find."""
import copy
import importlib.util
import pathlib
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "check-shortcut-files.py"
spec = importlib.util.spec_from_file_location("check_shortcut_files", SCRIPT)
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


def step(kind, **given):
    return {checker.NAME: f"is.workflow.actions.{kind}", checker.GIVEN: given}


def text(string, *places):
    return {"WFSerializationType": "WFTextTokenString",
            "Value": {"string": string, "attachmentsByRange": {f"{{{at}, 1}}": {"Type": "ExtensionInput"} for at in places}}}


GOOD = [
    step("gettext", UUID="A", WFTextActionText=text("hello \ufffc", 6)),
    step("conditional", GroupingIdentifier="G", WFControlFlowMode=0, WFInput={"Type": "ActionOutput", "OutputUUID": "A"}),
    step("setvariable", WFVariableName="Said", WFInput={"Type": "ActionOutput", "OutputUUID": "A"}),
    step("conditional", GroupingIdentifier="G", WFControlFlowMode=2, UUID="B"),
    step("output", WFOutput={"Type": "Variable", "VariableName": "Said"}),
]


class Problems(unittest.TestCase):
    def found(self, change=lambda steps: None):
        steps = copy.deepcopy(GOOD)
        change(steps)
        return checker.problems({checker.ACTIONS: steps})

    def test_good_steps_have_none(self):
        self.assertEqual(self.found(), [])

    def test_a_block_that_never_closes(self):
        self.assertIn("never close", self.found(lambda steps: steps.pop(3))[0])

    def test_a_result_made_inside_a_block_is_not_seen_after_it(self):
        def change(steps):
            steps.insert(2, step("gettext", UUID="C", WFTextActionText=text("inside")))
            steps.append(step("output", WFOutput={"Type": "ActionOutput", "OutputUUID": "C", "OutputName": "Text"}))
        self.assertEqual(self.found(change), ["step 7 (output): uses Text where it can't be seen"])

    def test_a_variable_nothing_sets(self):
        self.assertEqual(self.found(lambda steps: steps.pop(2)), ["step 4 (output): uses Said, which nothing sets"])

    def test_a_blank_after_an_emoji_counts_it_as_two(self):
        def with_blank(at):
            return self.found(lambda steps: steps[0][checker.GIVEN].update(WFTextActionText=text("😀\ufffc", at)))
        self.assertEqual(with_blank(2), [])
        self.assertEqual(len(with_blank(1)), 1)

    def test_an_id_used_twice(self):
        self.assertIn("another step has", self.found(lambda steps: steps[3][checker.GIVEN].update(UUID="A"))[0])

    def test_a_step_that_captures_something(self):
        for kind in ("takescreenshot", "takephoto", "takevideo", "recordaudio"):
            self.assertIn("captures something", self.found(lambda steps: steps.append(step(kind)))[0])
        self.assertEqual(self.found(lambda steps: steps.append(step("getlastscreenshot", WFGetLatestPhotoCount=1))), [])

    def test_a_step_that_speaks_by_itself(self):
        found = self.found(lambda steps: steps.append(step("speaktext", WFText=text("hello"))))
        self.assertEqual(found, ["step 6 (speaktext): speaks through the phone's own speaker: "
                                 "only Avenkin's own action may speak"])


class ReadNotifications(unittest.TestCase):
    """The Shortcut that hands a notification to Avenkin, as its script makes it."""

    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location("notifications", SCRIPT.parent / "make-shortcut-notifications.py")
        cls.maker = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.maker)
        cls.workflow = cls.maker.workflow()
        cls.steps = cls.workflow[checker.ACTIONS]

    def test_it_is_well_formed_and_the_same_each_time(self):
        self.assertEqual(checker.problems(self.workflow), [])
        self.assertEqual(self.workflow, self.maker.workflow())

    def test_the_trigger_is_left_for_the_wearer_to_fill_in(self):
        [trigger] = self.workflow["WFWorkflowTriggers"]
        self.assertEqual(trigger["WFTriggerIdentifier"], "WFNotificationTrigger")
        self.assertEqual(trigger["WFTriggerSerializedParameters"], {})

    def test_it_shows_and_says_nothing_itself(self):
        kinds = {step[checker.NAME].split(".actions.")[-1] for step in self.steps}
        self.assertTrue(kinds.isdisjoint({"speaktext", "notification", "showresult", "alert"}), kinds)

    def test_run_by_hand_it_answers_and_stops_first(self):
        condition, answer = self.steps[1], self.steps[2]
        self.assertEqual(condition[checker.GIVEN]["WFCondition"], self.maker.e.HAS_NO_VALUE)
        self.assertEqual(condition[checker.GIVEN]["WFInput"]["Variable"]["Value"], {"Type": "ExtensionInput"})
        self.assertEqual(answer[checker.GIVEN]["WFOutput"]["Value"]["string"], "There is no notification to read.")

    def test_avenkin_is_called_once_and_only_when_nothing_looks_like_a_code(self):
        calls = [at for at, step in enumerate(self.steps) if step[checker.NAME].endswith(".ReadNotificationIntent")]
        self.assertEqual(len(calls), 1)
        [search] = [step[checker.GIVEN] for step in self.steps if step[checker.NAME].endswith("text.match")]
        self.assertEqual(search["WFMatchTextPattern"], self.maker.e.CODE)
        condition = self.steps[calls[0] - 1][checker.GIVEN]
        self.assertEqual(condition["WFCondition"], self.maker.e.HAS_NO_VALUE)
        self.assertEqual(condition["WFInput"]["Variable"]["Value"]["OutputUUID"], search["UUID"])
        [app] = self.steps[calls[0]][checker.GIVEN]["app"]["Value"]["attachmentsByRange"].values()
        self.assertEqual(app["Aggrandizements"][0]["PropertyName"], "App")


class Compare(unittest.TestCase):
    def test_a_changed_step_and_a_missing_one(self):
        made = {checker.ACTIONS: GOOD}
        self.assertEqual(checker.compare({checker.ACTIONS: copy.deepcopy(GOOD)}, made), [])
        changed = copy.deepcopy(GOOD)
        changed[2][checker.GIVEN]["WFVariableName"] = "Other"
        self.assertIn("from step 3", checker.compare({checker.ACTIONS: changed}, made)[0])
        self.assertIn("from step 5", checker.compare({checker.ACTIONS: GOOD[:4]}, made)[0])

    def test_a_changed_trigger(self):
        self.assertIn("trigger", checker.compare({checker.ACTIONS: GOOD, "WFWorkflowTriggers": [1]}, {checker.ACTIONS: GOOD})[0])


if __name__ == "__main__":
    unittest.main()
