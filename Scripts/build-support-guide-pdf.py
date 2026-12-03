#!/usr/bin/env python3
"""Prints docs/support-reports-guide.md as docs/support-reports-guide.pdf, or another guide in docs/.

The Markdown is the source. After changing it, run this, read every page of the PDF and commit both:

    python3 Scripts/build-support-guide-pdf.py
    python3 Scripts/build-support-guide-pdf.py docs/supplier-stock-guide.md

It needs Google Chrome or Chromium, and nothing else. The PDF's keywords hold the SHA-256 of the
Markdown it was printed from. Scripts/check-pages-site.py fails when the two disagree, so the PDF
can't quietly fall behind the guide.

It only knows the Markdown the guide uses, and stops at anything else rather than print it wrongly.
"""

import hashlib
import html
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SOURCE = REPO / "docs" / "support-reports-guide.md"
if len(sys.argv) > 1:
    SOURCE = (Path.cwd() / sys.argv[1]).resolve()
    if SOURCE.parent != REPO / "docs" or SOURCE.suffix != ".md":
        sys.exit("build-support-guide-pdf: give a guide in docs/, such as docs/supplier-stock-guide.md")
PDF = SOURCE.with_suffix(".pdf")

CHROME_CANDIDATES = (
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    "google-chrome", "google-chrome-stable", "chromium", "chromium-browser",
)

CSS = """
@page { size: A4; margin: 18mm; }
body { margin: 0; color: #1d1d1f; font: 10pt/1.5 "DejaVu Sans", Verdana, sans-serif; }
h1, h2 { color: #0b3a5b; break-after: avoid; }
h1 { margin: 0 0 12pt; font-size: 20pt; line-height: 1.2; }
h2 { margin: 20pt 0 10pt; padding-bottom: 5pt; border-bottom: 0.75pt solid #0b3a5b; font-size: 14.5pt; line-height: 1.25; }
h1 + p { color: #555555; }
p, ul, ol { margin: 0 0 9pt; orphans: 2; widows: 2; }
ul, ol { padding-left: 25pt; }
li { margin-bottom: 1.5pt; break-inside: avoid; }
table { width: 100%; margin: 0 0 10pt; border-collapse: collapse; font-size: 9pt; line-height: 1.4; }
th, td { padding: 4pt 5pt; border: 0.75pt solid #c9d3dc; text-align: left; vertical-align: top; }
th { background: #e8eff5; }
td:first-child { width: 32%; }
p:has(+ ul), p:has(+ ol) { break-after: avoid; }
tr, blockquote, pre { break-inside: avoid; }
blockquote { margin: 0 0 10pt; padding: 5pt 8pt; border-left: 2.25pt solid #d08a00; background: #fff7e6; }
code { font: 8.5pt "DejaVu Sans Mono", Menlo, monospace; background: #f2f4f6; padding: 0 2pt; border-radius: 2pt; }
pre { margin: 0 0 10pt; padding: 7pt; border: 0.75pt solid #dde3e8; border-radius: 3pt; background: #f2f4f6;
      font: 8pt/1.4 "DejaVu Sans Mono", Menlo, monospace; white-space: pre-wrap; }
"""


def stop(message):
    sys.exit(f"build-support-guide-pdf: {message}")


def inline(text):
    """**bold**, *italic* and `code`. Anything else that looks like Markdown stops the build."""
    codes = []
    def keep(match):
        codes.append(f"<code>{html.escape(match[1], quote=False)}</code>")
        return f"\x00{len(codes) - 1}\x00"
    text = re.sub(r"`([^`]+)`", keep, text)
    out = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", html.escape(text, quote=False))
    out = re.sub(r"\*(.+?)\*", r"<em>\1</em>", out)
    if re.search(r"[*`_]|\]\(|!\[", out):
        stop(f"doesn't know this Markdown: {text}")
    return re.sub("\x00(\\d+)\x00", lambda match: codes[int(match[1])], out)


def blocks(markdown):
    """The guide's blocks as HTML. A block ends at a blank line, except inside a fence."""
    out, lines, at = [], markdown.split("\n"), 0

    def take(matches):
        nonlocal at
        taken = []
        while at < len(lines) and matches(lines[at]):
            taken.append(lines[at])
            at += 1
        return taken

    def items(tag, marker):
        rows = [re.sub(marker, "", line) for line in take(lambda line: re.match(marker, line))]
        out.append(f"<{tag}>" + "".join(f"<li>{inline(row)}</li>" for row in rows) + f"</{tag}>")

    while at < len(lines):
        line = lines[at]
        if not line.strip():
            at += 1
        elif line.startswith("```"):
            at += 1
            code = take(lambda line: not line.startswith("```"))
            if at == len(lines):
                stop("a code block isn't closed")
            at += 1
            out.append("<pre>" + html.escape("\n".join(code), quote=False) + "</pre>")
        elif heading := re.match(r"(#{1,2}) (.+)", line):
            at += 1
            level = len(heading[1])
            out.append(f"<h{level}>{inline(heading[2])}</h{level}>")
        elif line.startswith("- "):
            items("ul", r"- ")
        elif re.match(r"\d+\. ", line):
            items("ol", r"\d+\. ")
        elif line.startswith("> "):
            out.append("<blockquote>" + inline(" ".join(row[2:] for row in take(lambda line: line.startswith("> "))))
                       + "</blockquote>")
        elif line.startswith("|"):
            rows = [[cell.strip() for cell in row.strip("|").split("|")] for row in take(lambda line: line.startswith("|"))]
            if len(rows) < 3 or not all(re.fullmatch(r"-+", cell) for cell in rows[1]) \
                    or any(len(row) != len(rows[0]) for row in rows):
                stop(f"doesn't know this table: {line}")
            cells = lambda tag, row: "<tr>" + "".join(f"<{tag}>{inline(cell)}</{tag}>" for cell in row) + "</tr>"
            out.append("<table><thead>" + cells("th", rows[0]) + "</thead><tbody>"
                       + "".join(cells("td", row) for row in rows[2:]) + "</tbody></table>")
        elif re.match(r"\s|[#<+=]|-{2}|\*\s", line):
            stop(f"doesn't know this Markdown: {line}")
        else:
            # Anything that starts another kind of block must come after a blank line.
            at += 1
            if at < len(lines) and lines[at].strip():
                stop(f"expected a blank line after: {line}")
            out.append(f"<p>{inline(line)}</p>")
    return "\n".join(out)


def print_page(document):
    chrome = next((c for c in CHROME_CANDIDATES if os.path.isfile(c) or shutil.which(c)), None)
    if chrome is None:
        stop("needs Google Chrome or Chromium installed")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "guide.html"
        source.write_text(document, encoding="utf-8")
        printed = Path(scratch) / "guide.pdf"
        # Its own profile, so it neither needs nor disturbs a Chrome that's already open, and no
        # network. Some Chrome builds write the file and never exit, so a timeout with the file in
        # place counts as done.
        command = [chrome, "--headless", "--disable-gpu", "--no-first-run", "--no-pdf-header-footer",
                   "--disable-background-networking", "--host-resolver-rules=MAP * ~NOTFOUND",
                   "--user-agent=Chromium", f"--user-data-dir={Path(scratch) / 'profile'}",
                   f"--print-to-pdf={printed}", source.as_uri()]
        try:
            subprocess.run(command, timeout=60, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            pass
        if not printed.is_file() or printed.stat().st_size == 0:
            stop("Chrome didn't make a PDF")
        return printed.read_bytes()


def with_details(pdf, details):
    """Adds to the PDF's document information, as an update after its end (PDF 32000-1, 7.5.6)."""
    tail = pdf[pdf.rindex(b"trailer"):]
    size, root, number = (re.search(pattern, tail) for pattern in
                          (rb"/Size (\d+)", rb"/Root (\d+ 0 R)", rb"/Info (\d+) 0 R"))
    start = re.search(rb"startxref\s+(\d+)\s+%%EOF\s*$", tail)
    information = number and re.search(rb"(?:^|\n)" + number[1] + rb" 0 obj\s*<<(.*?)>>\s*endobj", pdf, re.S)
    if not (size and root and start and information):
        stop("Chrome's PDF isn't laid out as expected")
    added = "".join(f"\n/{key} ({value})" for key, value in details.items()).encode("ascii")
    out = pdf if pdf.endswith(b"\n") else pdf + b"\n"
    offset = len(out)
    out += number[1] + b" 0 obj\n<<" + information[1] + added + b">>\nendobj\n"
    table = len(out)
    out += b"xref\n" + number[1] + b" 1\n%010d 00000 n \n" % offset
    out += b"trailer\n<</Size " + size[1] + b"\n/Root " + root[1] + b"\n/Info " + number[1] + b" 0 R\n/Prev "
    out += start[1] + b">>\nstartxref\n%d\n%%%%EOF\n" % table
    return out


def main():
    raw = SOURCE.read_bytes()
    markdown = raw.decode("utf-8")
    if not markdown.startswith("# "):
        stop("the guide must start with its title")
    title = markdown.split("\n", 1)[0][2:]
    pdf = print_page(f"""<!DOCTYPE html>
<html lang="en-NZ">
<head><meta charset="utf-8"><title>{html.escape(title)}</title><style>{CSS}</style></head>
<body>
{blocks(markdown)}
</body>
</html>
""")
    digest = hashlib.sha256(raw).hexdigest()
    PDF.write_bytes(with_details(pdf, {"Author": "Avenkin", "Keywords": f"source-sha256: {digest}"}))
    print(f"build-support-guide-pdf: wrote {PDF.relative_to(REPO)}. Read every page before committing it.")


if __name__ == "__main__":
    main()
