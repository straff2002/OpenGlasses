#!/usr/bin/env python3
"""Describe a vault's diagram pages when it is published, so the phone can find them by their words.

Plan NY P5. A drawing (a wiring diagram, an exploded view, an installation figure) carries few or no
words a technician would ask with, so manual search rarely reaches the page. This step, run on a
Mac before a vault is signed, writes a short description and a keyword list for each page classed
as a diagram, and stores them in the vault as that page's searchable words. Nothing changes on the
phone: the vault ships the extracted text as a `.md` document whose manifest entry names the PDF as
its `source`, the format Plan LW's Route C already uses, so the phone indexes the words and
`manual_figure` still shows the page from the PDF.

  describe-diagram-pages.py candidates <text.md>
      print the pages classed as diagrams (page numbers only)
  describe-diagram-pages.py describe --vault V --work W --key-file F --model M --send-pages [--limit N]
      extract each PDF's text into W (Scripts/extract-manual-text.swift), render each candidate page,
      ask the model for a description and keywords, and append one line per page to
      W/descriptions.jsonl (resumable: a page already there is not asked again; --shard K/N splits a
      vault's pages between N processes, each writing its own descriptions-K.jsonl)
  describe-diagram-pages.py describe --backend mlx --model DIR --vault V --work W [--limit N]
      the same, with a vision model run on this Mac through MLX (`mlx-vlm`, imported only here):
      DIR is a local model folder, nothing is downloaded and no page leaves the Mac. Each line also
      records the seconds the page took and the memory so far: MLX's peak, and the process's
      physical footprint (now and peak) and peak resident size. --long-edge renders the pages at
      another size, --cache-limit-mb caps MLX's buffer cache as the app does.
  describe-diagram-pages.py write --vault V --work W --out O [--without-descriptions]
      write the published vault to O: the manifest with each PDF document as `<name>.md` and the PDF
      as its `source`, the described text, and every other vault file copied

A page is classed as a diagram when the extractor tagged it a drawing (`<!-- page: diagram -->`),
when its text layer holds a picture, or when it carries under 400 characters of text. The model is
asked whether the page shows a drawing whose content its text does not already carry, and a page it
answers no for gets nothing written.

The description goes in as the page opened again after its own text (`Page N`, then the
description and keywords), so the chunker reads it as prose on page N: searched by meaning and by
words like any passage, and cited at the page the drawing is on. A drawing page's own labels stay a
drawing, reached by exact token as before.

With the default backend pages go to a cloud model: run `describe` only on manuals whose pages you may send to that model
provider, and have a person review the descriptions before the vault is signed. The key is read from
the file named by --key-file and is never printed or logged. Raw HTTP (urllib), so no package is
needed for that backend. The MLX backend asks the same question; it cannot enforce the reply's
schema, so it adds one line asking for the JSON object and reads the first one in the reply. Keep the
work folder outside every repository: it holds the manual's text and the
descriptions.
"""
import argparse
import base64
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request

DIAGRAM_MARKER = "<!-- page: diagram -->"
SPARSE_CHARACTERS = 400
MAX_DESCRIPTION_WORDS = 80
MAX_KEYWORDS = 20
MAX_PAGE_TEXT = 4000
API_URL = "https://api.anthropic.com/v1/messages"
API_VERSION = "2026-10-21"

LOCAL_MAX_TOKENS = 600
DEFAULT_LONG_EDGE = 1568

PAGE_MARKER = re.compile(r"^Page (\d{1,4})$", re.MULTILINE)

SCHEMA = {
    "type": "object",
    "properties": {
        "drawing": {"type": "boolean"},
        "description": {"type": "string"},
        "keywords": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["drawing", "description", "keywords"],
    "additionalProperties": False,
}

PROMPT = """This is page {page} of an equipment manual: the picture of the page, then the text a search \
index already holds for it.

Decide whether the page shows a drawing, diagram or photograph whose content the text below does not \
already carry: a wiring or circuit diagram, a refrigerant or water piping diagram, an exploded view or \
parts drawing, a dimension or installation-clearance drawing, a control board or terminal layout, a \
flow chart, a display or controller layout, an installation step drawn as a picture. A logo, a cover \
photograph, a decorative picture or a table already in the text is not.

If it is not, answer drawing false with an empty description and no keywords.

If it is, answer drawing true and write, for a technician searching the manual on a job:
- description: one to three plain sentences, at most {words} words, saying what the drawing shows and \
what a technician would use it for, naming the parts, connections, terminals, sensors and \
measurements it shows. Say only what the page shows; never add a value, step or part it does not.
- keywords: at most {keywords} search terms a technician might ask with (component names, terminal \
or connector labels, the kind of drawing), each one to four words.

Page text:
{text}"""


LOCAL_FORMAT = """Answer with only a JSON object and nothing else, in this shape: \
{"drawing": true or false, "description": "...", "keywords": ["...", "..."]}"""


# ---------------------------------------------------------------------------------------------------
# Pure: pages, candidates, replies, the described text.


def split_pages(text):
    """The text as (preamble, [(page, body)]), split at the extractor's `Page N` lines.

    `body` runs from the line after the marker to the line before the next one, so joining
    preamble + "Page N" + body for every page gives the text back."""
    matches = list(PAGE_MARKER.finditer(text))
    if not matches:
        return text, []
    preamble = text[: matches[0].start()]
    pages = []
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        pages.append((int(match.group(1)), text[match.end():end]))
    return preamble, pages


def is_candidate(body):
    """Whether a page is classed as a diagram: tagged a drawing, holding a picture, or nearly wordless."""
    if DIAGRAM_MARKER in body or "￼" in body or "�" in body:
        return True
    return len(re.sub(r"\s", "", body)) < SPARSE_CHARACTERS


def candidate_pages(text):
    """The page numbers classed as diagrams, in order, each once."""
    seen = []
    for page, body in split_pages(text)[1]:
        if is_candidate(body) and page not in seen:
            seen.append(page)
    return seen


def _clean(value):
    """One line of plain words: no line breaks, markup the chunker reads, or page markers."""
    value = re.sub(r"<!--.*?-->", " ", str(value))
    value = re.sub(r"[\r\n\t\f\u000b￼�]+", " ", value)
    value = value.replace("#", " ")
    return re.sub(r"\s+", " ", value).strip()


def parse_reply(text):
    """The model's JSON reply as (drawing, description, keywords), cleaned and capped.

    Raises ValueError on a reply that is not the schema's shape."""
    data = json.loads(text)
    if not isinstance(data, dict) or not isinstance(data.get("drawing"), bool):
        raise ValueError("reply has no drawing flag")
    if not isinstance(data.get("description"), str) or not isinstance(data.get("keywords"), list):
        raise ValueError("reply has no description or keywords")
    if not data["drawing"]:
        return False, "", []
    words = _clean(data["description"]).split(" ")
    description = " ".join(words[:MAX_DESCRIPTION_WORDS]).strip()
    keywords = []
    for keyword in data["keywords"]:
        cleaned = _clean(keyword).strip(" ,.;")
        if cleaned and cleaned.lower() not in (k.lower() for k in keywords):
            keywords.append(cleaned)
    keywords = keywords[:MAX_KEYWORDS]
    if not description and not keywords:
        return False, "", []
    return True, description, keywords


def page_prompt(page, body, local=False):
    """The question asked about one page; a local model, whose reply has no enforced schema, is also
    told the JSON shape."""
    prompt = PROMPT.format(page=page, words=MAX_DESCRIPTION_WORDS, keywords=MAX_KEYWORDS,
                           text=page_text_for_prompt(body))
    return prompt + "\n\n" + LOCAL_FORMAT if local else prompt


def reply_json(text):
    """The first JSON object in a local model's reply, as JSON text for `parse_reply`.

    A local model may wrap it in a code fence, think aloud first, add a sentence after it, or leave
    out the empty fields of a page that is not a drawing.
    Raises ValueError when the reply holds no JSON object."""
    text = re.sub(r"<think>.*?</think>", " ", str(text), flags=re.DOTALL)
    decoder = json.JSONDecoder()
    for match in re.finditer(r"\{", text):
        try:
            value, _ = decoder.raw_decode(text, match.start())
        except json.JSONDecodeError:
            continue
        if isinstance(value, dict):
            if value.get("drawing") is False:
                # A page that is not a drawing often comes back as {"drawing": false} alone.
                value.setdefault("description", "")
                value.setdefault("keywords", [])
            return json.dumps(value)
    raise ValueError("reply holds no JSON object")


def percentile(values, fraction):
    """The value at `fraction` (0–1) of the sorted values, nearest rank; None for no values."""
    ordered = sorted(values)
    if not ordered:
        return None
    rank = max(1, -(-len(ordered) * fraction // 1))
    return ordered[int(min(rank, len(ordered))) - 1]


def described_block(page, description, keywords):
    """What is written after a described page's own text: the page opened again, then its words."""
    lines = [f"Page {page}", ""]
    if description:
        sentence = description if description.endswith((".", "!", "?")) else description + "."
        lines.append(f"Drawing on this page: {sentence}")
    if keywords:
        lines.append("Keywords: " + ", ".join(keywords) + ".")
    return "\n" + "\n".join(lines) + "\n"


def apply_descriptions(text, descriptions):
    """The text with each described page's block after that page's own text.

    `descriptions` maps a page number to (description, keywords). A page the text does not hold, or
    a page with neither, is skipped; every other line of the text is left exactly as it was."""
    preamble, pages = split_pages(text)
    out = [preamble]
    written = set()
    for page, body in pages:
        out.append(f"Page {page}")
        out.append(body)
        entry = descriptions.get(page)
        if entry and page not in written and (entry[0] or entry[1]):
            if not body.endswith("\n"):
                out.append("\n")
            out.append(described_block(page, entry[0], entry[1]))
            written.add(page)
    return "".join(out)


def page_text_for_prompt(body):
    """A page's text as the prompt shows it: the drawing tag dropped, capped in length."""
    text = body.replace(DIAGRAM_MARKER, "").strip()
    if len(text) > MAX_PAGE_TEXT:
        text = text[:MAX_PAGE_TEXT] + " …"
    return text or "(no text on this page)"


def published_manifest(manifest, text_names):
    """The manifest a described vault ships: each PDF document `file` becomes its text, the PDF its `source`.

    `text_names` maps a PDF's file name to the text file written for it."""
    out = json.loads(json.dumps(manifest))
    for document in out.get("documents", []):
        name = document.get("file", "")
        if name.lower().endswith(".pdf") and name in text_names:
            document["source"] = name
            document["file"] = text_names[name]
    return out


# ---------------------------------------------------------------------------------------------------
# The Mac and the model.


def _inside_git_tree(path):
    path = os.path.abspath(path)
    while True:
        if os.path.exists(os.path.join(path, ".git")):
            return True
        parent = os.path.dirname(path)
        if parent == path:
            return False
        path = parent


def _fail(message):
    print(f"describe-diagram-pages: {message}", file=sys.stderr)
    sys.exit(2)


def _manifest(vault):
    with open(os.path.join(vault, "manifest.json")) as handle:
        return json.load(handle)


def _documents_dir(vault, manifest):
    return os.path.join(vault, manifest.get("documents_dir") or "documents")


def _text_name(pdf_name):
    return os.path.splitext(pdf_name)[0] + ".md"


def _extract(pdf, out):
    if os.path.exists(out):
        return
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "extract-manual-text.swift")
    result = subprocess.run(["swift", script, pdf, out], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode != 0 or not os.path.exists(out):
        _fail(f"the text extractor failed on document {os.path.basename(pdf)}")


RENDER_SWIFT = r"""
import AppKit
import PDFKit
let args = CommandLine.arguments
guard let document = PDFDocument(url: URL(fileURLWithPath: args[1])) else { exit(1) }
let out = URL(fileURLWithPath: args[2])
let longEdge = CGFloat(Double(args[3]) ?? 1568)
for item in args.dropFirst(4) {
    guard let number = Int(item), let page = document.page(at: number - 1) else { continue }
    let bounds = page.bounds(for: .mediaBox)
    let scale = longEdge / max(bounds.width, bounds.height)
    let size = NSSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    let image = page.thumbnail(of: size, for: .mediaBox)
    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { continue }
    try? png.write(to: out.appendingPathComponent("page-\(number).png"))
}
"""


def _render(pdf, pages, folder, long_edge=DEFAULT_LONG_EDGE):
    os.makedirs(folder, exist_ok=True)
    missing = [p for p in pages if not os.path.exists(os.path.join(folder, f"page-{p}.png"))]
    if not missing:
        return
    source = os.path.join(folder, "render.swift")
    with open(source, "w") as handle:
        handle.write(RENDER_SWIFT)
    for start in range(0, len(missing), 50):
        batch = [str(p) for p in missing[start:start + 50]]
        subprocess.run(["swift", source, pdf, folder, str(long_edge)] + batch,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def _call(key, body):
    headers = {"content-type": "application/json", "anthropic-version": API_VERSION, "x-api-key": key}
    request = urllib.request.Request(API_URL, data=json.dumps(body).encode(), headers=headers, method="POST")
    for attempt in range(5):
        try:
            with urllib.request.urlopen(request, timeout=300) as response:
                return response.status, json.loads(response.read())
        except urllib.error.HTTPError as error:
            if error.code in (429, 500, 502, 503, 529) and attempt < 4:
                time.sleep(5 * (attempt + 1))
                continue
            return error.code, None
        except urllib.error.URLError:
            if attempt < 4:
                time.sleep(5 * (attempt + 1))
                continue
            return -1, None
    return -1, None


class _CloudModel:
    """The cloud model, asked over HTTP with the reply's schema enforced."""

    def __init__(self, args):
        if not args.send_pages:
            _fail("describe sends page images and text to the model provider: pass --send-pages for manuals you may send")
        if not args.key_file:
            _fail("the cloud backend needs --key-file")
        if _inside_git_tree(args.key_file):
            _fail("the key file is inside a repository: keep it outside")
        with open(args.key_file) as handle:
            self.key = handle.read().strip()
        self.model, self.effort = args.model, args.effort

    def ask(self, image, prompt):
        """(reply text or None, failure status or None, usage dict)."""
        with open(image, "rb") as handle:
            data = base64.b64encode(handle.read()).decode()
        body = {"model": self.model, "max_tokens": 4000,
                "output_config": {"effort": self.effort, "format": {"type": "json_schema", "schema": SCHEMA}},
                "messages": [{"role": "user", "content": [
                    {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": data}},
                    {"type": "text", "text": prompt}]}]}
        status, response = _call(self.key, body)
        if status != 200 or response is None or response.get("stop_reason") != "end_turn":
            return None, f"failed {status} {response and response.get('stop_reason')}", {}
        usage = response.get("usage", {})
        reply = "".join(b.get("text", "") for b in response["content"] if b.get("type") == "text")
        return reply, None, {"tokens_in": usage.get("input_tokens", 0), "tokens_out": usage.get("output_tokens", 0)}


def _process_memory():
    """This process's memory in GB on macOS: the physical footprint now and at its peak (what iOS's
    memory limit counts, Metal buffers included) and the peak resident size; {} where unreadable."""
    import ctypes
    import resource
    out = {"rss_peak_gb": round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e9, 2)}
    if sys.platform != "darwin":
        return out
    try:
        libc = ctypes.CDLL(None)
        fields = [("virtual_size", ctypes.c_uint64), ("region_count", ctypes.c_int32), ("page_size", ctypes.c_int32)]
        fields += [(name, ctypes.c_uint64) for name in (
            "resident_size", "resident_size_peak", "device", "device_peak", "internal", "internal_peak",
            "external", "external_peak", "reusable", "reusable_peak", "purgeable_volatile_pmap",
            "purgeable_volatile_resident", "purgeable_volatile_virtual", "compressed", "compressed_peak",
            "compressed_lifetime", "phys_footprint", "min_address", "max_address",
            "ledger_phys_footprint_peak")]
        fields += [("spare", ctypes.c_uint64 * 32)]
        info_type = type("TaskVMInfo", (ctypes.Structure,), {"_fields_": fields})
        info = info_type()
        count = ctypes.c_uint32(ctypes.sizeof(info) // 4)
        libc.mach_task_self.restype = ctypes.c_uint32
        task = ctypes.c_uint32.in_dll(libc, "mach_task_self_")
        if libc.task_info(task, 22, ctypes.byref(info), ctypes.byref(count)) == 0:  # TASK_VM_INFO
            out["footprint_gb"] = round(info.phys_footprint / 1e9, 2)
            out["footprint_peak_gb"] = round(info.ledger_phys_footprint_peak / 1e9, 2)
    except (OSError, ValueError, AttributeError):
        pass
    return out


class _LocalModel:
    """A vision model run on this Mac with MLX. `mlx-vlm` is imported here only, so the rest of the
    script (and its tests) runs without it; the model folder must already be on disk."""

    local = True

    def __init__(self, args):
        if args.key_file:
            _fail("the mlx backend sends nothing anywhere: drop --key-file")
        if not os.path.isdir(args.model):
            _fail("for the mlx backend --model is a local model folder (nothing is downloaded)")
        os.environ["HF_HUB_OFFLINE"] = "1"
        os.environ["TRANSFORMERS_OFFLINE"] = "1"
        try:
            import mlx.core as mx
            from mlx_vlm import generate, load
            from mlx_vlm.prompt_utils import apply_chat_template
        except ImportError:
            _fail("the mlx backend needs mlx-vlm installed in the Python that runs this script")
        self.mx, self.generate, self.template = mx, generate, apply_chat_template
        if args.cache_limit_mb is not None:
            mx.set_cache_limit(args.cache_limit_mb * 1024 * 1024)
        self.model, self.processor = load(args.model)
        self.config = self.model.config
        self.max_tokens = args.max_tokens

    def ask(self, image, prompt):
        formatted = self.template(self.processor, self.config, prompt, num_images=1, enable_thinking=False)
        result = self.generate(self.model, self.processor, formatted, image=[image], max_tokens=self.max_tokens,
                               temperature=0.0, verbose=False)
        usage = {"tokens_in": result.prompt_tokens, "tokens_out": result.generation_tokens,
                 "peak_memory_gb": round(self.mx.get_peak_memory() / 1e9, 2)}
        usage.update(_process_memory())
        if result.generation_tokens >= self.max_tokens:
            return None, "failed length", usage
        return result.text, None, usage


def describe(args):
    if _inside_git_tree(args.work):
        _fail("the work folder holds manual text: keep it outside every repository")
    model = _LocalModel(args) if args.backend == "mlx" else _CloudModel(args)
    local = getattr(model, "local", False)
    os.makedirs(args.work, exist_ok=True)
    manifest = _manifest(args.vault)
    documents = _documents_dir(args.vault, manifest)
    shard, shards = args.shard
    log_path = os.path.join(args.work, "descriptions.jsonl" if shards == 1 else f"descriptions-{shard}.jsonl")
    done = {(r["file"], r["page"]) for r in _records(args.work) if r.get("status") == "ok"}
    asked = failed = drawings = 0
    tokens_in = tokens_out = 0
    seconds = []
    with open(log_path, "a") as log:
        for document in manifest.get("documents", []):
            name = document.get("file", "")
            if not name.lower().endswith(".pdf"):
                continue
            pdf = os.path.join(documents, name)
            text_path = os.path.join(args.work, "text", _text_name(name))
            os.makedirs(os.path.dirname(text_path), exist_ok=True)
            _extract(pdf, text_path)
            with open(text_path) as handle:
                pages = dict(split_pages(handle.read())[1])
            todo = [p for i, p in enumerate(candidate_pages_from(pages))
                    if (name, p) not in done and i % shards == shard]
            if args.only is not None:
                todo = [p for p in todo if (name, p) in args.only]
            if args.limit is not None:
                todo = todo[: max(0, args.limit - asked)]
            if not todo:
                continue
            folder = os.path.join(args.work, pages_folder(args.long_edge), os.path.splitext(name)[0])
            _render(pdf, todo, folder, args.long_edge)
            for page in todo:
                image = os.path.join(folder, f"page-{page}.png")
                if not os.path.exists(image):
                    failed += 1
                    log.write(json.dumps({"file": name, "page": page, "status": "unrendered"}) + "\n")
                    continue
                started = time.monotonic()
                reply, failure, usage = model.ask(image, page_prompt(page, pages[page], local=local))
                elapsed = round(time.monotonic() - started, 2)
                seconds.append(elapsed)
                asked += 1
                tokens_in += usage.get("tokens_in", 0)
                tokens_out += usage.get("tokens_out", 0)
                record = {"file": name, "page": page, "model": args.model if not local else os.path.basename(
                    os.path.normpath(args.model)), "seconds": elapsed}
                record.update(usage)
                if failure:
                    failed += 1
                    record.update(status=failure)
                else:
                    try:
                        drawing, description, keywords = parse_reply(reply_json(reply) if local else reply)
                    except (ValueError, json.JSONDecodeError):
                        failed += 1
                        record.update(status="unparsed", reply=(reply or "")[:2000])  # the work folder only
                    else:
                        drawings += int(drawing)
                        record.update(status="ok", drawing=drawing, description=description, keywords=keywords)
                log.write(json.dumps(record) + "\n")
                log.flush()
    print(f"asked {asked} pages, {drawings} drawings described, {failed} failed; "
          f"tokens in {tokens_in} out {tokens_out}; seconds a page median {percentile(seconds, 0.5)} "
          f"p90 {percentile(seconds, 0.9)}")


def pages_folder(long_edge):
    """Where the rendered pages go: `pages` at the default size, `pages-<long edge>` at any other."""
    return "pages" if long_edge == DEFAULT_LONG_EDGE else f"pages-{long_edge}"


def parse_only(path):
    """A file of `<document file><TAB><page>` lines: the only pages `describe` asks about."""
    out = set()
    with open(path) as handle:
        for line in handle:
            parts = line.rstrip("\n").split("\t")
            if len(parts) == 2 and parts[1].strip().isdigit():
                out.add((parts[0], int(parts[1])))
    return out


def _records(work):
    """Every description written into the work folder, shards included."""
    out = []
    for name in sorted(os.listdir(work)) if os.path.isdir(work) else []:
        if name.startswith("descriptions") and name.endswith(".jsonl"):
            with open(os.path.join(work, name)) as handle:
                out.extend(json.loads(line) for line in handle if line.strip())
    return out


def parse_shard(value):
    """`K/N`: this process asks for every Nth candidate page, starting at the Kth (from 0)."""
    match = re.fullmatch(r"(\d+)/(\d+)", value)
    if not match or int(match.group(2)) < 1 or int(match.group(1)) >= int(match.group(2)):
        raise argparse.ArgumentTypeError("shard is K/N with 0 <= K < N")
    return int(match.group(1)), int(match.group(2))


def candidate_pages_from(pages):
    return [page for page, body in sorted(pages.items()) if is_candidate(body)]


def write(args):
    if _inside_git_tree(args.out):
        _fail("the published vault holds manual text: write it outside every repository")
    manifest = _manifest(args.vault)
    documents = _documents_dir(args.vault, manifest)
    descriptions = {}
    if not args.without_descriptions:
        for record in _records(args.work):
            if record.get("status") == "ok" and record.get("drawing"):
                descriptions.setdefault(record["file"], {})[record["page"]] = (record["description"], record["keywords"])
    if os.path.exists(args.out):
        shutil.rmtree(args.out)
    shutil.copytree(args.vault, args.out, symlinks=True,
                    ignore=shutil.ignore_patterns("*.pdf", "*.PDF", "manifest*.json"))
    out_documents = _documents_dir(args.out, manifest)
    os.makedirs(out_documents, exist_ok=True)
    text_names = {}
    described = 0
    for document in manifest.get("documents", []):
        name = document.get("file", "")
        if not name.lower().endswith(".pdf"):
            continue
        text_path = os.path.join(args.work, "text", _text_name(name))
        if not os.path.exists(text_path):
            _fail(f"no extracted text for document {name}: run describe first")
        with open(text_path) as handle:
            text = handle.read()
        mine = descriptions.get(name, {})
        described += len(mine)
        with open(os.path.join(out_documents, _text_name(name)), "w") as handle:
            handle.write(apply_descriptions(text, mine))
        os.symlink(os.path.abspath(os.path.join(documents, name)), os.path.join(out_documents, name))
        text_names[name] = _text_name(name)
    with open(os.path.join(args.out, "manifest.json"), "w") as handle:
        json.dump(published_manifest(manifest, text_names), handle, indent=2)
    print(f"wrote {len(text_names)} documents, {described} pages described")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    one = commands.add_parser("candidates")
    one.add_argument("text")
    two = commands.add_parser("describe")
    two.add_argument("--vault", required=True)
    two.add_argument("--work", required=True)
    two.add_argument("--backend", choices=["cloud", "mlx"], default="cloud",
                     help="cloud (the default; needs --key-file and --send-pages) or mlx (a local model folder)")
    two.add_argument("--key-file")
    two.add_argument("--model", required=True)
    two.add_argument("--max-tokens", type=int, default=LOCAL_MAX_TOKENS, help="mlx only: the reply's token cap")
    two.add_argument("--cache-limit-mb", type=int,
                     help="mlx only: cap MLX's buffer cache, as the app does (20); default MLX's own")
    two.add_argument("--long-edge", type=int, default=DEFAULT_LONG_EDGE,
                     help="the rendered page's long edge in pixels; another size renders into pages-<N>")
    two.add_argument("--only", type=parse_only,
                     help="a file of <document file><TAB><page> lines: ask about those candidate pages only")
    two.add_argument("--effort", default="low")
    two.add_argument("--limit", type=int)
    two.add_argument("--send-pages", action="store_true")
    two.add_argument("--shard", type=parse_shard, default=(0, 1),
                     help="K/N: ask for every Nth candidate page only, so N processes can share a vault")
    three = commands.add_parser("write")
    three.add_argument("--vault", required=True)
    three.add_argument("--work", required=True)
    three.add_argument("--out", required=True)
    three.add_argument("--without-descriptions", action="store_true")
    args = parser.parse_args(argv)
    if args.command == "candidates":
        with open(args.text) as handle:
            print(" ".join(str(p) for p in candidate_pages(handle.read())))
    elif args.command == "describe":
        describe(args)
    else:
        write(args)


if __name__ == "__main__":
    main()
