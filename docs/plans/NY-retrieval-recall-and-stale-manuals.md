# Plan NY — Find the right passage more often, and never an old one

**Status:** 🚧 **2026-12-27, owner: "turn on all". Now on by default:** newest copy answers (P4), for
everyone, in every build, with no switch; the model-written rewrite, merged with the words (P2), and the
deterministic variants (P2), both still switches in My Manuals › Experimental; and the symptom question
(P6), which has no switch in the app and has **not** been tried on a phone. Still off: six prose
passages and the spared unnumbered manuals. "Off by default" below is how each was built.
P0 done 2026-12-07 (survey, baseline, the superseded-edition count in the eval; no
behaviour change). P4 built 2026-12-07 behind `Config.manualRevisionsEnabled` (off by default),
measured on the two-edition questions (superseded passages sent 63 of 125 → 0 of 122); on a phone 2026-12-17 it did nothing (61 of 125 either way), because a fresh import read a manual with no page breaks as one page; fixed the same day, and on the phone a fresh import then sent 0 of 122. P2's deterministic variants built 2026-12-08 behind
`Config.manualQueryVariantsEnabled` (off by default) and measured: no change on any key, so not shipped; the model-written rewrite built 2026-12-08 behind
`Config.manualQueryRewriteEnabled` (off by default, cloud models only): standing in for the question it takes spoken hit@4 from 29 to 42 of 60
with out-of-scope refusals 63 → 64 of 107; on a phone the rewrite took 0.8–1.4 s a turn (4 of 4 used), and the 60 spoken questions run on the phone went 18 → 27 hit@4 (contextual) and 28 → 33, or 36 with the rewrite merged with the words and gated on the rewrite (search-trained; out-of-scope refusals held on the Mac), and 37 with six prose passages behind `Config.manualSixProsePassages` (off by default, cloud models with a full context only). P1 measured 2026-12-08: larger chunks and context around a hit both rejected, neither beats two more passages at the same size. The job's unit measured 2026-12-08: as scoped today it gains nothing (hit@4 49 → 49 of 110 on a second set), and with manuals that carry no document number spared it gains a little (51), behind `Config.manualSpareUnnumbered` (off by default). P6 built 2026-12-09 behind `Config.manualSymptomClarify` (off by default): a symptom that names no part, code or model asks one question, or offers the matching procedure, before searching; on a 12-question symptom key passes go 2 → 9 of 12 with the job's unit applied (0 → 8 without), counting a correct clarifying question, and none of the 438 questions in the ten other keys is sent to one; not yet tried on a phone. P7 built 2026-12-09: a retrieval gate in CI over a fictional manual written for the repository (hit@4 23 of 32, out-of-scope refusals 10 of 10, floor one question below; a deliberately broken retriever fails it), and manual lookup counts in the support report. P3 measured 2026-12-09 (no behaviour change, nothing shipped): ranking misses the gate keeps are 9.1% of questions at depth 30 (12.1% at 50) on the ten keys; a small English cross-encoder gains on the ten keys (hit@4 243 → 253, +25 / −15) but loses on the public quality set (49 → 46) and on table rows, and the turn's cloud model, measured on the public set only, gains (49 → 54 small tier, 57 middle tier) at a second call of about 2 s; refusals and the supersession metric unchanged; an office-side rerank or publish-time signals weighed as the route for a stronger model; P5 measured 2026-12-09 (a Mac-side publish step, no app change): diagram pages described by a cloud model at publish time take a 30-question diagram key from hit@4 4 to 20 (+16 / −0) and the public quality set from 49 to 62 (+17 / −4), refusals held, about 1 cent a page. Local vision models measured 2026-12-11 on the same pages, all on the Mac: Qwen3-VL 8B matches the cloud on the diagram key (hit@4 20) and reaches 58 on the public set, at about 41 s a page and a 7.8 GB peak; Gemma 4 E2B, the app's 8 GB-phone model, reaches 12 and 56, at about 7 s a page and a 5.1 GB peak, about 1 GB over the app's budget for those phones; E4B stopped as too big for the target phones. Office model (Qwen3-VL 8B or the company's cloud model) and the review before signing open; describing on a solo user's phone not recommended as it stands. Findings under P0; what P1, P2 and P4 measured or built under each.

This plan is written for an agent that has none of the conversation behind it. It follows a review
of how manual search compares with current practice and recent research on outdated documents; the
findings that matter are stated in each phase.

## Goal

Raise how often manual search puts the right passage in what the model is sent, without giving up
any refusal, and make sure a superseded manual never answers unasked.

Today (Plan IV's figures, search-trained model): code book hit@4 is 243 of 331, and the ungated top
20 holds the answer for 0.68 of questions. Symptom questions reach the top four on 3 of 12.

## Rules for the agent

- Read `CLAUDE.md`, `docs/plans/README.md` and Plan IV (`IV-manual-retrieval-rounds.md`) first.
  Plan IV already measured and rejected fusion, a deeper pool, token max-sim, section titles in the
  embedded text and cross-reference following. Do not repeat them without a new reason.
- **One variable at a time.** Every change is measured with `Scripts/retrieval-eval` on the same
  answer keys, before and after, with the paired comparison. A change that lowers any key or any
  out-of-scope refusal count is not shipped without the owner's decision.
- **Open the output behind every score change.** A gain that cannot be explained by reading the
  passages is treated as a bug.
- The answer keys and manuals are licensed and local. Never commit them, quote them, or put their
  text in a PR, a test or a log. Report aggregates only.
- Work in a worktree, never on the shared `main` checkout. One build at a time: read and add a line
  to the builder queue file before any `xcodebuild`. Pass `SWIFT_EMIT_LOC_STRINGS=NO`.
- One PR per phase. A Release build before each PR. Update this plan's status in the same PR.
- New behaviour ships behind a `Config` flag, off by default, until its phone run is done.
- Everything stays on the phone. No new network egress and no new dependency without asking.
- Stop and ask the owner at each point marked **Decision**.

## Phases

### P0 — Survey and baseline (no behaviour change)

1. Run the eval on every local key with the current build. Record hit@1, hit@4, MRR, the miss
   classes and the refusal counts. This is the baseline for every later phase.
2. Answer these from the code, with file paths, and write the answers into this plan:
   - When a vault or manual is updated or re-imported, are the old copy's chunks and vectors
     removed?
   - Is the same manual in My Manuals and a company or published vault detected as one work?
   - Is a revision letter or date printed on a manual read anywhere at ingest?
   - Does a `Source:` line carry the edition when only one edition is loaded?
   - Is the wearer ever told a manual is old or has a newer copy?
3. Add supersession cases to a local key: at least 20 questions whose answer differs between two
   editions, run with both loaded. Add a metric: the share of sent passages from a superseded
   edition when the turn did not ask for one. The target is zero.

**Done when:** the baseline table and the five answers are in this plan.

#### What P0 found (2026-12-07, `main` @ `e2ccb44d8`)

**Baseline.** `Scripts/retrieval-eval` on a Mac, the ten local keys (331 scored questions, 107
out of scope), the shipped gate for each model, six passages for a clause-numbered document and
four otherwise. Counts only. hit@1 / hit@4 are read off four passages; "as sent" is the questions
answered somewhere in what the model is sent.

| Model | hit@1 | hit@4 | MRR | As sent | Refused in scope | Refused out of scope | Misses: ranking / recall / duplicates / chunk boundary |
|---|---|---|---|---|---|---|---|
| Search-trained | 160 | 243 | 0.61 | 254 | 10 | 63 of 107 | 55 / 26 / 4 / 3 |
| Contextual (the default) | 141 | 214 | 0.55 | 224 | 21 | 57 of 107 | 72 / 32 / 11 / 2 |
| Sentence | 122 | 181 | 0.49 | 187 | 46 | 72 of 107 | 110 / 30 / 8 / 2 |

Per key, search-trained model (scored: hit@1 / hit@4 / as sent, refused in scope / out of scope):

| Key | Scored | hit@1 | hit@4 | As sent | Refused in / out |
|---|---|---|---|---|---|
| Furnace pair (example vault) | 18 | 14 | 17 | 17 | 0 / 10 of 18 |
| Refrigerators, service | 35 | 12 | 23 | 23 | 1 / 4 of 10 |
| Refrigerators, owner | 30 | 6 | 17 | 17 | 0 / 4 of 10 |
| Heat pump, service | 27 | 9 | 18 | 19 | 4 / 3 of 8 |
| Network switch, install | 23 | 12 | 20 | 20 | 0 / 4 of 7 |
| Drive | 31 | 11 | 17 | 20 | 3 / 7 of 9 |
| Code book, newest edition | 66 | 26 | 44 | 49 | 0 / none asked |
| Regulation 1 (English) | 34 | 22 | 28 | 30 | 0 / 6 of 15 |
| Regulation 2 (English) | 33 | 19 | 27 | 27 | 2 / 12 of 15 |
| Manual 3 (English) | 34 | 29 | 32 | 32 | 0 / 13 of 15 |

The totals match Plan KQ's P1 figures for the search-trained model (243, 254, 10, 63), so nothing
has moved since. Each run's outcomes file is kept in its work folder for the paired comparisons.

**Where the answer sits.** The model is sent four passages, or six, so an answer at rank 20 is as
lost to the technician as one at rank 40. Search-trained model, the first passage that holds the
answer, by its rank (ranks past 4 are read from the ungated candidates, 30 deep):

| Rank | 1 | 2–4 | 5–6 | 7–10 | 11–20 | 21–30 | Not in 30 |
|---|---|---|---|---|---|---|---|
| Questions (of 331) | 160 | 83 | 23 | 11 | 21 | 6 | 27 |

88 questions miss the four. 34 of them sit at ranks 5 to 10, where more context around a hit (P1)
or a better order (P3) can reach them. 54 sit past rank 10 or outside the 30 altogether: 16% of the
questions, and no reordering of a short list finds those. That is the case for P1 and P2 as
drafted. The miss classes above put the line at 30, which is a generous bar; read by depth, P1 and
P2 go first and P3 after, as the plan orders them.

The symptom questions (3 of 12, Plan KG) were not run again: no key file for them was found with
the local keys. P6 needs them written down as a key first.

**Superseded editions.** A local key of 24 questions whose answer differs between the two editions
of the code book (a changed quantity, a rule number that now means something else), 3 of them
asking for the older edition by name. The runner gained `RETRIEVAL_EVAL_SUPERSEDED` (the superseded
documents by their place in the manifest) and the key gained `asksOlder`; a line counts the
passages sent from a superseded document on questions that did not ask for one
(`RetrievalEval.run(superseded:)`, tested in `LocalManualEvalTests`). Both editions loaded:

| Two copies loaded as | Model | Superseded passages sent, unasked | Questions sent at least one | hit@1 / hit@4 of 24 |
|---|---|---|---|---|
| Titles that carry the year (recognised as editions) | Search-trained | **0 of 122** | 0 of 21 | 17 / 22 |
| | Contextual | **0 of 122** | 0 of 21 | 17 / 21 |
| The same books, titles without a year (not recognised) | Search-trained | 63 of 125 (0.50) | 21 of 21 | 9 / 22 |
| | Contextual | 60 of 125 (0.48) | 21 of 21 | 11 / 21 |

Plan IV P2's rule holds wherever it applies: zero. Where nothing tells the app the two copies are
one work, half of what is sent is the old edition, on every question, and the old copy is the first
passage for about half of the questions the new one would have led. That is My Manuals today, and
any vault whose two copies have no year in the title. It is the number P4 has to bring to zero.

**The five answers, from the code.** Paths are under `OpenGlasses/Sources/Services/`.

1. **Are the old copy's chunks and vectors removed on an update or re-import? Yes inside a vault,
   and there is no replace in My Manuals.** Chunks and their vectors are rows of one table
   (`RAG/DocumentStore.swift`, `doc_chunks.embedding`), so deleting a document deletes its vectors.
   `DocumentStore.ingest` only ever adds, under a new id. A vault's sync
   (`Vault/VaultImporter.swift`, `syncDocumentsLocked`) reads the per-vault ledger
   (`Vault/VaultDocumentLedger.swift`, `plan(current:desired:)`, keyed by the manifest's `file`),
   forgets a file that left the manifest or whose content hash, title or source changed, and only
   then ingests. `DocumentStore.forget(documentId:inNamespace:)` is a checked transaction. A
   company manual is replaced by file name through the same sync
   (`OrgProfile/CompanyVaultPlan.swift`, `OrgProfile/CompanyVaultService.swift` `applyManuals`,
   `Vault/VaultDocumentCarry.swift`); a vault pack ships no documents, so a pack update touches
   none. **My Manuals never replaces:** `Vault/PersonalManualLibrary.swift` `addPrepared` gives
   every added file a new name and appends it, with no hash or title check, so the same PDF added
   twice, or a new edition added beside the old one, is two documents until the wearer removes one.
   Old rows can also outlive a sync, read from the code and not reproduced: a ledger that cannot be
   read is taken as empty (everything is ingested again beside the old rows); an ingest killed
   part-way leaves a document the ledger does not list; `VaultImporter.uninstall(id:)` without a
   store leaves the vault's chunks. Retrieval searches the vault's whole namespace and never asks
   the ledger, so such a row answers. No sweep removes them.
2. **Is the same manual in My Manuals and in a company or published vault one work? No.** Identity
   is the vault and the file (`Vault/ManualLibraryAdmission.swift`, `identity`). Hashes are compared
   inside one vault's ledger, for the additions allowance, and for the published-vault checklist
   (`OrgProfile/ExpectedManualMatch.swift`), never across vaults for retrieval. `VaultRetriever`
   has no duplicate removal. One lookup searches one source: the session's vault or My Manuals
   (`Vault/ManualQuota.swift`, `ManualSource.resolve`). Inside one source both copies answer:
   `PersonalManualLibrary.lookup` searches every selected book and tells the model to cite each,
   and a session vault's two copies are editions only when `DocumentEditions` can order them (3).
3. **Is a revision or date printed on the manual read at ingest? No.** Nothing reads "Rev C", a
   date or "Supersedes" from the text, the PDF's metadata or the file's dates. The extractor reads
   printed page numbers from the footer band and nothing else there. What exists is declared, not
   read: `VaultDocument.edition` (free text typed by a vault's author; My Manuals has no such
   field), `VaultDocument.revision` (a SHA-256 of the content, not a printed revision), a published
   vault's `ExpectedManual` edition and revision, and the last year in a title, which
   `Vault/DocumentEditions.swift` uses when `edition` is not set. A company manual's title is its
   file name.
4. **Does the `Source:` line carry the edition when one edition is loaded? No.** The line is the
   document's title with the page, figure or section (`Vault/VaultRetriever.swift`, `passageLine`
   and `Passage.citation`), so an edition shows only when the title holds it. The `(edition: …)`
   mark goes before the passage text, not in the `Source:` line, and only when the vault holds two
   editions of the work and the turn reaches past the newest (`FieldAssist/FieldSessionService.swift`
   `makeRetriever`, `labelsEditions`). A My Manuals citation is the title and a short id.
5. **Is the wearer told a manual is old or has a newer copy? Only for a published vault, and only
   as "a different revision".** A vault that lists the manuals it expects shows "On this phone",
   "A different revision" or "Missing" per manual (`OrgProfile/CompanyVaultPlan.swift`
   `ManualChecklist`, `App/Views/CompanyVaultRowsView.swift`), and the model is given a line to
   say when the vault's own index cites a page of such a manual
   (`OrgProfile/PublishedVaultAnswerNote.swift`, `OrgProfile/CitationEditionCheck.swift`). Nothing
   says older or newer, and nothing exists for My Manuals or for a company vault without an
   expected list. With two recognised editions the model, not the wearer, is told which answered.

**What that means for P4.** Editions are recognised inside one vault, from a label someone typed
or a year in the title. The gaps are: My Manuals (no edition field, no check on adding, both copies
answer), two copies whose titles carry no year, the edition missing from a one-edition citation,
and rows a sync left behind. The last is not in P4 as drafted and is added there as item 5.

### P1 — First-stage recall

The answer is outside the top 20 for about a third of code-book questions, so ranking work cannot
reach it. Try, separately:

- **Larger context around a hit.** Keep the stored chunks; when a chunk is chosen, send its
  neighbours in the same section up to a budget ("retrieve small, read large"). No re-index.
- **Larger chunks** (about 1,400 and 2,000 characters) for prose manuals only. This needs a
  re-index, so measure on the Mac runner first.

Hold the characters sent per retrieval roughly equal when comparing, or the comparison only
measures context size.

**Done when:** one variant raises the share of questions answered somewhere in what is sent, with
refusals unchanged, or both are recorded as rejected with their numbers.

**Larger chunks: rejected (measured 2026-12-08).** The Mac runner's `RETRIEVAL_EVAL_CHUNK_SCALE`
had no key for English documents (their language often reads as unknown), so it gained a `latin`
key (`Tuning.swift`, eval only). Prose chunks were scaled to about 1,400 characters (`latin=2`, two
prose passages sent) and about 2,000 (`latin=2.857`, one or two sent), each a fresh index of the
ten local keys (331 questions), on both models:

| hit@4 of 331 | Search-trained | Contextual |
|---|---|---|
| Today's chunks | 243 | 214 |
| About 1,400 characters | 233 | 210 |
| About 2,000, one passage | 224 | 200 |
| About 2,000, two passages | 224 | 200 |

Out-of-scope refusals held on the search-trained model (63 of 107; in-scope refusals 10 → 11–12)
and fell on the contextual one (57 → 50 and 49, in-scope 21 → 17 and 16). The heat pump and drive manuals, the code book and the
treaty text did not move: their chunks are clause, table or row chunks the scale does not touch. The
losses are in the prose manuals (the appliance and network switch manuals, the programming tutorial). On the appliance owner's
key, 7 questions lost a hit and 1 gained: the expected page fell out of the top four, or one long
passage citing a neighbouring page took the place of several. Part of that is how a long chunk
cites one page for text that crosses two, which the page-scored keys count against it, but it is
also what the wearer is shown. Larger chunks are not built. Next: larger context around a hit.

**Larger context around a hit: rejected (measured 2026-12-08).** The Mac runner gained
`RETRIEVAL_EVAL_NEIGHBOURS` and `RETRIEVAL_EVAL_NEIGHBOUR_BUDGET` (eval only): each prose manual
passage of an answered turn also sends the chunks either side of it from its own document and
section, nearest first, best-ranked passage first, within a character cap for the turn. Scored as
"hit among what is sent", the stand-in rewrite on for the 60 spoken questions:

| Hit among what is sent | Search-trained, 331 | Contextual, 331 | Search-trained, spoken 60 | Contextual, spoken 60 | Characters a turn |
|---|---|---|---|---|---|
| Four passages (today) | 254 | 224 | 43 | 38 | about 2,700 |
| Six passages | 259 | 230 | 44 | 39 | about 3,350 |
| Four, plus neighbours capped near six's size | 257 | 229 | 43 | 38 | about 3,150 |
| Two, plus one neighbour either side | 252 | 218 | 40 | 33 | about 4,600 |
| Four, plus one neighbour either side, no cap | 264 | 234 | 43 | 38 | about 6,300 |

Refusals do not move: the gate reads the passages before any neighbour is added. At about the same
size, two more ranked passages beat neighbours on every set; fewer passages with neighbours lose
outright. Neighbours without a cap add 10 hits of 331 at more than twice the characters, which is
more context, not better recall, and not worth the cost against six passages. Neither P1 variant is
built. The misses left are ranking misses (55 of 331 on the search-trained model, 72 on the
contextual) and pages with no searchable text, which is P3's and P5's ground.

### P2 — Query variants

Build Plan FQ's deterministic query variants (read `FQ-*.md`; keep its design). Add to the local
keys a spoken-phrasing copy of at least 50 questions: conversational wording, pronouns, a fault
described rather than named. Measure variants on both the written and spoken copies.

**Decision:** whether a model-written rewrite of the turn's question may run before the per-turn
passage block, on cloud models only. It costs a call per turn.
**Decided 2026-12-07 (owner): yes, support it.** Built after the deterministic variants and
measured beside them on the written and spoken copies: cloud models only, behind its own flag, off
by default, and under the same rule as every variant (it can reach a passage, never justify one:
the evidence gate is judged on the technician's own words).

**Done when:** spoken-phrasing hit@4 is reported before and after, and the deterministic variants
are shipped or rejected.

#### What P2 built (2026-12-08)

Plan FQ §2's design, behind **`Config.manualQueryVariantsEnabled`** (`manualQueryVariantsEnabled`,
off by default; Developer panel › Manual Search › "Try other wordings"). With it off, retrieval is
what it was: no variant is made or searched, and every passage carries the same values.

- **The variants** (`Vault/RetrievalQueryVariants.swift`, pure). From the turn's words alone, in
  FQ's order: its content terms in the order said (`LexicalSupport.orderedContentTerms`, new,
  beside `contentTerms`), any span in double quotes, the turn without a leading question word and
  the filler around it, and each clause of three or more content terms (split at `,` `;` "and"
  "but" "then", not at a comma inside a number). At most three, none repeating the turn or each
  other (compared without case, spacing or punctuation), each at least four characters.
- **When they are tried.** Only when the turn's own search was enough to answer (the gate kept a
  manual passage) and found little: fewer passages the gate keeps than were asked for, or fewer
  than twice that with none carrying a code the turn named. That is FQ's rule, read on the
  passages the gate keeps rather than on every candidate, because every route now searches to full
  depth and the raw candidate count is twice the limit or more on nearly every turn, so FQ's rule
  on it would never fire. A refused turn never tries them.
- **How they merge.** Each variant is searched by meaning, as the turn is (one store query each,
  through the unit's assigned documents when the job has them), and goes through the same
  `consider` as every route, so its matched codes are the turn's and the two-group sort runs once
  over the union. A chunk the turn's own routes already found keeps what they gave it; only a new
  chunk joins, marked `reachedByVariant`. The OCR part, the procedure step and the job context get
  no variants, and the lexical route is not run for variants (FQ costs a variant one search).
- **What the gate sees.** The turn's own terms (`gateQuestion`, unchanged), for every passage. Its
  relative criterion is measured from the best similarity of the passages the turn found
  (`VaultRetriever.gateBestSimilarity`), so a variant's high cosine never raises the bar for the
  others. A variant's passage still clears the similarity floor on the cosine its own search gave
  it, since nothing compares it with the turn.
- **The rewrite seam** (the decision above). `VaultRetriever.QueryRewrite`, a closure from the turn
  to extra query strings, set on `QueryExpansion.rewrite`. Asked only when the variants would be
  tried, its strings searched and judged exactly as variants (de-duplicated against them and the
  turn, at most three). Nothing sets it yet: no model call and no network code were added, and its
  own flag comes with the rewrite.
- **Applied** wherever the vault retriever is built: the job's vault (`makeRetriever`, so the
  turn's passage block, `manual_lookup` and the equipment lookup) and My Manuals' lookup.
- **The eval.** `RETRIEVAL_EVAL_VARIANTS=1` retrieves as the app does with the switch on, and a
  line counts the questions variants were tried on and the questions sent a passage only a variant
  found, scored and out of scope apart.
- **Tests.** `RetrievalQueryVariantsTests` (each rule, the cap, de-duplication, a turn that is
  already keywords, the trigger) and `VaultRetrieverQueryVariantsTests` (off searches the turn
  only; on with a healthy first pass is the same outcome as off; a variant reaching a passage the
  turn missed; the gate still refusing when only a variant would have matched; a rewrite's passage
  judged on the turn's words; a variant's cosine not moving the bar; the rewrite seam with a stub;
  the switch's key and default). Synthetic text only.

Not yet: the spoken-phrasing copy of the keys, the measurement before and after on both copies,
per-pass latency, and a phone run.

**Measured (2026-12-08, Mac runner, `RETRIEVAL_EVAL_VARIANTS=1`).** The deterministic variants
change nothing, on any key, on either model.

| Questions | Model | hit@4 off → on | In-scope refused | Variants tried on | A variant's passage sent on |
|---|---|---|---|---|---|
| Ten keys (331) | Search-trained | 243 → 243 | 10 → 10 | 100 | 8 |
| | Contextual | 214 → 214 | 21 → 21 | 71 | 1 |
| Written copy (60) | Search-trained | 44 → 44 | 4 → 4 | 17 | 3 |
| | Contextual | 39 → 39 | 5 → 5 | 15 | 1 |
| Spoken copy (60) | Search-trained | 29 → 29 | 9 → 9 | 29 | 1 |
| | Contextual | 20 → 20 | 17 → 17 | 16 | 0 |

hit@1, MRR, the miss classes and the out-of-scope refusals (63 and 57 of 107) are the same to the
question. Nothing was lost, and nothing was gained.

Reading (not yet checked question by question): every variant is a subset of the turn's own words,
so it cannot supply the term a spoken question lacks; and a variant never runs on a refused turn,
which is where the spoken copy loses most (9 and 17 in-scope refusals against 4 and 5 written). The
spoken copy's drop (44 → 29, 39 → 20) is the measure a rewrite has to move.

**Deterministic variants: rejected for shipping.** The switch stays off. The code stays because it
carries the seam the model-written rewrite needs.

**The model-written rewrite, measured (2026-12-08, spoken copy, 60 questions).** A small cloud
model was given each spoken question and nothing else, and wrote up to three search queries for it
beforehand (`RETRIEVAL_EVAL_REWRITES`; the runner calls no model).

| How the rewrite is used | Search-trained: hit@4 | In-scope refused | Contextual: hit@4 | In-scope refused |
|---|---|---|---|---|
| None (spoken question as asked) | 29 | 9 | 20 | 17 |
| As built: an extra search, judged on the spoken words | 29 | 9 | 20 | 17 |
| The first rewrite stands in for the question, search and refusal check both | **45** | 3 | **39** | 6 |
| For comparison, the written wording | 44 | 4 | 39 | 5 |

As built the rewrite does nothing: it was tried on 29 and 16 questions and its passage was sent on 3
and 1, none of them the answer. Standing in for the question it recovers the whole spoken loss. So
the loss is in what the search and the refusal check are given, and a rewrite only helps if both
read it.

**The rewrite on out-of-scope questions (2026-12-08, the 107 in the ten keys).** The same model
wrote rewrites for the 107 out-of-scope questions the same way. In-scope questions were left as
written, and their figures did not move (243 and 214).

| How the rewrite is used | Search-trained: refused of 107 | Contextual: refused of 107 |
|---|---|---|
| None | 63 | 57 |
| As built: an extra search, judged on the question's words | 63 | 57 |
| The first rewrite stands in, search and refusal check both | 64 | 65 |

The totals hide movement both ways. Read question by question from the gate's verdicts:

| | Search-trained | Contextual |
|---|---|---|
| Refused before, refused with the rewrite | 53 | 50 |
| Answered before, refused with the rewrite | 11 | 15 |
| Refused before, **answered with the rewrite** | 10 | 7 |
| Answered before and with the rewrite | 33 | 35 |

So about one verdict in five changes. By key the refused count falls by one on three keys per
model and rises or holds on the rest; under this plan's rule a fall on any key is the owner's
decision.

**A longer rewrite was tried and is worse (2026-12-08).** One restatement per question that keeps
every particular it names (7 to 10 words, against 4) was written by the same model and stood in the
same way. Spoken hit@4: 45 and 42 of 60, with 2 and 2 wrongly refused. Out-of-scope refused: **52
and 54** of 107, against 63 and 57 with no rewrite; 16 and 9 questions refused before were
answered. More manual wording in the query lets more passages pass the refusal check, so the
earlier reading (that a short query is what gets a refused question answered) was wrong. The short
keyword form is the one to use, and only its first query.

Not tried: requiring a passage to pass the check on the rewrite and on the question both. From the
first table it would refuse 74 and 72 of 107, but on spoken questions it is the as-built arm, which
gains nothing.

**Decided 2026-12-08 (owner):** the refusal check may read the rewrite, on cloud models only,
behind its own switch, off by default. 
#### What P2 built: the rewrite that stands in (2026-12-08)

Behind **`Config.manualQueryRewriteEnabled`** (off by default; Developer panel › Manual Search ›
"Reword spoken questions"). With it off nothing is asked and the search is what it was.

- **The step** (`FieldAssist/ManualQueryRewriteStep.swift`). In `LLMService.sendMessage`, after the
  turn's model is settled and before the prompt is built, the turn's own cloud model is asked for
  one short manual-worded query (`completeStateless`, so it sees the question and nothing of the
  conversation). Never an on-device or Apple model, never a scheduled run, never when the medical
  rule or a substitution would send the call to a different model than the turn, and only when the
  per-turn block would search (an open, unpaused job on an unlocked vault with a manual). It waits
  at most 2.5 s; late or failed means the words are searched as said. One call per turn: tool
  rounds reuse it. The request goes to no destination the turn does not already go to.
- **The guard** (`Vault/ManualQueryRewrite.swift`, pure). A turn that names a clause, table, page,
  code or any number of two or more digits is never reworded and is not sent for a rewrite; nor is
  one under four words. A rewrite is dropped when it is over ten words, repeats the question, loses
  a number or a designation in capitals the question gives, or adds a code, model number, number or
  reference the question does not have.
- **What reads it.** Only the per-turn block's search and its refusal check (`searchManuals`'s
  request, and the job-context second search so the two merge like for like). The equipment check,
  the edition, the turn's kind, and the page and table decisions still read the technician's own
  words. Live hints, `manual_lookup` (whose query the model already writes) and the live voice
  modes are unchanged.
- **The trace.** The support report gains one line per turn: what came of the rewrite (used, not
  used, too slow, failed) and the milliseconds, never the question or the rewrite.
- **The eval.** `RETRIEVAL_EVAL_STANDIN=<file>` retrieves each question as its first rewrite when
  the guard accepts it, and prints how many stood in and how many the guard refused.

**Measured with the guard (the short rewrites above):**

| | Search-trained | Contextual |
|---|---|---|
| Spoken hit@4 of 60, no rewrite → rewrite | 29 → 42 | 20 → 37 |
| Spoken, wrongly refused | 9 → 4 | 17 → 8 |
| Out-of-scope refused of 107 | 63 → 64 | 57 → 63 |

The guard kept the words on 5 of the 60 spoken questions and 21 of the 107 out-of-scope ones, which
is the difference from the unguarded table (45 and 39; 64 and 65). By key, out-of-scope refusals
fall by one on two keys per model and rise or hold on the rest.

**Phone run, 2026-12-08** (iPhone, Release build of `057c202a7`, Claude Sonnet 5.5, the two Lennox
SLP99 manuals in a vault of the phone's own, an active job, five typed questions in our own
everyday wording). Every turn the trace recorded with the switch on asked for a rewrite, and the
guard used it on 4 of 4. The call took 811, 977, 1,128 and 1,446 ms, inside the 2.5 s bound.
Time to the first word was 2.4–3.2 s with the rewrite (one turn 11.1 s, its reply was slow, not
the rewrite) against 1.6–2.3 s without it on the same questions earlier the same day, so the
rewrite adds about a second to a turn. On the two questions asked both ways the passages sent
changed: one dropped a neighbouring page for a second copy of the right one, and one swapped two
of four passages for others. That is two questions, not a measurement of recall. The trace kept 4
of the 5 switched-on turns and 3 of the 5 earlier ones; why it skipped one each time is not known.
To switch it on for a launch, pass `-manualQueryRewriteEnabled '<true/>'`: a plain `YES` arrives as
a string, and the switch reads it as off.

**The 60 spoken questions on the phone, 2026-12-08** (Release build of `8048e264e`, Claude Sonnet
5.5, Apple's contextual model serving every index, no job open). A developer runner,
`RetrievalPhoneRun`, behind `retrievalPhoneRunEnabled` (off by default, launch argument only),
puts each question through the per-turn block's own search twice, as said and with the rewrite
asked live the way the turn's step asks it, and writes only which documents and pages would be
sent. The nine eval vaults were copied to the phone over the cable for this run only.

| Contextual, phone | No rewrite → rewrite |
|---|---|
| Spoken hit@4 of 60 | 18 → 27 |
| Spoken, wrongly refused | 15 → 10 |
| Rewrite used / refused by the guard / too slow (2.5 s) | 49 / 6 / 5 |
| Rewrite time (55 asked) | 753–1,985 ms, median 1,287 |

The phone's own search finds about what the Mac eval does without a rewrite (18 against 20), and
the rewrite helps on the phone too, but by about half as much (+9 against +17). Rewrites here were
asked live, one at a time, rather than written in one batch; 5 ran past the bound and were searched
as said. Seven of ten keys gained, two held and one (the Python reference) lost one. CEC is scored
by matching rule labels in the section a passage cites, an approximation of the Mac eval's match.

**The search-trained model, and the rewrite merged with the words (phone, 2026-12-08).** The same
60 questions again, with every vault re-indexed on the search-trained model, and a third arm: with
the rewrite used, the words searched as well and the two merged by rank
(`ManualLanguageSearch.merge`, the rewrite's passage first at equal rank, as many kept as the
larger of the two sent). In the app that is `manualQueryRewriteMerge`, off by default, launch
argument only.

| Search-trained, phone | As said | Rewrite in place | Rewrite merged with the words |
|---|---|---|---|
| Spoken hit@4 of 60 | 28 | 33 | 38 |
| Gained / lost against as said | | 12 / 7 | 11 / 1 |
| Spoken, wrongly refused | 9 | 6 | 2 |

The search-trained model alone moves the phone from 18 to 28 (the Mac eval: 20 to 29). The rewrite
in place adds 5 but loses 7 questions the words found; merged, it keeps all but one of them and
reaches 38 (the Mac's rewrite in place: 42). Rewrite used 53 of 60, refused by the guard 7, none
too slow; 737–2,339 ms, median 1,270.

**The merge in the Mac eval (`RETRIEVAL_EVAL_MERGE=1`, 2026-12-08)**, against the guarded runs above:

| Mac eval | Search-trained: rewrite in place → merged | Contextual: rewrite in place → merged |
|---|---|---|
| Spoken hit@4 of 60 | 42 → 42 | 37 → 37 |
| Spoken hit@1 of 60 | 30 → 33 | 25 → 25 |
| Spoken, wrongly refused | 4 → 3 | 8 → 6 |
| Out-of-scope refused of 107 (no rewrite: 63 / 57) | 64 → 57 | 63 → 52 |
| In-scope hit@4 of 331 | 243 → 243 | 214 → 214 |

On the Mac's batch-written rewrites the merge adds nothing at four (the rewrite in place lost
little there), and it costs refusals: 7 and 11 more out-of-scope questions are answered, below even
the words alone. The merge answers when either search clears the gate, and the words clear it on
questions the rewrite correctly refused.

**The merge gated on the rewrite (2026-12-08).** So the merge now answers only when the rewrite's
own search clears the gate; the words only add pages and reorder (`mergedRewriteAndWords`, and the
eval's `RETRIEVAL_EVAL_MERGE=1`, which spells the same rule).

| Gated merge | Mac, search-trained | Mac, contextual | Phone, search-trained |
|---|---|---|---|
| Spoken hit@4 of 60 (rewrite in place) | 42 (42) | 36 (37) | 36 (33) |
| Spoken hit@1 of 60 (rewrite in place) | 33 (30) | 25 (25) | |
| Spoken, wrongly refused (rewrite in place) | 4 (4) | 8 (8) | 6 (6) |
| Out-of-scope refused of 107 (rewrite in place) | 64 (64) | 63 (63) | not run |

The gate gives back every out-of-scope refusal the ungated merge cost. On the phone, against the
words as said (28), the gated merge gained 10 and lost 2; the rewrite in place gained 11 and lost
6. The ungated merge's extra two on the phone (38) came from answering questions the rewrite
refused, which is the same behaviour that cost the out-of-scope refusals. The switch is still off
by default: the gated merge is the version to turn on with the rewrite, an owner decision. (Both on
since 2026-12-27.)

**What the 24 phone misses are (2026-12-08).** Each miss of the gated run was read against its
manual, by hand, and counted only:

| Kind | Count |
|---|---|
| A right answer was sent, on a page the key does not list | 2 |
| The answer page was found but ranked below four | 8 |
| No sent passage answers it (6 on diagram or table pages, 8 in prose) | 14 |
| The key is wrong | 0 |

Five of the 24 were refused. The key undercounts the phone by about two. One sent passage carried
a page label that does not match where its text is printed; the page mapping is owed a check.
Diagram and table pages are P5's.

**Six prose passages for cloud models (2026-12-08).** `Config.manualSixProsePassages` (off) raises
the prose budget from four to six, only when the active model is a cloud model with a full context:
Apple's on-device model never gets the per-turn passages (it gets a job summary), and a
small-context model keeps four. Clause-numbered books already get six.

| Hit among the passages sent | Four | Six |
|---|---|---|
| Mac, spoken 60, search-trained | 43 | 45 |
| Mac, spoken 60, contextual | 36 | 40 |
| Mac, all 331, search-trained | 254 | 259 |
| Mac, all 331, contextual | 224 | 230 |
| Phone, spoken 60, gated merge, search-trained | 36 | 37 |

Out-of-scope refusals do not change (63 and 57 of 107): the gate reads the top passage, not the
count. The cost is about 2,860 → 3,410 characters a turn on average. On the phone 44 of 60 turns
sent six (15 before).

Owed: a catalog sync for the new strings, and Apple's on-device model as the writer if that is
wanted.
Known limits: the prompt does not name a language, so a question in another language may get an
English query; a fallback to another cloud model reuses the first model's rewrite; a paused job's
turn is searched as said. The
rewrites were written in one batch by one model that saw only the questions, the spoken wordings
are ours, the out-of-scope questions are written wordings, not spoken ones, and both sets are
small.

### The job's unit, measured (2026-12-08)

A job starts with the unit chosen, so the search already knows the model. The eval can now set it
the way a job does: a question's `unit` in the key and the vault's models file
(`RETRIEVAL_EVAL_MODELS`), applied through `RetrievalEval.scope`, which builds the same
`ModelScope`, model names and assigned-documents search as `FieldSessionService.makeRetriever`.
`RETRIEVAL_EVAL_MODELS_CHECK=1` prints what the app reads from a models file and stops;
`RETRIEVAL_EVAL_DETAIL=1` marks each page as assigned to the unit, unnumbered, or another unit's.

Measured on a second local set, five vaults made from one maker's publicly downloadable manuals
(110 in-scope questions, 25 out of scope), search-trained model, hit@4 / hit@1 / found in what is
sent:

| | hit@4 | hit@1 | as sent |
|---|---|---|---|
| No unit | 49 | 29 | 51 |
| Unit, as the app scopes today | 49 | 25 | 51 |
| Unit, unnumbered manuals spared | **51** | **32** | **53** |

The unit helped when the answer was in a manual assigned to it (top four +5, −1) and hurt when it
was only in a manual whose title has no document number (top four −4, +0; 19 of 110 questions):
`ModelScope.penalty(for:documentId:)` ranks down every manual not on the unit's list, and a manual
with no number can never be on any list. Sparing those (`ModelScope.unassignableDocumentIds`,
filled from `VaultModelIndex.unnumberedDocumentIds`) removed every such loss; against no unit, top
four +3, −1 and first +5, −3. A passage that names another model is still ranked down. It acts only
in a vault that has unnumbered manuals, so a vault whose manuals are all numbered is unchanged.
Behind `Config.manualSpareUnnumbered` (off by default). Small, and inside the noise of 110
questions; not yet tried on a phone. The contextual model on the same set scored 47 at hit@4 with
no unit.

### P3 — Rerank trial

Only after P1 and P2. Measure first how many remaining misses are "ranking" class: the answer is in
the top 20 to 50 but not in what is sent. If that is under 10% of questions, stop and record it.

Otherwise trial a rerank of the top 30 to 50.

- **The rerank runs after the edition filter and model scoping, never before.** Published research
  finds rerankers prefer older, denser text.
- It never overrides the named-table, clause or spoken-code groups.
- It never turns a refusal into an answer: the evidence gate is judged on the first-stage result.

**Decision:** which reranker. Options are the turn's own cloud model (the +0.07 estimate in Plan
IV), or a small on-device cross-encoder as a Core ML download. The second is a new model asset and
needs a phone run for latency and heat.

**Done when:** the paired comparison is reported with the count of questions gained and lost, and
the supersession metric from P0 is still zero.

#### What P3 measured (2026-12-09, on the Mac; no behaviour change)

Nothing in the app changed. The trial lives in the eval only:

- `RETRIEVAL_EVAL_RERANK_DUMP` writes each question's top 30 or 50 candidates, taken after the edition
  filter and model scoping, to a file outside the repository.
- A scorer outside the repository scores them.
- `RETRIEVAL_EVAL_RERANK` feeds the scores back through `RerankOrder.order`. It is pure, and
  `RerankOrderTests` covers it with 10 tests.

The three rules are built into that function:

- A refusal stays a refusal, because the gate reads the first stage.
- The named-table, clause and spoken-code leaders stay first.
- Another unit's passage stays below the job's.

The rerank also never sends more passages than the first stage did. All runs use the search-trained
embedder with the job's unit as the app scopes it. The harness is documented in
`Scripts/retrieval-eval/README.md`.

**The gate: how many misses are ranking misses.** A ranking miss is a question that was answered
but whose answer was not among the passages sent, although the answer was among the candidates
that pass the evidence gate. Only those can be recovered: the rerank may only reorder what the gate
keeps.

| Set | In the top 20 | In the top 30 | In the top 50 |
|---|---|---|---|
| Ten local keys (331) | 27 (8.2%) | 30 (9.1%) | 40 (12.1%) |
| Public quality set (110) | 10 (9.1%) | 10 (9.1%) | 10 (9.1%) |
| Spoken key (60) | 3 (5.0%) | 5 (8.3%) | 4 (6.7%) |

The depth-50 pool comes from a separate, deeper search whose order differs slightly from the depth-30 pool, so a column can be lower than the one before it.

Each cell counts questions whose answer was among the gated candidates down to that depth but not
sent. Without the gate the counts are larger:

- Ten keys: 38 (11.5%) in the top 20, 43 (13.0%) in the top 30, 51 (15.4%) in the top 50. P0 counted
  55 by its older, ungated class.
- Public set: 22 in the top 20 and 26 in the top 30.

The figures sit either side of the plan's 10% bar: under it at depth 30 on every set, over it only
at depth 50 on the ten keys. The trial went ahead as briefed so that the decision rests on measured
numbers.

**Results.** Each cell gives questions hit, out of all questions in scope.

| Set, depth, scorer | hit@1 | hit@4 | hit@6 | Gained / lost at hit@4 | Refused, out of scope |
|---|---|---|---|---|---|
| Ten keys, first stage | 160 | 243 | 259 | | 63 of 107 |
| Ten keys, 30, small cross-encoder | 185 | 253 | 262 | +25 / −15 | 63 of 107 |
| Ten keys, 50, small cross-encoder | 186 | 254 | 269 | +28 / −17 | 63 of 107 |
| Ten keys, 30, blend 0.5 with rank | 167 | 240 | 260 | +13 / −16 | 63 of 107 |
| Spoken key, first stage | 18 | 29 | 29 | | |
| Spoken key, 30, small cross-encoder | 21 | 30 | 30 | +2 / −1 | |
| Public set, first stage | 25 | 49 | 51 | | 9 of 25 |
| Public set, 30, small cross-encoder | 28 | 46 | 50 | +1 / −4 | 9 of 25 |
| Public set, 50, small cross-encoder | 28 | 44 | 50 | +0 / −5 | 9 of 25 |
| Public set, 30, small cross-encoder blend 0.5 | 28 | 45 | 49 | +0 / −4 | 9 of 25 |
| Public set, 30, cloud model, small tier | 32 | 54 | 56 | +6 / −1 | 9 of 25 |
| Public set, 50, cloud model, small tier | 33 | 53 | 56 | +5 / −1 | 9 of 25 |
| Public set, 30, cloud model, middle tier | 36 | 57 | 57 | +9 / −1 | 9 of 25 |
| Public set, 30, cloud model, middle tier blend 0.5 | 33 | 54 | 57 | +6 / −1 | 9 of 25 |

The small cross-encoder is the 6-layer MS MARCO MiniLM, English only. The cloud arms are the
Claude 5.5 small (Haiku) and middle (Sonnet) tiers at low effort, with structured output. The cloud
arm ran on the public quality set only. Licensed manuals and the spoken key never left the Mac.

In every arm:

- In-scope refusals are unchanged.
- Out-of-scope refusals are unchanged.
- The supersession metric stays zero. On the two-edition questions, 0 of 244 superseded passages
  were sent at depth 30 and at depth 50. hit@1 there went from 35 to 41 of 48, and hit@4 held at 44.

**What the samples showed.** They were opened on the Mac and are described here as patterns only.

- **Where the small cross-encoder gains,** it lifts the procedure or diagnostic section the question
  describes above passages that only mention its code or part name. Its hit@1 gains are real (+25 on
  the ten keys).
- **Where it loses,** the answer is a terse table row, a parameter list or a numbered rule. It scores
  fluent prose above that kind of text. It also cannot separate sibling sections that differ only
  by a model or controller code.
- That is why it loses on the public set, whose answers are mostly spec and fault tables, and on the
  one clause-numbered key (+5 / −6 at hit@4).
- Losses run at about one for every two gains even where it wins. Blending it with the first-stage
  rank did not help.
- **The cloud models' gains are explainable,** for example a wiring-diagram page or a spec table
  that holds the answer moving into the four.
- Their one loss came from depth: the deeper pool adds the unit's own irrelevant passages, and the
  penalty tier ranks those above another unit's relevant passage that the first stage had sent.
- Going from depth 30 to 50 bought nothing for the cloud model and cost the small cross-encoder.

**Cost and latency.**

- **Small cross-encoder:** a 91 MB asset.
  - On the Mac CPU (4 threads), with fixed candidate counts on the public set: median 463 ms and p90
    961 ms for 30 candidates, median 746 ms and p90 1.6 s for 50.
  - The gated pools the app would score average 9 to 25 candidates.
  - It has not been run on a phone, so its latency and heat there are unknown.
- **Cloud model:** about 4,000 input tokens per question at depth 30, about 4,800 at depth 50.
  Median 1.5 to 2.4 s per question for either tier, as a second call before the answer. The whole
  public set cost about $0.05 on the small tier and about $1 on the middle tier.

**Recommendation: ship nothing now.** No flag was added.

1. **Not the small cross-encoder on the phone.** It is +10 net at hit@4 on the ten keys, but net
   negative on the public set and on clause-numbered text: the table rows and fault codes this
   product's technicians ask about most. It is English only, a 91 MB download, and around half a
   second of Mac CPU before any phone measurement. It churns about 15 answers to gain 25, which is
   worse than it looks to a technician who had the right answer yesterday.
2. **The turn's cloud model is the only scorer that gained everywhere it was measured** (+6 to +9
   net at hit@4 and +7 to +11 at hit@1 on the public set, with no refusal change). It costs a second
   model call, about 2 s, on every manual lookup. That is heavy for a spoken turn.
   - It could be measured on the licensed keys. That needs the owner's decision to send licensed
     passages to the cloud for an eval, which this trial was not allowed to do. The app already
     sends the passages it picks to the turn's model in production.
   - Plan P2's six prose passages already give the same model more to read with no second call. A
     cheaper next trial is a wider passage budget rather than a rerank.
   - If the rerank is built, it belongs behind an off-by-default flag for cloud models only, like
     P2's rewrite.
3. **The office server (Avenkin Office) is the place for a stronger local model, if one is ever
   wanted.** The office already indexes and publishes vaults, and P5's diagram descriptions are
   planned there (Plan FX36). It could work in one of two ways:
   - The office reranks: the phone sends the question and candidate ids, and the office scores them
     with a larger or multilingual cross-encoder against its own copy of the text.
   - The office precomputes signals the rerank can use when it publishes a vault, such as per-passage
     questions or descriptions of tables and diagrams, so the phone's first stage improves with no
     model on the phone.

   The office would solve the English-only limit, the phone asset, and the phone's heat and latency.
   It would cost:
   - a network hop on every lookup;
   - nothing when offline or for a customer without an office;
   - the question text leaving the phone for the company's own server, which needs the owner's
     decision.

   The precompute variant avoids all three costs. None of it was built or measured here, and a
   larger cross-encoder would first need the same table-row check that the small one failed.

**Owed if the phone cross-encoder is ever revisited:**

- Core ML conversion.
- A phone run for latency and heat at 30 candidates.
- A multilingual model, or English-only gating.
- A decision on the asset size and how it is downloaded.
- A fix for table rows: score them with their header, or exempt them from the rerank.

**Owed if the cloud rerank is pursued:**

- The owner's decision on measuring licensed keys in the cloud.
- A per-turn latency budget.
- A trial of the wider passage budget as the cheaper alternative.

### P4 — Old and duplicate manuals

Depends on P0's answers. Build what is missing:

1. **Read the revision at ingest.** A pure parser for the revision letter, number and date on a
   manual's first pages and footers ("Rev C", "03/2021", "Supersedes 507268-01"). Unit-tested on
   synthetic strings written for the tests. Store it with the document.
2. **One work across corpora.** A pure key for "the same work" (normalised title, manufacturer part
   number of the manual where printed, model tokens). Two documents with the same key and different
   revisions are editions of one work, wherever they live, and Plan IV P2's rule applies to them.
   Two with the same key and revision are duplicates: one answers.
3. **Say the edition.** The `Source:` line carries the revision or edition whenever it is known.
4. **Tell the wearer once**, on the phone, when a manual they added is older than a copy in a vault
   they can use. Never spoken during a job.

5. **No row without a ledger entry answers.** Found in P0: a sync that could not read its ledger,
   or was killed part-way, leaves a document the vault no longer lists, and retrieval still
   searches it. Reconcile the store with the ledger at sync (forget what the ledger does not
   list), with a headless test for each of the three cases P0 names.

**Decision:** when two copies are the same work, which wins: the company vault's, or the newest by
revision date. Recommended: the newest, with the company able to pin one.

**Done when:** the supersession metric is zero with the two copies in different vaults, and the
parser and key have headless tests.

#### On for everyone (2026-12-27)

The owner turned it on after the phone run. It left the Experimental list and the app has no switch for
it, so it is in the phone-only build too. `Config.manualRevisionsEnabled` stays as the one reader, kept
under a new key (`manualNewestCopyAnswers`), because an "off" saved by the old switch would have no way
back on; `-manualNewestCopyAnswers '<false/>'` turns it off for one launch, to compare. An installed
custom vault is only read again when it is imported again. The three strings of the old switch go at the
next catalog sync.

#### What shipped in P4 (2026-12-07)

Owner decision 2026-12-07: when two copies are the same work, the newest by revision answers; a
company can pin one, and the pinned copy then answers instead.

Everything that changes what answers is behind one switch, **`Config.manualRevisionsEnabled`**
(`manualRevisionsEnabled`, off by default; Developer panel › Manual Copies › "Newest copy
answers"). With it off, editions are read off titles exactly as before.

- **The printed revision** (`PrintedRevision`, pure). The revision letter, revision/issue/edition
  number, issue date, the manual's own part number and the part numbers it supersedes, read from
  the first two pages and from lines repeated on three or more pages (the running footer, read
  first). Conservative: a date counts on the first pages only beside a revision word, a copyright
  year only in a footer, "Replaces" only in a footer; page, model, phone and standard numbers are
  not read. The comparison rule is in `PrintedRevision.compare`: dates decide when both copies
  printed one, then letters, then numbers under the same word; copies that printed different kinds
  of thing are not ordered and both keep answering.
- **Stored with the document.** `VaultDocumentLedger.Entry.printedRevision` (optional; older
  ledgers load unchanged), read at every import, My Manuals included, always. A sync with the
  switch on reads it for older entries from the text the store already holds, without re-indexing.
- **The same work** (`ManualWorkKey`, pure): a supersedes line, else matching printed part numbers,
  else the same kind and the same title once years, edition words and copy markers are set aside
  (a generic title such as "Service Manual" is never one work by title alone). `DocumentEditions
  (copies:)` keys editions and duplicates by document id, so two documents with one title stay two:
  the same text twice, or the same revision twice, is one copy; a work in revisions answers from
  its newest, or from a pinned copy.
- **A company's pin.** `pinned` on a manifest document and on a company catalog row, read when
  present and absent from the JSON when nil.
- **Applied** in the job's vault (`documentEditions(of:)`, `makeRetriever`, `manual_lookup`,
  `manual_figure`, `table_lookup`, the vault check) and in My Manuals' lookup.
- **The edition on the `Source:` line** whenever it is known: `Title (edition: Rev C), page 12`.
  The citation parser takes the mark back off (`Citation.edition`), so a citation still resolves by
  title, and of two copies with one title it opens the one its edition names, else the one that
  answers.
- **Told once, quietly.** My Manuals shows a line beside a book that is older than, or the same as,
  a copy in a vault the phone can use, until the wearer taps OK (`ManualCopyNotice`). Never spoken
  and never shown during a job.
- **No row without a ledger entry answers.** With the switch on, a sync forgets every document in
  the vault's own manual namespace (`vault:<id>`) that its ledger does not list, after the ledger
  is saved. Headless tests for the three P0 cases (unreadable ledger, ingest killed part-way,
  uninstall without a store then reinstall) and for the namespaces it must never touch.
- **The eval.** `RETRIEVAL_EVAL_REVISIONS=1` orders copies as the app does with the switch on.

Deferred: the portal side of the pin (not in this repository); the company catalog sync carrying
`pinned` end to end; one work across vaults at retrieval (the job searches its own vault and My
Manuals its own books; across vaults only the My Manuals note); the licensed measurement and a
phone run.

**Measured (2026-12-07, Mac runner, `RETRIEVAL_EVAL_REVISIONS=1`).** P0's 24 two-edition
questions, both editions of the code book loaded. The parser read an edition number with a month
and year off one book and a month and year off the other, and ordered them.

| Two copies loaded as | Model | Superseded passages sent, unasked: before | After |
|---|---|---|---|
| Titles without a year | Search-trained | 63 of 125 | **0 of 122** |
| | Contextual | 60 of 125 | **0 of 122** |
| Titles that carry the year | Search-trained | 0 of 122 | 0 of 122 |
| | Contextual | 0 of 122 | 0 of 122 |

hit@1 on the titles-without-a-year case went from 9 to 18 of 24 (search-trained) and 11 to 18
(contextual): the old copy no longer leads. The ten ordinary keys with revisions read are the
baseline to the question on both models (243 / 254 / 10 / 63 and 214 / 224 / 21 / 57), the
44-manual refrigerator vault included, so reading revisions groups nothing it should not there.

The first run failed, and both faults were found only on the real books. Text rebuilt page by page
from the store joins a footer to the line before it, so no line repeated and the footer's date was
never read: a manual already on the phone is now read from its chunks as stored
(`PrintedRevision.read(chunks:)`). And two copies whose printed revisions could not be compared
lost the order their title years gave them, which made the recognised case worse than before: the
title years now decide where the printed revisions cannot.

Not met: "two copies in different vaults" at retrieval. One lookup searches one source, so across
vaults only the My Manuals note applies. The measurement above is two copies in one vault.

Built and tested 2026-12-08: Debug and Release simulator builds, and 368 test classes (4,358 tests,
none failing) covering the manual, vault, citation and guard suites.

Known gap: a company catalog row that changes only `pinned`, with the same revision, is not applied,
because manuals are staged by comparing revisions. It goes with the portal side of the pin.

**Tried on a phone (2026-12-17), and it did nothing there.** The same 24 questions and the same two
Markdown copies with no year in their titles, imported on an iPhone Air (main at build 853,
contextual embedder) through the developer's phone run, once with the switch off and once on.
Both runs sent the old edition 61 of 125 times unasked, on all 21 questions that did not ask for
it, with hit@1 12 and hit@4 21 of 24: the switch changed nothing. The phone had read an edition
number off one copy and nothing off the other, and copies that printed different kinds of thing
are not ordered. The Mac had read a month and year off both. The cause: a fresh import read the
revision from the extracted text split at page breaks, and Markdown, plain text and EPUB have none,
so the import saw one page, read only its first 6,000 characters, and no footer could repeat. The
Mac runner, like the backfill, reads the stored chunks, where the footer repeats chunk after chunk.
PDFs carry their page breaks and were not affected. The rewrite arm did not run (the dev build had
no cloud model), and P4 is measured on the words as said.

Fixed 2026-12-17: a manual with no page breaks is read from its stored chunks at import
(`VaultImporter.printedRevision(of:chunks:)`), and a ledger entry that read such a manual as one
page (no page count, not marked `printedRevisionReadByChunks`) is read again from its chunks once,
at the next sync with the switch on, without re-indexing. Tested headlessly on a synthetic manual
dated only in its footer.

**On the phone again with the fix (2026-12-17, same phone, same 24 questions, switch on).** A copy
of the vault imported fresh read a month and year off both books from their chunks and sent the old
edition **0 of 122** times unasked, with hit@1 12 → 18 and hit@4 21 of 24: the Mac's numbers. The
copy already installed was not read again and still sent 61 of 125: the run only searches it, and a
custom vault is synced again only when it is imported again (a company vault when its update
arrives), so the re-read reaches it then, the same reach as the backfill had.

### P5 — Diagram pages described when a vault is published

Not on the phone. In the vault publishing tooling (Plans LV and LW), add an optional step that
writes a short description and keyword list for each page classed as a diagram, stored in the vault
as that page's searchable words. The phone keeps showing the page through `manual_figure`.

**Decision:** which model writes the descriptions, and that a person reviews them before signing.

**Done when:** on a vault with described diagrams, questions whose answer is a diagram page reach
the top four more often, measured on a local key of at least 20 such questions.

#### What P5 built and measured (2026-12-09, on the Mac; no app change)

**Built.** `Scripts/describe-diagram-pages.py`, a Mac-side publish step with three commands:

- `candidates` lists a document's diagram pages: a page the extractor tagged as a drawing, a page
  carrying a picture, or a page with under 400 characters of text.
- `describe` renders each candidate page and asks a vision model for a JSON reply: whether the page
  is a drawing, a description of at most 80 words, and at most 20 keywords. It sends nothing without
  `--send-pages`, reads the key from a file named on the command line (never from the environment
  or an argument), refuses a key file or work folder inside a git tree, and resumes from what it
  has written (`--shard K/N` splits the pages across processes).
- `write` writes the vault. Each PDF document ships as its extracted text (`file`) with the PDF as
  `source`, the format the app already reads (Plan LW Route C), so the phone indexes the text and
  `manual_figure` still shows the page. Each description is written after the page's own text as
  that page opened again (`Page N`, then `Drawing on this page: …` and `Keywords: …`). The chunker
  then makes it a prose passage cited at the drawing's page, so meaning search reaches it, while
  the drawing's labels stay a diagram passage reached by exact words. `--without-descriptions`
  writes the same vault without them, so the comparison has one variable.

There is no setting on the phone: a vault carries descriptions or it does not. Unit tests cover the
step's pure parts (page split, candidates, reply cleaning, placement, manifest) and run in the
eval-harness CI job. A chunker test pins how a described drawing chunks.

**Run.** The public quality set's five vaults only (licensed manuals stay off the cloud), with the
middle-tier cloud model (Sonnet 5.5) at low effort. Of 1,186 candidate pages, 924 were drawings and
were described and 262 were not; none failed. About 3.96 M input and 0.25 M output tokens, about
$10.40, roughly 1 cent a page.

**Key.** A local key of 30 questions whose answer is one diagram page, across the five vaults,
written from the page images before any description existed. All 30 answer pages were described.

**Diagram key (30 questions), search-trained embedder with the job's unit:**

| | hit@1 | hit@4 | hit@6 | hit@10 | hit@20 | hit@30 | hit as sent | in-scope refused |
|---|---|---|---|---|---|---|---|---|
| Without descriptions | 3 | 4 | 8 | 9 | 11 | 14 | 7 | 2 |
| With descriptions | 7 | 20 | 25 | 26 | 27 | 29 | 23 | 0 |

Paired: hit@4 +16 / −0, hit@1 +6 / −2. Of the 20 hits in the top four, 9 come from a passage that
holds a description.

**Public quality set (110 questions, the answers are mostly text):**

| | hit@1 | hit@4 | hit@6 | hit@10 | hit@20 | hit@30 | hit as sent | in-scope refused | out-of-scope refused |
|---|---|---|---|---|---|---|---|---|---|
| Without descriptions | 25 | 49 | 63 | 71 | 81 | 86 | 51 | 14 | 9 of 25 |
| With descriptions | 34 | 62 | 77 | 84 | 95 | 97 | 66 | 12 | 9 of 25 |

Paired: hit@4 +17 / −4, hit@1 +10 / −1. Of the 63 hits in the top four, 13 come from a passage
that holds a description; most of the gain is text pages rising because a described neighbour
page now matches the question's words. Passages sent per question 4.7 → 5.0, characters about
2,860 → 3,020.

The vault written without descriptions measures the same as the original PDF vault (hit@4 49, one
question gained at hit@30), so the format change is neutral. The ten local keys and the supersession
questions are unchanged by construction: no app or eval code changed and their vaults are not
described. Out-of-scope refusals hold at 9 of 25; the supersession metric is not measured on these
single-edition vaults.

**Caveats.** The diagram key was written by the agent that ran the trial, from the page images and
before any description existed; a key written by someone else would be stronger. The
descriptions are unreviewed model output, and a wrong one would be cited at the right page with
wrong words beside it.

**Still open.** Which model writes the descriptions in production (an office-side local vision
model or the company's cloud model) and the human review before a vault is signed. **Next:**
measure a local vision model on the same 1,186 pages and the same two keys, so licensed manuals
can be described without leaving the office. The office side is not built.

#### Local vision models measured (2026-12-10 and 11, on the Mac; no app change)

**Built.** `describe` takes `--backend mlx --model <folder>`: a vision model run on the Mac through
`mlx-vlm`. The package is imported on that path only, so the CI tests run without it. The model
must already be a folder on disk, nothing is downloaded, and the backend refuses a key file, so no
page leaves the Mac. It asks the same question as the cloud path and adds one line asking for the
JSON object, because a local model's reply has no enforced schema. It reads the first JSON object
in the reply. A page that is not a drawing may come back as `{"drawing": false}` alone. `write` is
unchanged. Each page's line also records its seconds, MLX's peak memory, and the process's physical
footprint (the measure iOS's memory limit counts, Metal buffers included), both current and at its
peak, plus its peak resident size. `--long-edge` renders pages at another size, `--cache-limit-mb`
caps MLX's buffer cache as the app does (20 MB), and `--only` limits the pages. Pure parts are
tested.

**Run.** On a 16 GB M1 MacBook Air (fanless), against the same 1,186 candidate pages, the same
vaults, the same sweeps and the same eval source as the cloud run. Greedy decoding, the cache capped
at 20 MB. Three models, one at a time, each one's weights deleted before the next was downloaded:

- **Gemma 4 E2B (4-bit)**, the app's 8 GB-phone model: every page, rendered at 1,568 px.
- **Gemma 4 E4B (4-bit)**, the app's 12 GB-phone model. Stopped by the owner after 218 pages
  (every key answer page and the first of the rest) as too big for the phones the app targets.
  Partial: no vault, no sweep. Its cache was not capped.
- **Qwen3-VL 8B Instruct (4-bit)**, an office-class model: every page, rendered at 1,024 px. At
  1,568 px it took 55 s a page against 31 s at 1,024 px on the 30 key answer pages, with the same
  quality check, so the full run used 1,024 px.

**Diagram key (30 questions), search-trained embedder with the job's unit:**

| | hit@1 | hit@4 | hit@6 | hit@10 | hit@20 | hit@30 | hit as sent | in-scope refused |
|---|---|---|---|---|---|---|---|---|
| Without descriptions | 3 | 4 | 8 | 9 | 11 | 14 | 7 | 2 |
| Cloud (P5) | 7 | 20 | 25 | 26 | 27 | 29 | 23 | 0 |
| Gemma 4 E2B | 5 | 12 | 15 | 18 | 20 | 24 | 13 | 1 |
| Qwen3-VL 8B | 8 | 20 | 23 | 26 | 26 | 28 | 21 | 1 |

Paired at hit@4: E2B +9 / −1 against no descriptions and +2 / −10 against the cloud's. Qwen +16 /
−0 against no descriptions and +4 / −4 against the cloud's. At hit@1: E2B +2 / −0 and +3 / −5; Qwen
+6 / −1 and +3 / −2.

**Public quality set (110 questions):**

| | hit@1 | hit@4 | hit@6 | hit@10 | hit@20 | hit@30 | hit as sent | in-scope refused | out-of-scope refused |
|---|---|---|---|---|---|---|---|---|---|
| Without descriptions | 25 | 49 | 63 | 71 | 81 | 86 | 51 | 14 | 9 of 25 |
| Cloud (P5) | 34 | 62 | 77 | 84 | 95 | 97 | 66 | 12 | 9 of 25 |
| Gemma 4 E2B | 29 | 56 | 72 | 79 | 90 | 92 | 60 | 14 | 9 of 25 |
| Qwen3-VL 8B | 32 | 58 | 72 | 80 | 93 | 93 | 60 | 12 | 9 of 25 |

Paired at hit@4: E2B +8 / −1 against no descriptions and +5 / −11 against the cloud's. Qwen +11 /
−2 and +4 / −8.

**Pages, time and memory:**

| | drawing | not drawing | failed | drawing flag agrees with cloud | seconds a page, median / p90 | MLX peak | physical footprint peak | footprint between pages | peak resident |
|---|---|---|---|---|---|---|---|---|---|
| Cloud (P5) | 924 | 262 | 0 | — | — | — | — | — | — |
| Gemma 4 E2B | 670 | 514 | 2 | 920 of 1,184 (258 the cloud drew, E2B did not) | 7.3 / 10.3 | 4.4 GB | 5.1–5.15 GB | 4.1 GB (max 4.4) | 3.2 GB |
| Gemma 4 E4B, partial (218 pages) | 165 | 44 | 9 | 194 of 209 | 12.8 / 17.9 | 6.1 GB | 7.5–7.9 GB | — | 3.8 GB |
| Qwen3-VL 8B | 882 | 304 | 0 | 1,130 of 1,186 (49 the cloud drew, Qwen did not) | 41.0 / 68.5 | 7.4 GB | 7.2–7.8 GB | 6.3 GB (max 6.8) | 3.8 GB |

E2B's two failures hit the 600-token reply cap. E4B's nine failed before the parser accepted
`{"drawing": false}` alone. Its replies were not kept, so this is likely but not shown. Qwen's 70
replies of that shape were read again from the stored reply after the fix, without asking the model
again. Whole runs: E2B 2.5 h, Qwen 15.7 h. Qwen's full-run median, 41 s, is above its 31 s trial,
probably because the fanless Mac slowed under a 15-hour load. Loading E2B alone peaks at 4.5 GB of
footprint and settles at 4.25 GB. Describing a page adds about 0.8 GB at the peak.

**Image size.** The Gemma 4 processor gives a page image a fixed 280 tokens whatever its size, so
for E2B a 1,568, 1,024 or 768 px render changes nothing: footprint peak 5.0 GB at each, the same
prompt tokens, and the same quality check (kind agrees 22, 23 and 22 of 30). Qwen spends tokens by
pixel area: at 1,568 px the MLX peak was 6.9 GB and the footprint peak 7.4 GB; at 1,024 px they were
6.6 GB and 7.1 GB, at the same quality.

**Quality check against the cloud's descriptions** on the diagram key's 30 answer pages, which the
cloud described as drawings. Counts only. "Kind agrees" means the first sentence names the same kind
of drawing (wiring, piping, exploded view, dimensions, board, flow chart, display, installation
step), read by keyword. "Labels" is the share of the cloud's keywords whose words all appear in the
local description or keywords.

| | described as a drawing | kind agrees | half or more of the cloud's labels | none of them | median share of the cloud's labels |
|---|---|---|---|---|---|
| Gemma 4 E2B | 29 | 22 | 8 | 1 | 0.35 |
| Gemma 4 E4B (partial) | 26 | 20 | 2 | 4 | 0.19 |
| Qwen3-VL 8B | 30 | 26 | 13 | 0 | 0.43 |

**On a phone (estimates, not measured).** The app's catalog lists E2B for 8 GB phones at "about
4 GB in use" and E4B for 12 GB phones. E2B describing a page peaks at about 5.1 GB of footprint,
about 1 GB over that figure. Between pages it sits at about 4.1 GB, which matches the figure. The
extra is the image's prefill, and a smaller render does not reduce it. Whether an 8 GB phone's
per-app limit leaves room for 5.1 GB plus the rest of the app is not measured; it is at best tight.
A 12 GB phone has room. E4B's 7.5–7.9 GB is beyond what the app targets, so it was stopped. About
47% of these manuals' pages are candidates, so a 100-page manual has about 47. At the Mac's 7.3 s,
and assuming a recent iPhone takes one to two times the M1's time, that is about 6 to 12 minutes,
in the foreground only (Metal is refused in the background), and longer if the phone heats.

**Reading.** Qwen3-VL 8B matches the cloud on the diagram key (hit@4 20 and 20, +4 / −4 between
them) and comes close on the public set (58 against 62), with no page sent anywhere. At 31–41 s a
page on a 16 GB fanless Mac, a 100-page manual's candidates take about 25–35 minutes, a batch job
for the office before signing. E2B gets about half the gain (diagram key 12, public set 56). It
misses many drawings outright: 258 pages the cloud described, E2B called not a drawing. Its memory
peak is above the 8 GB-phone budget the app states.

**Still open.** The office runs Qwen3-VL 8B or the company's cloud model. The person's review before
signing stays either way. Describing on a solo user's phone is not recommended as it stands. If it
is tried, it needs a device run of E2B's memory peak on an 8 GB phone, and a smaller image budget
(Gemma 4 can spend fewer tokens on an image; untested here) to see whether quality survives. The
office side is not built.

### P6 — Symptoms ask before they search

A turn that describes a symptom without a model, a fault code or a component gets one clarifying
question, or the matching procedure, before retrieval. Build the classifier as a pure function over
the turn's words and the job's known unit. Reuse Plan KG's symptom key (3 of 12 today).

**Done when:** the symptom key is reported before and after, counting a correct clarifying question
as a pass, and no question in the other keys is wrongly sent to a clarifying question.

**What P6 built (2026-12-09).** Headless; nothing here has been run on a phone yet.

- `SymptomClarifier` (pure, `Services/Vault/`): reads a turn's words. A symptom (a state such as
  warm, leaking, a noise, frost, tripping; or a function negated: "isn't cooling", "won't start")
  with no anchor gets `.ask`, else `.search`. An anchor is any code-like token or number (a model,
  a fault code, a reading) or any word it does not know as symptom talk, filler or the appliance
  itself, which it takes for a part. So it is narrow on purpose: a turn naming anything is searched
  as before. A page request is never clarified.
- **The job's unit is never a reason to ask.** It changes only the question: with no unit on the
  job and no model in the words, the model is asked for the nameplate too; with a unit, never. A
  code mentioned without its value ("an error code is flashing") asks for the code.
- **Or the matching procedure.** When exactly one of the vault's procedures carries the symptom's
  stem in its title ("leaking" and a leak check), the model is told to offer it with
  `procedure_runner` instead; two matches are a question, not a guess.
- **One question, not a loop** (`SymptomClarifier.asks`): the turn after one that asked is searched
  whatever it says, and the asking turn is kept as what the job is about (`JobSearchContext`), so
  the answer's search can carry the symptom beside it. A tool round's rebuild of the asking turn
  asks again; a turn is its id and its words, since a live mode keys turns by the minute.
- **Where it hooks in:** `FieldSessionService.manualPassagesContext`, before the search, through
  `symptomClarification(turn:)`, only on a question or a description and never while a procedure
  is running. The block it returns stands in for the passages and tells the model to ask one short
  question, in the conversation's language, and to name no cause or check yet. No model call, no
  network, no new screen text. Live hints are unchanged.
- Behind `Config.manualSymptomClarify`, on by default since 2026-12-27 (`-manualSymptomClarify '<false/>'`
  turns it off for one launch). Owed: a phone run.

**Measured (2026-12-09, Mac runner, search-trained model, `RETRIEVAL_EVAL_SYMPTOM_ASK=1`).** No key
file for Plan KG's 12 symptom questions was found, so a local key of 12 symptom questions was
written against the refrigerator vault: 10 with the job's unit given, 2 without; 8 name no part and
no code (a clarifying question is the right first response), 4 name a part. The switch only counts:
it changes no retrieval, and the ten keys' hit@4 is the baseline's 243 of 331.

| Key | Questions | Sent to a clarifying question | Wrongly | Passing before (hit@4) | Passing after |
|---|---|---|---|---|---|
| Symptom key, job's unit applied (`RETRIEVAL_EVAL_MODELS`) | 12 | 8 | 0 | 2 | **9** |
| Symptom key, no unit applied | 12 | 8 | 0 | 0 | **8** |
| The ten other keys | 438 | 0 | **0** | | |

- With the unit applied as a job applies it (Plan KG P4's assigned documents), the search alone
  reaches the top four on 2 of 12, against KG's 3 of 12 on the phone's text; without it, 0.
- **Asking costs one hit.** Of those 2, one is a question that now asks first: its search had found
  the page. The other names a part and is searched as before. The remaining 3 that name a part miss
  the top four: P6 does nothing for them, and the manuals' words remain the limit (Plan KG).
- **Read with care.** The key's `clarify` marks and the classifier follow the same rule (no part,
  no code), written by the same hand, so 8 of 8 is agreement with the rule, not proof that a
  question helps. Whether the answer to the question finds the page is the phone run's to show.
- Of the ten keys' 438 questions, 46 carry a symptom word; every one names a part, a model, a code
  or a reading, and is searched.

Tests: `SymptomClarifierTests` (invented phrasing, models, codes and procedures), and the switch
defaulting off.

### P7 — A gate in CI and counts from the field

1. A small manual written for the repository (original text, no licence), with about 40 questions
   including 10 out-of-scope and 5 false-premise. CI runs the eval on it and fails below a recorded
   floor. This is a tripwire for regressions, not a measure of quality.
2. The support report gains counts, never text: lookups, refusals by reason, second misses in a
   turn, and lookups answered from an older edition.

**Done when:** CI fails on a deliberately broken retriever, and the counts appear in a support
report from the simulator.

#### What P7 built (2026-12-09)

**The gate.** `Scripts/retrieval-eval/ci-gate.sh`, run by CI's `eval-harnesses` job after the
compile check (job timeout 10 → 15 minutes, the step 5). It runs the Mac retrieval runner over
`Scripts/retrieval-eval/fixtures/ci-gate/` and exits 1 below the floor in `minimums.json`. About
25 seconds on a Mac, compile included.

- **The manual** is a service manual for a fictional heat pump water heater, written for the
  repository; no brand, model or value in it is real, and nothing was modelled on a licensed
  manual. Eleven pages: safety, clearances and the condensate drain, the sequence of operation and
  defrost, modes and set point, a fault-code list (F01–F09, A11, A12), clearing faults and the
  service menu, a controller wiring page marked as a drawing, specifications, the yearly service
  procedure, draining, replacing the sealed module, warranty. Two editions, 2025 and 2023, which
  differ only in the maximum water temperature (70 °C against 65 °C). The files are `.txt` so the
  workflow's `**.md` path filter never skips a change to them.
- **The key**, `answers.jsonl`: 42 questions. 32 scored, of which 5 are false-premise (a new
  optional `falsePremise` mark: the question rests on something the manual contradicts, and its
  pages are the ones that correct it) and 1 asks for the 2023 edition (`asksOlder`); 10 out of
  scope.
- **The embedder in CI is `hash-bow.512`** (`RETRIEVAL_EVAL_EMBEDDER=hash`, `HashEmbedder.swift`): a
  bag of words hashed into 512 signed buckets, unit length. A hosted runner has no downloaded model
  (the search-trained model needs its package and a Python tokenizer), and Apple's sentence model is
  an operating-system asset that can change with a runner image, so a floor recorded on it could
  move with no change to the retriever. The hashed vectors are plain arithmetic. The evidence gate
  it runs under is the sentence model's shipped rule (`RetrievalEvidencePolicy.default(for:
  "nl-sentence.en")`), so the shipped lexical criterion and full-match floor are what refuse. Its
  numbers say nothing about how well the shipped models retrieve.
- **Built at `-Onone`** (`RETRIEVAL_EVAL_OPT`), as the compile check builds it, locally and in CI.
- **The result and the floor.** Five local runs, identical each time:

  | | Result | Floor (`minimums.json`) |
  |---|---|---|
  | hit@1 | 20 of 32 | ≥ 19 |
  | hit@4 | 23 of 32 | ≥ 22 |
  | Out-of-scope refused | 10 of 10 | ≥ 9 |
  | False-premise hit@4 | 3 of 5 | ≥ 2 |
  | In-scope refused | 4 | ≤ 5 |
  | Superseded passages sent, unasked | 0 of 62 | ≤ 0 |

  The floor also names the embedder and the key's size; a run on another embedder or another key is
  refused rather than compared. The 9 misses read with `RETRIEVAL_EVAL_DETAIL=1`: 4 refused (the
  bag of words shares too few terms with the page) and 5 answered from neighbouring pages; 8 are
  ranking misses, 1 a recall miss. That is the embedder, not the retriever.
- **A broken retriever fails it.** Three throwaway changes, none committed:
  - `VaultRetriever.retrieve` dropping its top passage: `Scripts/retrieval-eval/ci-gate.sh` exit 1,
    hit@1 13, hit@4 13, false-premise 1 (three floors failed).
  - The same returning its passages in reverse order: exit 1, hit@1 12 (hit@4 unchanged at 23, as
    it should be).
  - The evidence gate loosened to the bare similarity floor (`RETRIEVAL_EVAL_GATE=floor`): exit 1,
    out-of-scope refused 1 of 10.

  Unchanged code: exit 0.
- **A change that moves the numbers on purpose** records its new result in `minimums.json` in the
  same pull request, one question below, and says why (`Scripts/retrieval-eval/README.md`, "The CI
  gate").

**The counts.** `ManualLookupTally` (pure) and `ManualLookupRecorder` (the app's one, in memory,
since the app started), `Services/Vault/ManualLookupTally.swift`. The support report's phone lines
gain one, after the document languages, in technical details and full reports alike:

```
Manual lookups: 4 (turn 2, tool 2) · answered 1 · refused 3 (noPassage 2, otherMachine 1) · second misses in a turn 1 · answered from an older edition 0
```

- **Lookups**, by where they came from: `turn`, the passages searched for a turn
  (`FieldSessionService.manualPassagesContext`), counted on the turn's first build only, so a tool
  round's rebuild is not a second lookup; `tool`, each `manual_lookup` call (`ManualLookupTool`).
- **Refusals by reason**, from the sentence the outcome carries, read after the passage budget
  (`VaultRetriever.boundedOutcome`) so evidence too long to send counts as the refusal it becomes:
  `noPassage` (the evidence gate), `modelPageOnly`, `didNotFit`, `otherMachine` (the scope check,
  before any search), `other`.
- **Second misses in a turn**: a `manual_lookup` miss after another in the same turn, from the
  existing per-turn miss count (`noteManualLookupMiss`).
- **Answered from an older edition**: an answered lookup with a passage from a copy that does not
  answer by default in the vault's editions (`DocumentEditions`, title years or P4's revisions,
  whichever is on): an older edition the turn asked for, or a newer one a company's pin set aside.
- Counts and case names only: never a question, a passage, a page or a manual's name.
  `TechnicalReportGuardTests` lists the new fact, and `TechnicalDetailsTests` places the line.
- **No setting.** The counts change nothing the wearer or the model sees; they are diagnostics, read
  only by the report. The plan's rule puts new behaviour behind a flag, and this is not behaviour.

**Tests.** `ManualLookupTallyTests` (the line, the reasons, the budget refusal, older editions, and
the line in a support report's technical section built from the report fixtures with lookups
recorded through the recorder: the simulator proof is this unit test, not a report sent from the
app's screen); `DocumentEditionsTests.testLookupsAreCountedForTheSupportReport` (the wiring: per-turn
lookups counted once per turn, an older-edition answer, two tool misses in one turn giving one
second miss). Built and tested 2026-12-09: Debug, 214 tests in 12 classes passed (3 skipped, the
local-vault evals), the report, privacy-log and retrieval suites included; Release simulator build
succeeded.

Owed: the first CI run of the gate on a hosted runner, which confirms the floor holds there (the
hashed embedder should give the same numbers; if not, the floor is re-recorded from that run); and a
report from a phone with real lookups in it.

## Order and dependencies

P0 first. P1 and P2 next, in either order. P3 only after both. P4 after P0. P5, P6 and P7 are
independent of the rest and of each other.

## Not in this plan

Graph retrieval over manuals, page-image search, semantic or proposition chunking, and reading chart
values (Plan LX).

## Owed after the build

A phone run for each shipped phase (latency per turn, a re-index if P1 changes chunk size), and a
catalog sync for any new screen text.
