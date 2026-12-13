"""Plan NY P5: the pure parts of Scripts/describe-diagram-pages.py, on synthetic text written here."""
import importlib.util
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("describe_diagram_pages", ROOT / "Scripts" / "describe-diagram-pages.py")
describe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(describe)

PROSE = ("The blower assembly slides out of the cabinet once the two front screws are removed. "
         "Disconnect power at the service switch before opening the panel. ") * 4

TEXT = (
    "# tumblewick-service\n"
    "\nPage 1\n\n## Removing the blower\n" + PROSE + "\n"
    "\nPage 2\n\n<!-- page: diagram -->\nW1 W2 Y1 C R\nTB1 TB2\n"
    "\nPage 3\n\n" + PROSE + "￼\n"
    "\nPage 4\n\n" + PROSE + "\n"
)


class SplitAndCandidates(unittest.TestCase):
    def test_split_round_trips(self):
        preamble, pages = describe.split_pages(TEXT)
        self.assertEqual([p for p, _ in pages], [1, 2, 3, 4])
        self.assertEqual(preamble + "".join(f"Page {p}{b}" for p, b in pages), TEXT)

    def test_no_markers_is_one_preamble(self):
        self.assertEqual(describe.split_pages("plain text"), ("plain text", []))

    def test_candidates_are_tagged_pictured_or_wordless(self):
        # 2 is tagged a drawing, 3 holds a picture, 1 and 4 are prose.
        self.assertEqual(describe.candidate_pages(TEXT), [2, 3])
        self.assertTrue(describe.is_candidate("\n\nFig. 3\nA B C\n"))
        self.assertFalse(describe.is_candidate(PROSE))

    def test_a_page_number_in_prose_is_not_a_marker(self):
        preamble, pages = describe.split_pages("intro\nsee Page 12 for wiring\n\nPage 1\n\nbody\n")
        self.assertEqual([p for p, _ in pages], [1])


class Replies(unittest.TestCase):
    def reply(self, **values):
        base = {"drawing": True, "description": "", "keywords": []}
        base.update(values)
        return json.dumps(base)

    def test_not_a_drawing_writes_nothing(self):
        self.assertEqual(describe.parse_reply(self.reply(drawing=False, description="x", keywords=["y"])),
                         (False, "", []))

    def test_cleans_markup_and_line_breaks(self):
        drawing, description, keywords = describe.parse_reply(self.reply(
            description="Wiring of the\ncontrol board <!-- page: diagram --> ## to the fan",
            keywords=["fan motor", "Fan Motor", " ", "terminal\nTB1", "#heading"]))
        self.assertTrue(drawing)
        self.assertEqual(description, "Wiring of the control board to the fan")
        self.assertEqual(keywords, ["fan motor", "terminal TB1", "heading"])

    def test_caps_length(self):
        _, description, keywords = describe.parse_reply(self.reply(
            description=" ".join(["word"] * 200), keywords=[f"k{i}" for i in range(50)]))
        self.assertEqual(len(description.split()), describe.MAX_DESCRIPTION_WORDS)
        self.assertEqual(len(keywords), describe.MAX_KEYWORDS)

    def test_empty_drawing_is_not_a_drawing(self):
        self.assertEqual(describe.parse_reply(self.reply(description=" ", keywords=[])), (False, "", []))

    def test_rejects_the_wrong_shape(self):
        for bad in ['[]', '{"drawing": "yes", "description": "", "keywords": []}', '{"drawing": true}']:
            with self.assertRaises(ValueError):
                describe.parse_reply(bad)


class LocalReplies(unittest.TestCase):
    """The MLX backend's reply has no enforced schema: the first JSON object in it is read."""

    def test_reads_the_object_in_a_fence_or_after_thinking(self):
        body = {"drawing": True, "description": "Wiring of the control board", "keywords": ["TB1"]}
        for reply in [json.dumps(body),
                      "```json\n" + json.dumps(body) + "\n```",
                      "<think>a {draft} here</think>\nSure: " + json.dumps(body) + " Hope this helps.",
                      "Notes {not json} then " + json.dumps(body)]:
            self.assertEqual(describe.parse_reply(describe.reply_json(reply)),
                             (True, "Wiring of the control board", ["TB1"]))

    def test_not_a_drawing_may_leave_out_the_empty_fields(self):
        self.assertEqual(describe.parse_reply(describe.reply_json('{"drawing": false}')), (False, "", []))
        with self.assertRaises(ValueError):
            describe.parse_reply(describe.reply_json('{"drawing": true}'))

    def test_no_object_is_an_error(self):
        for reply in ["", "no drawing here", "[1, 2]", "{broken"]:
            with self.assertRaises(ValueError):
                describe.reply_json(reply)

    def test_local_prompt_is_the_cloud_prompt_and_the_shape(self):
        cloud = describe.page_prompt(2, "\n<!-- page: diagram -->\nTB1\n")
        local = describe.page_prompt(2, "\n<!-- page: diagram -->\nTB1\n", local=True)
        self.assertTrue(local.startswith(cloud))
        self.assertIn('"drawing"', local[len(cloud):])
        self.assertNotIn("<!-- page", cloud)
        self.assertIn("page 2 ", cloud)

    def test_percentile(self):
        self.assertIsNone(describe.percentile([], 0.5))
        self.assertEqual(describe.percentile([3, 1, 2], 0.5), 2)
        self.assertEqual(describe.percentile(list(range(1, 11)), 0.9), 9)
        self.assertEqual(describe.percentile([5], 0.9), 5)

    def test_pages_folder_by_size(self):
        self.assertEqual(describe.pages_folder(describe.DEFAULT_LONG_EDGE), "pages")
        self.assertEqual(describe.pages_folder(1024), "pages-1024")

    def test_process_memory_reads_or_stays_empty(self):
        memory = describe._process_memory()
        self.assertGreater(memory["rss_peak_gb"], 0)
        if "footprint_gb" in memory:
            self.assertGreaterEqual(memory["footprint_peak_gb"], memory["footprint_gb"])

    def test_only_file(self):
        import tempfile, os
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "only.tsv")
            with open(path, "w") as handle:
                handle.write("a.pdf\t3\nb c.pdf\t12\nbad line\na.pdf\tx\n")
            self.assertEqual(describe.parse_only(path), {("a.pdf", 3), ("b c.pdf", 12)})


class Writing(unittest.TestCase):
    def test_block_reopens_the_page(self):
        block = describe.described_block(2, "Wiring of the control board", ["control board", "TB1"])
        self.assertEqual(block, "\nPage 2\n\nDrawing on this page: Wiring of the control board.\n"
                                "Keywords: control board, TB1.\n")

    def test_apply_puts_the_block_after_its_page_and_keeps_every_line(self):
        out = describe.apply_descriptions(TEXT, {2: ("Wiring of the control board", ["TB1"]), 9: ("absent", [])})
        _, pages = describe.split_pages(out)
        self.assertEqual([p for p, _ in pages], [1, 2, 2, 3, 4])
        self.assertIn("Drawing on this page: Wiring of the control board.", pages[2][1])
        self.assertNotIn("Drawing on this page", pages[1][1])
        # Removing the block gives the original text back.
        self.assertEqual(out.replace(describe.described_block(2, "Wiring of the control board", ["TB1"]), ""), TEXT)

    def test_apply_without_descriptions_is_the_text(self):
        self.assertEqual(describe.apply_descriptions(TEXT, {}), TEXT)
        self.assertEqual(describe.apply_descriptions(TEXT, {2: ("", [])}), TEXT)

    def test_prompt_text_drops_the_tag_and_caps(self):
        self.assertEqual(describe.page_text_for_prompt("\n<!-- page: diagram -->\nA B\n"), "A B")
        self.assertEqual(describe.page_text_for_prompt("\n \n"), "(no text on this page)")
        self.assertTrue(describe.page_text_for_prompt("x" * 9000).endswith(" …"))

    def test_manifest_ships_text_with_the_pdf_as_source(self):
        manifest = {"id": "v", "documents": [
            {"file": "a.pdf", "title": "A", "kind": "service_manual"},
            {"file": "b.md", "title": "B"}]}
        out = describe.published_manifest(manifest, {"a.pdf": "a.md"})
        self.assertEqual(out["documents"][0], {"file": "a.md", "title": "A", "kind": "service_manual", "source": "a.pdf"})
        self.assertEqual(out["documents"][1], {"file": "b.md", "title": "B"})
        self.assertEqual(manifest["documents"][0]["file"], "a.pdf")


class Shards(unittest.TestCase):
    def test_parse_shard(self):
        self.assertEqual(describe.parse_shard("0/1"), (0, 1))
        self.assertEqual(describe.parse_shard("2/3"), (2, 3))
        for bad in ["3/3", "1/0", "a/2", "1"]:
            with self.assertRaises(Exception):
                describe.parse_shard(bad)

    def test_records_read_every_shard(self):
        import tempfile, os
        with tempfile.TemporaryDirectory() as work:
            for name, page in [("descriptions.jsonl", 1), ("descriptions-1.jsonl", 2), ("other.jsonl", 3)]:
                with open(os.path.join(work, name), "w") as handle:
                    handle.write(json.dumps({"file": "a.pdf", "page": page, "status": "ok"}) + "\n\n")
            self.assertEqual(sorted(r["page"] for r in describe._records(work)), [1, 2])
            self.assertEqual(describe._records(os.path.join(work, "missing")), [])


if __name__ == "__main__":
    unittest.main()
