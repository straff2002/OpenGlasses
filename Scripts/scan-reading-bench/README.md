# Scan reading bench (Plan MA P7)

This bench compares the app's two readers for scanned pages, page by page, on a Mac:

- **The line reading**, `VisionScannedPageReader` through `OCRService`. It is the production reader
  today.
- **The layout reading**, `VisionLayoutPageReader`, with the line reading as its fallback.

There is no scanned manual with a known true text to test against. So the bench makes one: it takes
born-digital pages, renders each as the import renders a scan (`PDFPageRasterizer` at
`ScanRenderPolicy`'s 200 dpi), and degrades the render to look like a scan. The page's own PDFKit
text layer is the reference. Both readers are compiled from the app's sources, unchanged.

Use it on manuals you hold a copy of. It prints counts and rates only. It never prints a word of a
page, a title or a file path.

```
SCAN_READING_BENCH_WORKDIR=/path/outside/the/repo \
Scripts/scan-reading-bench/run.sh /path/to/manuals-folder [/path/to/another.pdf …]
```

- `SCAN_READING_BENCH_WORKDIR` (required) must be outside every git working tree. The bench writes
  one rows file there (`rows-<date>-<time>.jsonl`). Each row holds the numbers of one reading: the
  manual's place in the run, the sample's place in its manual (never the page number), the
  degradation, the reader, and the scores. Delete the folder when you're done.
- `SCAN_READING_BENCH_PAGES` (default 6) is the most pages sampled per manual.
  `SCAN_READING_BENCH_SEED` (default 7) fixes the sample. A page is eligible when its text layer has
  at least `SCAN_READING_BENCH_MIN_WORDS` words (default 40).
- `SCAN_READING_BENCH_DEGRADATIONS` picks degradations from the list below (default all).
- `SCAN_READING_BENCH_ROWS=<rows file>` prints the report again from an earlier run without reading
  anything.
- `SCAN_READING_BENCH_BUILD_DIR` sets where it compiles. It must be outside the repository.
- `SCAN_READING_BENCH_LABEL` names the run. Choose a name that is not a manual's title.

## Degradations

Each one is applied to the 200 dpi render, except `dpi150`, which is a render at the policy's
reduced resolution (the import's choice when the phone is hot):

- `clean`: the render as it is.
- `blur1`, `blur2`, `blur3`, `blur5`: a Gaussian blur of sigma 1, 2, 3 or 5 pixels.
- `jpeg30`: JPEG at quality 0.3, decoded again.
- `noise`: additive grey noise, sigma 24 of 255, seeded.
- `rotate`: a 1.5° rotation on white.
- `dpi150`: the reduced resolution.

## What it reports

Scoring uses `WordsFoundAdded`, the app's own counter, against the text layer:

- **Found** is the share of the reference's words that the reading got.
- **Added** is the share of the reading's words that are not on the page.

The report shows, per reader and per degradation:

- found and added, as a mean and a median;
- the share of pages under the import's 0.5 confidence floor;
- how often the layout reading fell back to the line reading;
- paired by page against the line reading: the share of pages where the reader is worse by more
  than 0.02 on found, on added, or on either, and the mean difference with a 95% paired bootstrap
  interval over pages;
- page-confidence deciles;
- for the layout readers, `RegionReadingMeasure`'s regions per page, empty, and under the layout
  floor (0.45 since the switch; 0.5 in the 2026-12-19 run);
- pages with a heading by line height, and pages whose text the heading policy changes.

Headings do not change found or added. A `## ` line's marker is punctuation, which the counter
drops. So the bench counts where the headings fall, and `retrieval-eval` measures what they do.

**The floor (`[FLOOR]`).** The line reading's 0.5 floor is what the import uses today. The bench
works out a floor for each layout reader that does the same job, in two steps:

1. It finds the words-found level that the line floor separates best: the level where flagging the
   pages under 0.5 has the highest Youden's J (true-positive rate minus false-positive rate), over
   every degraded page the line reading read.
2. It finds the layout confidence that best separates that reader's pages at the same level, by the
   same J.

It also prints the floor that would flag the same share of page readings as the line floor does,
and, for a few candidate floors, the share flagged overall and on clean pages.

**Variants (`LayoutVariants.swift`).** The three changes the 2026-12-19 run measured as candidates
are the app's since the switch, so `layout` is the app's reader with them and the variants call the
app's mapping directly. The 2026-12-19 numbers for the reader as built are in Plan MA P7.

- `layout-mapfix`: the app's reading at Vision's default smallest text (1/32 of the image height).
- `layout-h0` and `layout-h005`: the app's reading with the smallest text set to 0 or 0.005 of the
  image height; `layout-h005` reads as `layout` and is a check on it.
- `container-h005`: the whole transcript of that reading, which is the most any mapping could write.
- `layout-drop03`: the app's layout with regions under 0.3 confidence left out, as `OCRService`
  leaves out lines under 0.3.
- `[PROTO]`: a per-page fallback to the line reading under a confidence threshold. It is simulated
  from readings already made, and it shows the share of pages that would be read twice.

## When Vision stops answering

On a busy Mac, Vision's requests sometimes all fail for a while, apparently when another process
holds the Neural Engine. Once this starts, it continues until the process exits. A page that failed
is not a page read badly, so the bench never scores one:

- When the document reading throws twice, two seconds apart, the bench writes nothing for that
  variant and exits with code 75.
- `run.sh` then starts it again with `SCAN_READING_BENCH_RESUME=1`. The new process carries on the
  newest rows file and skips every page variant already read.
- A new process pays Vision's warm-up again, which can take a minute.

## Keeping it compiling

The reader sources import UIKit for two names: `UIImage` and `PDFPage.thumbnail(…).cgImage`.
`UIKitShim.swift` is compiled first as a module named UIKit over AppKit, so those files build
unchanged with a plain macOS `swiftc`. `Stubs.swift` makes logging a no-op.
`Scripts/check-eval-harnesses.sh` builds the bench in CI. `retrieval-eval`'s scan reader
(`RETRIEVAL_EVAL_SCAN`) uses the same shim and stubs.

## What never goes in the repository

Manuals, rendered pages, rows files and anything read from a page. Only the aggregate numbers go
into a plan, and only for manuals named generically ("five private HVAC vaults").
