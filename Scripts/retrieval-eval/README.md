# Local retrieval eval

Two measurements are read for every change to manual retrieval:

- **The Lennox calibration set.** The labelled questions in `RetrievalGateCalibrationTests`, over
  the example vault's two manuals. The test runs in the simulator when the manuals are in
  `examples/vaults/lennox-slp99/documents/` and skips otherwise.
- **Your own documents against your own answer key.** This might be a code book with the rule
  numbers your study material gives as answers, or a manual with the pages that answer your
  questions. You run it locally. It is never committed and never shared.

Each one runs on both embedding models. The simulator test measures the simulator's word-average
model (`nl-word`). The Mac runner in this folder measures the device's model (`nl-sentence`, or the
contextual model when asked). Both use the app's own `DocumentStore`, `DocumentChunker` and
`VaultRetriever`, and score with the same core (`OpenGlassesTests/RetrievalEval/RetrievalEvalCore.swift`).

## What a run prints

Counts only, never a question, a passage or a document title:

```
[EVAL] my code book embedder=nl-sentence.en scored=72 hit@1 11 (0.15) hit@4 30 (0.42)
[EVAL]   misses 42: recall (not in the top 30) 14 (33%) · ranking (in the top 30) 20 (48%) · …
[EVAL]   overlays: multi-rule or calculation 17 (11 missed) · answer in doubt 27 (14 missed)
[EVAL]   95% intervals over 72 questions (bootstrap, 2000 resamples): hit@1 0.15 [0.07, 0.24] · hit@4 0.42 [0.31, 0.53] · MRR 0.25 [0.18, 0.33]
[EVAL]   outcomes: 72 questions in the work folder as outcomes-20261115-101500.jsonl
```

Hit@1 and hit@4 count the questions where the first passage, or any of the four the model is handed,
holds the answer. A passage holds the answer when it prints an expected rule or table number, or
when it comes from an expected page. Misses are put in the first class that fits:

1. **Expected label not printed in these documents.** The answer key cites a number that these
   documents never print as a heading. It may come from another edition, or the key may be wrong.
2. **Chunk boundary.** The rule's continuation is in the top four without its number.
3. **Duplicates across documents.** Near-identical passages take the slots, and removing them
   would hit.
4. **Ranking.** The expected passage is in the top 30 candidates but is outranked.
5. **Recall.** The expected passage is not in the top 30 at all.

The overlays count questions flagged `multi` (several rules or a calculation, where a one-passage
test is the wrong test) and `doubt` (the expected answer itself is uncertain).

MRR is the mean reciprocal rank of the first passage that holds the answer. Ranks 1–4 are the four
passages the model is handed, so a hit@1 question scores 1 and a hit@4 question at least 0.25. A
question those four miss takes its rank from the 30 ungated candidates the miss classes read, never
better than 5, and scores 0 when the answer is not in those 30.

## Is a change real? Intervals and comparing two runs

An answer key of 40–70 questions moves hit@k by 1.5–2.5 points per question, so a +0.02 change can
be one question's luck. Every run therefore prints a **95% interval** for hit@1, hit@4 and MRR: the
percentile bootstrap over questions (2,000 resamples of the scored questions, drawn with
replacement, with a fixed seed so a run is reproducible). Read it as the range the rate would land
in on another key of the same size, written from the same kind of questions. Two runs whose
intervals overlap may or may not differ; the separate intervals can't settle it.

The paired comparison can. Each run writes one line per scored question to its work folder,
`outcomes-<date>-<time>.jsonl`: the question's place in the key, the first 16 hex digits of the
SHA-256 of its text (never the text), its hit@1, hit@4 and reciprocal rank. To compare a change
with what came before:

1. Run A (before the change). Keep the outcomes file it names; copy it somewhere outside the
   repository if you will delete the work folder.
2. Make the change and run B with `RETRIEVAL_EVAL_BASELINE=/path/to/A's/outcomes-….jsonl`.

B pairs its questions with A's by hash (so reordering or adding questions to the key is fine) and
prints the difference B − A, with a paired bootstrap interval and a verdict:

```
[EVAL]   vs baseline: paired 70 of 72 (unmatched: 2 here, 0 in the baseline)
[EVAL]   vs baseline, change 95% paired interval: hit@1 +0.03 [-0.03, +0.08] within noise · hit@4 +0.07 [+0.01, +0.13] better · MRR +0.04 [+0.00, +0.08] within noise
```

`better` and `worse` mean the interval excludes 0; `within noise` means it does not. When fewer
than 80% of the questions are in both runs, the key changed too much and the runs are not compared.
A question whose text was edited counts as a new question.

**The rule of thumb: a change whose paired interval includes 0 has not been shown to help.** Say so
in the plan or pull request, rather than reporting the point estimate as a gain. The intervals say
nothing about questions the key doesn't hold, so a narrow key still measures only what it asks.

## The answer key

The answer key is a JSON-lines file, one question per line. Lines starting with `//` are comments.

```
{"q": "what does a sink socket need", "rules": ["99-200"]}
{"q": "which lamp may be used outdoors", "tables": ["Table 99"], "multi": false}
{"q": "how do I test the flame sensor", "pages": {"SLP99UHVK Service Manual": [34]}}
{"q": "what is the torque for the blower wheel set screw", "outOfScope": true}
```

- `rules` / `tables`: what a passage must print. Write rule numbers as printed, without subrules
  ("99-200", not "99-200(2)").
- `pages`: the document title as it appears in the vault manifest, mapped to the pages that answer.
- `outOfScope`: the documents don't answer the question, so the gate should refuse it.
- `falsePremise`: the question rests on something the documents contradict; `pages` are the ones
  that correct it. Counted apart by the CI gate.
- `multi`, `doubt`, `note`: optional.
- `asksOlder`: the question asks for an older edition by name, so it is left out of the superseded
  count (see `RETRIEVAL_EVAL_SUPERSEDED`).

Write questions the way a technician would ask them, not the way the book phrases its headings. If
your material is a workbook or an exam with worked answers, the questions and the cited rules make
the key. Keep the file outside the repository and delete it when you're done if the material is
licensed to you alone.

The Lennox set is already written for you in this form:
`examples/vaults/lennox-slp99/eval/calibration.jsonl`. `RetrievalGateCalibrationTests` keeps it
identical to the test's own lists.

## Running it

**On a Mac (the device's embedding model):**

```
RETRIEVAL_EVAL_VAULT=/path/to/vault \
RETRIEVAL_EVAL_ANSWER_KEY=/path/to/answers.jsonl \
RETRIEVAL_EVAL_WORKDIR=/path/outside/the/repo/eval-store \
RETRIEVAL_EVAL_LABEL="my code book" \
Scripts/retrieval-eval/run.sh
```

- `RETRIEVAL_EVAL_VAULT` is a vault folder: `manifest.json` plus its documents. A PDF is indexed
  as the phone indexes it: its text extracted once with `Scripts/extract-manual-text.swift` into the
  work folder, and its tables read with the app's own `PDFTableReader` (a `.md` document gets the
  tables of the PDF its manifest entry names as `source`). To measure one edition of a book loaded on its own, write a
  manifest that lists only that edition.
- `RETRIEVAL_EVAL_WORKDIR` holds the index between runs, so a long book is embedded once, and each
  run's outcomes file. Delete it when you're done. When it is inside a git working tree, the
  outcomes file is not written.
- `RETRIEVAL_EVAL_BASELINE` names an earlier run's outcomes file to compare this run with (see
  "Is a change real?" above).
- `RETRIEVAL_EVAL_EMBEDDER=contextual` measures the contextual model instead of the sentence model;
  `hash` is the CI gate's model-free embedder (see "The CI gate").
- `RETRIEVAL_EVAL_GATE="<min shared terms>,<shared fraction>"` (or `floor`) measures a candidate
  evidence gate instead of the shipped one, to calibrate a gate against both sets. The output line
  names the gate.
- `RETRIEVAL_EVAL_FULL_MATCH="<floor>[,<fewest question terms>]"` sets the lower similarity floor a
  passage clears when it shares every content term of a question of at least that many terms (2
  when not given), over whatever the gate above is; `off` switches it off. The sentence model ships
  0.10 for two terms or more, measured this way.

- `RETRIEVAL_EVAL_RECOGNISE=grid` (or `words`) reads the tables a PDF prints as pictures too, as
  an import on the phone does (Plan JN P1); `off`, the default, reads the text layer only. Give it
  its own `RETRIEVAL_EVAL_WORKDIR`.
- `RETRIEVAL_EVAL_SCAN=line`, `layout` or `layout-headings` (Plan MA P7) indexes every PDF as the
  app's scanned import would read it if it had no text layer. The text layer is ignored, so no table
  is read from it either. Each page is rendered as the import renders a scan (`PDFPageRasterizer` at
  `ScanRenderPolicy`'s 200 dpi). It is then read by the app's own reader, compiled unchanged into a
  second binary, `retrieval-eval-scan`:
  - `line`: the line reading, `VisionScannedPageReader` through `OCRService`, the production reader
    until 2026-12-19 and the layout reading's fallback since.
  - `layout`: `VisionLayoutPageReader` with headings off, the production reader since 2026-12-19
    (with the three changes Plan MA P7 measured). The line reading is its fallback.
  - `layout-headings`: the same reading with `LayoutHeadingPolicy(writesHeadings: true)`.
  - `layout-candidate` and `layout-candidate-headings`: the app's layout reading with the smallest
    text the document reading reads set to `RETRIEVAL_EVAL_SCAN_MIN_TEXT` (a share of the image
    height, default 0.005, which reads as `layout`), through the scan bench's
    `Scripts/scan-reading-bench/LayoutVariants.swift`. The 2026-12-19 `layout` runs were the reader
    as built, before the changes; those numbers are in Plan MA P7.

  Each page's text is trimmed as `VaultDocumentExtractor` trims a recognised page. It is written in
  the page structure `extract-manual-text.swift` writes ("Page N" before each page, "(no text on
  this page)" for an empty one), so the chunker sees a scanned run and a text-layer run alike.

  The layout reading is made once per page and written both ways. `RETRIEVAL_EVAL_SCAN_CACHE=<folder>`
  (the work folder unless given, outside every git working tree) keeps the texts, so a `layout` run
  and a `layout-headings` run share it. Give each mode its own `RETRIEVAL_EVAL_WORKDIR`, and pair
  them with `RETRIEVAL_EVAL_BASELINE`.

  Vision can stop answering in a long-running process: every request then fails until the process
  exits. The scan reader keeps a checkpoint and exits when it detects this, and the runner starts it
  again, so a failed page is never indexed as empty. The restarts are printed on stderr.

  `RETRIEVAL_EVAL_SCAN_PAGES=<n>` reads only each document's first n pages and writes the rest
  empty, for a vault too large to read whole; say so when you report the result. A scanned run is
  not measured with `RETRIEVAL_EVAL_RECOGNISE`. `off`, the default, is the text layer.
  `Scripts/scan-reading-bench` measures the same two readers page by page against the text layer.
- `RETRIEVAL_EVAL_TABLE_ROWS` says which routes search a table's row passages: `1` every route (as
  shipped), `0` none (as before tables), `token` the exact-token and table routes only, `table` the
  table route only. One index serves all four. A line counts the questions that name a table.
- `RETRIEVAL_EVAL_CHUNKER=spaces` or `linebreaks` indexes with an earlier chunking behaviour, to
  measure a chunking change against (in the simulator, `TEST_RUNNER_RETRIEVAL_EVAL_CHUNKER`). Give
  each variant its own `RETRIEVAL_EVAL_WORKDIR`: an index is built once and reused.
- Hit@1 and hit@4 are read off four passages, so they compare across rounds. An "as sent" line
  follows: the passages the app actually sends (six when the best passage is from a
  clause-numbered document, four otherwise), with the share of questions answered somewhere in
  them, how many passages and characters went, and the refusals on that path.
  `RETRIEVAL_EVAL_PASSAGES=4` leaves the line out.

- **Language groups (Plan JY P3).** Each document is indexed and searched with its own script's model
  (`RETRIEVAL_EVAL_EMBEDDER=contextual` picks Cyrillic, Arabic, Urdu or CJK as the app does), and a
  `documents:` line names each document's detected script, language and term rule. Candidate values for
  a group (`latinLight`, `latinHeavy`, `cyrillic`, `arabic`, `urdu`, `cjk`; never English):
  `RETRIEVAL_EVAL_PREFIX` (letters a prefix stem keeps), `RETRIEVAL_EVAL_MINLEN`, `RETRIEVAL_EVAL_ENDINGS`
  (`1`/`0`: strip one ending), `RETRIEVAL_EVAL_FOLD=1` (Cyrillic ё/ї/ґ), `RETRIEVAL_EVAL_CJK`
  (`kana`, `kopart`, joined with `+`, `none`, or `words` for `NLTokenizer` words),
  `RETRIEVAL_EVAL_GATE_GROUP="cjk=3,0.6;arabic=3,0.5"` and `RETRIEVAL_EVAL_PENDING="0.15"` or
  `"cyrillic=0.3"`. Each takes one value for every group or `group=value,…`. They are read by
  `Tuning.swift` under `-D RETRIEVAL_EVAL`, which only `run.sh` defines, so the app never sees them.
  `RETRIEVAL_EVAL_VECTORS=pending` measures documents in other scripts as searched while their model
  is missing (the index keeps its vectors; no script model answers). `RETRIEVAL_EVAL_DETAIL=1` prints
  each question's line number with the pages it expects and the pages it got — numbers only.

- **Structure in other languages (Plan JY P4).** `RETRIEVAL_EVAL_CHUNK_SCALE` scales a document's
  chunk targets by its language or group (`"zh-Hans=0.8,ja=1.3"`, `"cjk=0.6"`, `cyrillic`, `arabic`,
  or `latin` for every other script, English included: `"latin=2"` is 1,400 characters, Plan NY P1);
  give each value its own `RETRIEVAL_EVAL_WORKDIR`, since it changes the index. `RETRIEVAL_EVAL_P4_OFF`
  switches a P4 rule off to measure it (`captions`, `split`, `clauses`, joined with `,`);
  the extraction-side rules (fake bold, caption words and caseless headings in
  `extract-manual-text.swift`) are measured with a copy of the extractor named by
  `RETRIEVAL_EVAL_EXTRACTOR`. `RETRIEVAL_EVAL_PROSE_PASSAGES` sets the prose passage budget the "as
  sent" line uses (4 as shipped).
  `RETRIEVAL_EVAL_NEIGHBOURS=1` (Plan NY P1) also sends, beside each prose manual passage of an
  answered turn, the chunks either side of it from its own document and section, and
  `RETRIEVAL_EVAL_NEIGHBOUR_BUDGET=<characters>` caps the turn's total; both change only the "as
  sent" line.
  `RETRIEVAL_EVAL_MODELS=<models.md>` (Plan NY) is the vault's models file: a question with a
  `"unit"` is then searched the way a job on that unit searches (`RetrievalEval.scope`).
  `RETRIEVAL_EVAL_MODELS_CHECK=1` prints what the app reads from that file and whether every unit
  is found, then stops before indexing. `RETRIEVAL_EVAL_SPARE_UNNUMBERED=1` measures
  `Config.manualSpareUnnumbered`. With a unit, `RETRIEVAL_EVAL_DETAIL=1` prefixes each page with
  its manual's standing: `A` assigned to the unit, `U` no document number, `O` another unit's.

- **Remaining defects (Plan JY P5a).** `RETRIEVAL_EVAL_P5` switches on a measured candidate:
  `majority` (every language's chunks cite the page that holds most of them; `nomajority` none's),
  `split` (a chunk never crosses a page break), joined with `,`; `RETRIEVAL_EVAL_MAJORITY="0.67"`
  asks the page for that share of the chunk. `RETRIEVAL_EVAL_RELOCATE=1` re-chunks each indexed document and, where its text chunks as
  stored, rewrites only its pages, sections and figures (the app's location migration), so a change
  that moves only citations or sections is measured on the same index and vectors; the summary
  counts the documents whose text no longer chunks the same.

- **Ranking features (Plan KN P1).** `RETRIEVAL_EVAL_FEATURES=/path/outside/the/repo/features.jsonl`
  writes one JSON line for every candidate of every scored and out-of-scope question: the ungated
  retriever's candidates read 30 deep, the ones the miss classes read, in today's order. The run
  refuses a path inside this repository or any other git working tree, and the file's folder must
  exist. `RETRIEVAL_EVAL_FAMILY=<number>` stamps each line with a manual family's number (0 when
  not set). A line holds:
  - `q`, the question's line number among the key's questions (from 1), never its text;
  - `rank`, the candidate's place in today's order (from 0);
  - `label`, 1 when the passage holds the answer and 0 when it doesn't, `null` for an out-of-scope
    question, and `oos`;
  - `family`, `embedder` (the model id, the line's only string), `schema` (the feature schema's
    version, `RankingFeatures.schemaVersion`);
  - `doc`, the passage's document by its place in the manifest (from 1), and `chunk`, its chunk
    number; never the document's id or title;
  - the features, `RankingFeatures` in `VaultRetriever.swift`: the similarity's place among the
    question's candidates and its gap to the best, the BM25F or shared-term value the sort compared
    (`lexical`, `lexicalWeighed`), the shared-term count and share, whether the heading holds a
    question term, the matched codes and models, the model penalty, the passage kind (0 prose, 1
    table row, 2 diagram), recognised from a scan, manual or team learning (`isReference`), vector
    pending, assigned to the unit, table and clause match, the ranking group, the length in
    characters, and one flag per route that found it (`byMeaning`, `byToken`, `byClause`,
    `byTable`, `byWords`) with their count.

  The summary line counts the lines and the ones holding the answer. Like the index, the file is
  per-question results: keep it out of every repository and delete it when you're done.

  Every line also carries `evidence`: whether the exporting retriever's gate keeps the passage.
  `RETRIEVAL_EVAL_FEATURES_FROM=shipped` (Plan KN P2) exports the shipped request instead of the
  30-deep ungated one: the shipped gate, asked for 4, and every candidate that request gathers.
  Each route searches twice the request's limit, so the candidates of a 30-deep request are not the
  ones the app ranks. Read from the shipped request, the first four lines with `evidence` in today's
  order are the four passages `hit@4` scores, and a question with none is refused. Any other order
  can then be measured against the same gate.

- **Fitting an order (Plan KN P2).** `fit-order.py` reads shipped-request feature files, one per
  answer key, each given with its manual type (`service`, `owner`, `code`, `software`). It measures
  three orders against today's rules: logistic regression on pairs, a network with one hidden layer
  of 16, and weights written from the feature descriptions alone. Each is held out one family and
  then one manual type at a time, and checked against the plan's bar. Numpy only, and it prints
  counts only. Two keys over one vault share a family number, so they are held out together.

  ```
  Scripts/retrieval-eval/fit-order.py --self-test
  Scripts/retrieval-eval/fit-order.py [--across] sentence-furnace.jsonl:service sentence-code.jsonl:code …
  ```

  `--across` lets the score cross the ranking groups. Without it, the groups, a named table's rows
  before its page, and the clause tier's order stay as shipped. Give one embedder's files per run.

- **Superseded editions (Plan NY P0).** `RETRIEVAL_EVAL_SUPERSEDED="1"` (or `"1,3"`) names the
  documents a newer copy has replaced, by their place in the manifest (from 1). That is what you
  know about the documents, not what the app recognises: load the two copies however the case you
  are measuring has them (titles with or without a year, the manifest's `edition` set or not). A
  line then counts, over the questions that do not ask for an older edition, the passages sent and
  how many came from a superseded document:

  ```
  [EVAL]   superseded editions, unasked: 0 of 268 passages sent (0.00) · 0 of 52 questions
  ```

  The target is zero. A question that does ask for the older edition ("in the 2021 code", "what
  changed") carries `"asksOlder": true` in the key and is left out of the count. Out-of-scope
  questions are counted: an answered one can carry an old passage too.
- **Printed revisions (Plan NY P4).** `RETRIEVAL_EVAL_REVISIONS=1` picks which copy answers the
  way the app does with its manual revisions setting on: the manifest's `edition` when set, else
  the revision printed on the document (its footer, else its front page), else the year in its
  title; two copies of the same text are one copy, and a manifest document with `"pinned": true`
  answers for its work whatever is newer. Without it the runner keeps the title-year rule. The run
  prints one `revision:` line per document (the revision read, and whether it answers, is older, a
  duplicate or alone) before the results. Measure it beside `RETRIEVAL_EVAL_SUPERSEDED`: the
  superseded count is the number it moves.
- **Query variants (Plan NY P2).** `RETRIEVAL_EVAL_VARIANTS=1` retrieves the way the app does
  with its manual search variants setting on: when the question's own words were enough to answer
  but the gate kept fewer passages than were asked for (or fewer than twice that, none carrying a
  code the question named), up to three shorter wordings made from the question (its content
  words, a quoted span, the question without "what is" and the filler before it, each clause) are
  searched by meaning too. What they find joins the candidates; the gate still judges every passage
  on the question's own words. A line counts the questions variants were tried on and the questions
  sent a passage only a variant found, scored and out of scope apart:

  ```
  [EVAL]   query variants: tried on 18 of 72 scored, 3 of 15 out of scope · a variant's passage sent on 7 scored, 1 out of scope
  ```

  An out-of-scope question cannot be turned from refused to answered by a variant (variants are
  tried only on a question already answered), so the out-of-scope refusal count moves only if a
  run differs in something else. Pair the run with one without the variable
  (`RETRIEVAL_EVAL_BASELINE`) to read what the variants changed.
- **Rewrites written beforehand (Plan NY P2).** `RETRIEVAL_EVAL_REWRITES=<file>` names a JSON object
  of question → rewrites. The runner calls no model: the file is made beforehand and kept outside the
  repository. A rewrite is searched only when the question found little, and what it finds is judged
  on the question's own words, as the app treats a rewrite.
- **A rewrite standing in for the question (Plan NY P2).** `RETRIEVAL_EVAL_STANDIN=<file>` names a
  JSON object of question → rewrites, made beforehand like the file above and kept outside the
  repository. A question whose first rewrite passes the app's guard (`ManualQueryRewrite.parse`,
  then `ManualQueryRewrite.standIn`: never for a question naming a clause, table, page or code, and
  never for a rewrite that drops or adds a number) is retrieved with that rewrite in place of the
  question, the search and the gate both, as the app's per-turn passage block does with
  "Reword spoken questions" on. The edition is still read from the question, and scoring is
  unchanged. One line counts how often it happened:

  ```
  [EVAL]   rewrite standing in: stood in on 51 of 72 scored and 12 of 15 out of scope · rejected by the guard on 9 scored, 2 out of scope
  ```

  With `RETRIEVAL_EVAL_MERGE=1` as well, a question whose rewrite stood in is also retrieved as
  asked and the two are merged by rank (`ManualLanguageSearch.merge`), as the app does with its
  merge switch on; the hit@4, refusal and as-sent counts then read the merged outcome.

- **Rerank trial (Plan NY P3).** `RETRIEVAL_EVAL_RERANK_DUMP=/path/outside/the/repo/dump.jsonl`
  writes, per question, the top `RETRIEVAL_EVAL_RERANK_DEPTH` (default 30) candidates after the
  edition filter and model scoping, with their text, so a scorer outside the repository can score
  them. The dump holds manual text: it is refused inside a git tree. `RETRIEVAL_EVAL_RERANK=scores.jsonl`
  (lines `{"h": question hash, "id": candidate id, "s": score}`) then reorders what is sent with
  `RerankOrder.order`: refusals stay refusals (the gate reads the first stage), the named-table,
  clause and spoken-code leaders stay first, another unit's passage stays below the job's, and
  never more passages are sent than the first stage sent. `RETRIEVAL_EVAL_RERANK_BLEND=0..1`
  blends the scores with the first-stage rank instead (1 is the rerank alone). Not with
  `RETRIEVAL_EVAL_MERGE`. One line reports it:

  ```
  [EVAL]   rerank: hit@6 14 of 22 · scores for 22 questions · four changed on 17
  ```

- **Described diagram pages (Plan NY P5).** No variable: the descriptions are in the vault.
  `Scripts/describe-diagram-pages.py` writes a vault whose PDF documents ship as their extracted
  text (`file`) with the PDF as `source`, and with each diagram page's description and keywords
  written into that text as the page opened again. Measure two vaults written by it, one with
  `--without-descriptions` and one with the descriptions, each with its own `RETRIEVAL_EVAL_WORKDIR`,
  and pair them with `RETRIEVAL_EVAL_BASELINE`: the text, tables and index are otherwise the same,
  so the descriptions are the one variable. The step sends page images to a cloud model; see the
  script's header before running it.

Every run prints in-scope refusals beside the hits, because a gate that refuses more out-of-scope
questions usually refuses some in-scope ones too, and both numbers decide a gate.

**In the simulator (the simulator's model, through the session's own retriever):**

```
TEST_RUNNER_RETRIEVAL_EVAL_VAULT=/path/to/vault \
TEST_RUNNER_RETRIEVAL_EVAL_ANSWER_KEY=/path/to/answers.jsonl \
xcodebuild test … -only-testing:OpenGlassesTests/LocalManualEvalTests
```

The vault is imported exactly as a customer's would be, so PDFs work as they do in the app. The
`TEST_RUNNER_` prefix is how xcodebuild passes a variable to the test process. Without the
variables the test skips.

The Lennox calibration's production-path column (each question asked as a turn is, four passages
through the shipped gate) prints with the rest of `RetrievalGateCalibrationTests`.

## The CI gate (Plan NY P7)

```
Scripts/retrieval-eval/ci-gate.sh
```

CI's `eval-harnesses` job runs this after the compile check, on every pull request the unit tests
run on. It is a tripwire for regressions in the app's chunker, retriever, evidence gate and edition
rules, not a measure of retrieval quality.

- **The manual** is `fixtures/ci-gate/documents/`: a service manual for a fictional heat pump water
  heater (the "Tumblewick Hearthpump"), written for this repository. No brand, model or value in it
  is real. It has sections, a sequence of operation, a fault-code list, a controller wiring page
  marked as a drawing, specifications and a numbered service procedure, in two editions: 2025 and
  2023, which differ only in the maximum water temperature. The files are `.txt`, not `.md`, so a
  change to them is not skipped by the workflow's `**.md` path filter.
- **The key** is `fixtures/ci-gate/answers.jsonl`: 42 questions. 32 are scored, of which 5 are
  false-premise (`"falsePremise": true`: the question rests on something the manual contradicts,
  and its pages are the ones that correct it) and 1 asks for the 2023 edition (`asksOlder`). 10 are
  out of scope.
- **The embedder** is `RETRIEVAL_EVAL_EMBEDDER=hash` (`HashEmbedder.swift`, model id `hash-bow.512`):
  a bag of words hashed into 512 signed buckets. A hosted runner has no downloaded model, and
  Apple's sentence model is an operating-system asset whose vectors can move with a runner image
  update, so a floor recorded on it could move without the retriever changing. The hashed vectors
  are plain arithmetic and the same on every Mac. The evidence gate is the sentence model's shipped
  rule (`RetrievalEvidencePolicy.default(for: "nl-sentence.en")`). Its numbers say nothing about how
  well the shipped models retrieve.
- **The floor** is `fixtures/ci-gate/minimums.json`, checked by `RETRIEVAL_EVAL_MINIMUMS`
  (`Minimums.swift`): floors on hit@1, hit@4, out-of-scope refusals and false-premise hit@4, and
  ceilings on in-scope refusals and superseded passages sent (the 2023 manual, `RETRIEVAL_EVAL_SUPERSEDED=2`).
  Each floor is one question below the result it was recorded at. The run exits 1 below a floor,
  and refuses to compare when the embedder or the key's size differs from the file's.
- **Built at -Onone** (`RETRIEVAL_EVAL_OPT`), as the compile check builds it, locally and in CI alike.
- **A change that moves the numbers on purpose** (a better ranking, a stricter gate): run the gate,
  open the misses with `RETRIEVAL_EVAL_DETAIL=1 Scripts/retrieval-eval/ci-gate.sh`, and record the
  new result in `minimums.json` in the same pull request, one question below, saying why in the PR.
  A change to the key needs a new floor too.

## Keeping it compiling

`run.sh` compiles a hand-kept list of app sources, not the app target, so a new type in a listed
file can break it while the app builds. `Scripts/check-eval-harnesses.sh` compiles every harness
under `Scripts/` without running it (CI's `eval-harnesses` job runs it on every pull request); the
fix is usually the file that declares the missing name, added to the list.

`SearchModelRuntime.swift`, the app's downloaded copy of the search-trained model, isn't in the
list: it imports the `Tokenizers` package, which a plain `swiftc` can't link. `Stubs.swift` gives
`Embedder.swift` the names it mentions, with that model never ready. The runner doesn't go through
`Embedder.fieldAssist`, so nothing it measures changes: the sentence model (the default), the
contextual model (`RETRIEVAL_EVAL_EMBEDDER=contextual`) and the search-trained model
(`RETRIEVAL_EVAL_EMBEDDER=eg2[:dim]`, loaded by `SearchModel.swift` with the reference tokenizer)
all still run.

`retrieval-eval-scan` (`ScanExtract.swift`, for `RETRIEVAL_EVAL_SCAN`) is compiled separately. The
app's scanned-page readers import UIKit, and a plain macOS `swiftc` has no UIKit, so the build uses
`Scripts/scan-reading-bench/UIKitShim.swift`: a module of that name over AppKit. The runner's own
sources must not see that module, because `PDFTableReader` reads fonts under `canImport(UIKit)`.

## What never goes in the repository

Manuals, code books, extracted text, answer keys written from licensed material, index folders and
per-question results (feature files and outcomes files). The runners print only counts so their output is safe to paste into a plan or
a pull request.
