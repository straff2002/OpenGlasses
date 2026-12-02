# Plan MV — Manuals a Small Model Can Use

**Status:** 🚧 Drafted 2026-11-21 · all 10 decisions taken as recommended by the owner, 2026-11-21 · **P0 built 2026-12-01, merged 2026-12-02** ([#1317](https://github.com/straff2002/OpenGlasses/pull/1317)): the headless core, its tests, the facts fixture and the regenerated corpus (see [P0 as built](#p0-as-built-2026-12-01)) · **P1 built and merged 2026-12-02** ([#1325](https://github.com/straff2002/OpenGlasses/pull/1325)), tested in a simulator and on CI, with no phone check yet, behind `Config.manualFactsEnabled`, off by default (see [P1 as built](#p1-as-built-2026-12-01)). It has eight questions for the owner · **P2 built and merged 2026-12-02** ([#1332](https://github.com/straff2002/OpenGlasses/pull/1332)), tested in a simulator and on CI, with no phone check yet, behind the same switch (see [P2 as built](#p2-as-built)): facts and cards from a vault's imported manuals, a table cache, "which one should I use?" when sources disagree (owner, 2026-12-02), and `facts.json` annotations with their authoring · **P3** has a checklist for the next TestFlight build (see [P3 checklist](#p3-checklist-for-the-next-testflight-build)); the device pass is owed

The owner wants Field Assist to run on a downloaded model (Gemma 4 E2B, a Qwen-class 1.5–4B, 4K–8K
windows) so that cloud AI costs fall: "i want local, how can we break down manuals to be easier to
use for local?" [Plan MQ](MQ-local-model-tool-harness-and-qualification.md) fixes the tool harness and
found that the Lennox example vault's job context alone is 7.8k–10k tokens, more than any catalog
model can hold. MQ P1 replaces that block with a compact job tier, and the model then reaches manual
content only through tools.

This plan decides what those tools hand back. **The app reads the manual; the small model doesn't.**
A 2B model is good at understanding the question, picking the lookup and phrasing a short answer. It
is bad at choosing the right row from a big table and at copying numbers exactly. So the manual is
broken down once, ahead of time, into typed facts the app finds and speaks itself, and short cards
for the prose, until the model has almost nothing to read.

## What happens today (read from the code, 2026-11-21)

1. **The whole core rides every turn, on every provider.** `FieldSessionService.promptContext` calls
   `VaultPromptBuilder.promptContext`, bounded by `VaultPromptBuilder.referenceByteLimit`. That is
   `VaultValidator.coreBudgetCharacters` (32,768 characters) for every provider but ChatGPT, `.local`
   included. A file named `safety` is never omitted. MQ's `FieldAssistContextAuditTests` measured the
   result on the Lennox vault: 7,792 tokens with a job open, against a 3,456-token prompt budget on a
   4K model (`LocalModelBudget.promptBudget`).
2. **A vault's own tables are text to the model, not lookups.** `table_lookup` (`TableLookupTool`)
   resolves only against `DocumentStore.storedTables`: tables `TableExtractor` / `PDFTableReader`
   pulled from a loaded PDF at import (Plan JJ), plus photographed manuals (Plan JN). The pipe tables
   in a core file, such as the five in `service_values.md`, are never sources. The example vault's
   manuals are not committed, so there `table_lookup` answers `.noTables` and the manifold table
   reaches the model only as markdown inside the core block.
3. **Typed structures already exist, without conditions or scope.**
   - `ManualTable` (`Services/Vault/TableExtractor.swift`) holds rows by header path, cells with
     `value`, `unit` and footnote `markers`, each row's printed page, notes, and the uncertainty of
     a cell read from a picture.
   - `TableRowPassage` writes one searchable sentence per row.
   - `TableLookup.resolve` never interpolates. It returns both rows when a number falls between
     them, and asks when the words fit more than one row, column, table or book.
   - `VaultModelIndex` reads every model spelling from `##` headings. `VaultPartsIndex` reads
     `| Part | Description | Fits | Supersedes |` tables. Both are pure over the core text, and
     both are empty for a vault without the convention.

   None of these knows that a row is "low fire, natural gas, 090XV60C only". JJ decision 1 says an
   extracted table is derived on the phone from the organisation's own PDF and never shipped in a
   pack, export or link.
4. **The unit on the job scopes passages, not rows.** `equipment_lookup` and the nameplate read set
   `FieldSessionService.activeEquipment` (`EquipmentIdentity`). `equipmentScope(turn:)` refuses
   passages about a machine the vault isn't for. Nothing removes the rows of a table that don't
   apply to the unit, so a 090XV60C job still gets all four manifold rows. The row a small model
   gets wrong is "Low, all models except 090XV60C" against "Low, 090XV60C natural gas".
5. **Passages are already card-sized, but not self-contained.** `DocumentChunker` packs to 700
   characters (900 at most) with 100 of overlap, about 175–225 tokens, and `VaultRetriever` hands
   over 4 (`Request.limit`). A passage keeps its `section`, but a chunk can start mid-section on
   overlap. Units stay as printed ("in. w.c.", "SM p.67"). `ManualReadingCheck` (MQ P0) exists;
   MP's `ManualPassageFitter` doesn't.
6. **No Field Assist answer works without a model.** `OfflineKeywordRouter.route` serves the time,
   timers, notes, parking, objects and step count. `fieldToolHints` only orders the tools offered
   (MQ P0). With the phone locked no Metal model runs (Plan GE's ladder), so every manual question
   is held.
7. **Authoring covers codes, models and symptoms, not values.** Plan LW built:
   - `FaultCodeProposals` from `TableExtractor` tables;
   - `PromptKit` and `PastedDraftParser` (`Tools/LicenceIssuance/VaultDrafts.swift`) for
     bring-your-own-model drafts;
   - `DraftRowCheck`, which checks every pasted row against the manual's page text on the phone;
   - `TradeTemplate` in the core package.

   No layer exists for service values or their conditions. LW decision 2: the app drafts with no
   model of its own.
8. **The corpus parses the vault a second time.** `Scripts/local-tool-eval/generate-corpus.py` has
   its own markdown table reader (`sections`, `tables`, `table_passage`). It also scripts `reading`
   results that name the manual's range ("inside it"), which the shipped `ReadingTool` never does.

## Design

### 1 · Facts as typed records

A **`ManualFact`** is one value cell of one table row:

| Field | Example |
|---|---|
| `quantity` | manifold pressure |
| `conditions` | firing rate = low · fuel = natural gas |
| `scope` | models 090XV60C · or all models except 090XV60C · or unread |
| `value` | range 0.30–0.85 (or a single value, or a word such as "manual reset") |
| `unit` | `in. w.c.`, spoken "inches of water column" |
| `source` | file `service_values.md`, table "Table 39", document "Service Manual", page 67 |
| `row`, `column` | the header paths as printed, kept for the read-back and `show_source` |

Facts are **built from `ManualTable`**, never beside it. P0 adds a `CoreTableReader` that turns a
core file's pipe tables into `ManualTable`s (in memory, a new `Source` case for the vault core,
never stored in `doc_tables`). `FactReader` then turns any `ManualTable` row and column into facts,
whether it came from a core file, a PDF or a photographed page. So `TableLookup`, the row passages
and the uncertainty rules stay the one implementation.

`FactReader` reads conditions and scope from the row and column headings through the vault's
vocabulary (§4), deterministically:

- "Low, all models except 090XV60C" → firing rate low, scope all but 090XV60C;
- "Manifold, natural gas" (column) → quantity manifold pressure, fuel natural gas;
- "-090XV36C/48C" → 090XV36C and 090XV48C, read against `VaultModelIndex`;
- "-090" → the three models in the 090 input group.

A heading it can't read leaves the fact's scope **unread**. An unread fact is never hidden by
scoping; it is given with its row label read out as printed. Citations come from the section
heading ("TABLE 39 SM p.67, TABLE 35 II p.64") where the vault writes them that way, and fall back to
the file and heading, as the vault's `source_attribution_format` does today.

Worked example, `service_values.md`'s manifold table:

- High fire · natural gas · all models → 3.0–3.8 in. w.c. (Table 39, SM p.67)
- Low fire · natural gas · all models except 090XV60C → 0.40–0.95 in. w.c.
- Low fire · natural gas · 090XV60C → 0.30–0.85 in. w.c.
- Low fire · LP · 090XV60C → 1.2–2.8 in. w.c.

The section's nameplate line ("3.5 in. w.g. natural … at maximum input") is a different quantity
(manifold pressure, nameplate) and stays a separate fact, so "what's the manifold pressure" on high
fire never mixes the two.

The same reader covers diagnostic codes (code → meaning, action), parts (`VaultPartsIndex`'s rows
become facts with `fits` read as scope), clearances, timings and model and size codes. A code
table's "value" is its meaning and action text, said as written.

### 2 · Scoped to the unit on the job

`FactScope.applies(to: EquipmentIdentity?)` answers **applies / excluded / unread**. A lookup drops
only the excluded facts. With the 090XV60C on the job, "low fire manifold" has one natural-gas
answer. With no unit known, a question whose facts differ only by model gets the question back
("Which model is it?"), the same as `TableLookup`'s `.ambiguous` today. No model is involved in
either.

### 3 · The app speaks the fact

The model's job is to fill a lookup's arguments: what is asked, and the conditions it heard. The app
finds the fact and speaks it from a template:

> "Low fire, natural gas, on the 090XV60C: manifold pressure 0.30 to 0.85 inches of water column.
> Table 39, service manual page 67."

`FactAnswer` holds the spoken form (units and abbreviations written out from the vocabulary), the
display form (as printed) and the citation. On the local path the model does not rephrase it, so
the numbers cannot drift (decision 4). When the words fit several facts, the app asks which one
("Low fire or high fire?"), using only the conditions that tell them apart.

With facts in place, a logged reading can be compared too. "Manifold 0.6 on low fire" gets "inside
the manual's 0.30 to 0.85 range" or "below it". It never gets "OK", and never advice to adjust: the
vault's rules say the gas valve is factory set. That is the result MQ's corpus already scripts for
`reading`.

### 4 · Technician vocabulary

The words technicians say map onto fact fields:

- "inches of water", "inches w.c." → `in. w.c.`;
- "gas valve outlet" → the manifold tap, so manifold pressure;
- "the board" → integrated control;
- "propane" → LP;
- "high side" or "second stage" → high fire, where the vault says so.

Vocabulary comes from two places:

- **Trade-wide words** live in `TradeTemplate` (the core package), so every HVAC-R vault gets them.
- **Vault words** live in the vault's own optional `facts.json`, because the same phrase differs
  by vault. "Low side" is suction pressure on an air-conditioning vault and means nothing on this
  furnace, so it must never be read there as low fire.

A company layer may add words (add-only, as LR/LV layers are) and never redefines a base word.

With vocabulary and scope, `OfflineKeywordRouter` gains a Field Assist route. When a turn names one
quantity, every condition that separates its facts and an active unit, and those resolve to exactly
one fact, the fact is said with no model at all. That covers the locked phone, where no Metal model
runs. Anything less certain is held, as GE holds it today (decision 10).

### 5 · Cards for the prose

A **`ManualCard`** is one self-contained piece of prose, 100–200 tokens:

- it starts with its heading path ("Service values › Flame signal");
- its units and abbreviations are written out ("Service Manual", "inches of water column");
- it is cut at sentence or bullet boundaries with no overlap.

From a core file, `CardBuilder` makes cards at install from the `##` sections: the Lennox
"Heating sequence timings" section (837 characters, about 210 tokens, over the cap) becomes two
cards. From a manual, a card is
the existing retrieved chunk with its `section` path put in front and the vocabulary's expansions
applied. P0 measures before anything re-chunks (decision 6).

On a local reader turn the app retrieves at most two cards, and the model answers from them or says
it isn't in the manual. This is MP's reader shape: a tool-less turn that returns
`found / answer / passage / quote`, and `ManualReadingCheck` accepts it only when the quote and every
number with a unit are in the cited card.

**Safety cards ride along.** `safety.md`'s sections are already by hazard (electrical, gas,
refrigerant). A card or fact that touches gas, power or pressure (the trade template's hazard words
plus the vault's) brings the matching safety card, and **gas brings every gas card** (decision 6,
changed 2026-12-01). The manifest's `prompt_rules` stay in every
prompt.

What a 4K window holds on a reader turn (budget 3,456; the tokens are the local path's own estimate):

| Part | Tokens |
|---|---:|
| Persona, rules, the vault's `prompt_rules` | ~1,000 (to confirm on the local prompt) |
| Job tier (MQ P1) | ≤ 400 |
| Tool definitions | 0 on a reader turn (≤ 864 on an action turn) |
| Two cards | ≤ 400 |
| Safety cards | ≤ 150 for one; every gas card when gas is touched |
| History and the turn | the rest, about 1,500 |

### 6 · Procedures stay as they are

Procedures are already structured JSON run by `ProcedureRunner`, with MN's typed answers and the
no-model voice. MV changes nothing in them. A step that asks for a value the vault has facts for
can name the fact in a later plan.

### 7 · Where the breakdown happens

- **(a) Core files: on the phone, at install, deterministically.** `CoreTableReader`, `FactReader`
  and `CardBuilder` run over the merged core (base plus any company layer), as `VaultModelIndex`
  and `VaultPartsIndex` do today. They are cached by vault id, version and a hash of the core.
  Nothing new has to ship for the example vault or for a hand-authored vault.
- **(b) A customer's PDFs: on the phone, at import, from the organisation's own copy.** Facts come
  from the `ManualTable`s JJ already extracts there, and cards from the chunks. They are stored
  beside the document, like its tables, and never packed or exported (JJ decision 1, Plan FS). What
  a person adds is the part the reader can't infer. Through LW's authoring, a vault's `facts.json`
  carries **annotations only**: for "Table 39, row 'Low, 090XV60C natural gas'", the scope is
  090XV60C and the fuel is natural gas. It carries no values. Each company's phone fills the values
  from its own PDF, so a published vault (LV) ships no table content. The annotations are written
  in three ways:
  - LW's review screen proposes them, one card per table ("Table 39: 3 rows whose models I couldn't
    read. Check them?"), Keep / Edit / Skip;
  - a bring-your-own-model `PromptKit` layer has the return format
    `table | row as printed | models | conditions | page`;
  - by hand.

  `DraftRowCheck` checks every pasted row against the page. Avenkin runs no model for this
  (LW decision 2 stands; decision 5).
- **Fit with the existing plans:**
  - **LW:** a fourth authoring layer beside codes, model map and symptoms.
  - **LV:** `facts.json` is a core-side file, so it is sealed with the core, and its annotations are
    checked against `expects`.
  - **LR:** delivered like any company vault file.
  - **EG:** a pack may carry `facts.json`, never a table.
  - **FR:** when the fictional vault replaces the Lennox one, only the fixtures change; nothing in
    the reader names a manufacturer.

### 8 · The same facts generate the tests

P0's tests write the Lennox facts to a committed JSON fixture (the regenerate-and-compare pattern the
contract fixtures use). `generate-corpus.py` reads its service values, codes and parts from that
fixture instead of parsing the markdown a second time. So MQ's corpus follows the facts, and a
reader change that alters a fact fails the corpus hash check in CI. New categories:

- scoped facts: the wrong model's row must not be said;
- condition questions asked back;
- keyword-routed answers with no model;
- reader turns over cards.

## Phases (one PR each)

- **P0 — headless core.**
  - `ManualFact`, `FactScope`, `FactCondition`, `FactAnswer`; `CoreTableReader` (core pipe tables
    → `ManualTable`); `FactReader`; `FactVocabulary` (trade words from `TradeTemplate`, vault
    words from `facts.json`, with its decoder and `schema_version`);
    `FactScope.applies(to:)`; `FactResolver` (arguments plus the turn's own words → one fact,
    a question back, or nothing); the spoken, display and citation templates.
  - `ManualCard` and `CardBuilder` for core prose, and the safety-card pick.
  - The budget table as a test against `LocalModelBudget`.
  - Tests on the Lennox core:
    - every numeric cell of `service_values.md` becomes a fact, with the four manifold rows above
      exact;
    - `-090XV36C/48C` and `-090` scope as stated;
    - no excluded fact survives a 090XV60C scope, and no unread one is dropped;
    - "low fire manifold" with no unit asks for the model;
    - every code and part becomes a fact;
    - `CardBuilder` keeps every card ≤ 200 tokens with its heading path.
  - The facts fixture and `generate-corpus.py` reading it, with the corpus regenerated.
- **P1 — wired into `table_lookup` and the local path**, behind `Config.manualFactsEnabled`
  (default off).
  - Core tables become `table_lookup` sources.
  - `table_lookup` takes `what` and `condition` beside `table` / `row` / `column`. The short local
    wording goes in JD's planned `onDeviceDescription`, which isn't built yet; if it still isn't
    here, it lands with this phase.
  - A turn-scoped `FactAnswer` that MQ's `LocalToolLoop` speaks as is. How the loop learns a
    result is final is to settle here; `noteLookedUpTable` is the existing pattern for a tool
    leaving state for the turn.
  - The local job tier carries no core files: a line saying which facts and cards the vault has,
    the safety rules, and cards on reader turns (with MQ P1's job tier and MP's reader).
  - `ReadingTool`'s range comparison.
  - The `OfflineKeywordRouter` fact route.
  - `show_source` on a fact opens the cited manual page when that manual is on the phone (through
    its printed-page map), and otherwise reads the citation.
- **P2 — manuals and authoring.**
  - Facts and cards from imported PDFs' `ManualTable`s and chunks, at import and on the stored
    manuals' migration, stored beside the document.
  - `facts.json` annotations: LW's proposal card, the `PromptKit` layer with `PastedDraftParser`
    and `DraftRowCheck`, the validator's checks (a row that names no table or row in the vault's
    manuals is warned of and kept, as JJ treats chains), and the vault guide section.
  - LW's vault check gains fact questions.
- **P3 — device pass (owed, not automatable).** On a downloaded model in airplane mode, on each RAM
  tier MQ qualifies:
  - a scoped value with the unit set, and the model asked for with it unset;
  - a condition asked back;
  - a reading compared;
  - a card answer and a decline;
  - the same value with the phone locked (keyword route), and a held question;
  - **before `manualFactsEnabled` is on by default:** in a TestFlight build with it switched on, the
    unit said for manifold pressure and Delta P, against the service manual's Table 39.

  Record, through MQ P3's runner, the Field Assist group with facts on and off.

## P0 as built (2026-12-01)

Nothing in the app calls any of it: there is no flag, no screen, no new text in the catalog and no
change to a prompt.

**What the first run found.** It compiled first time. Two faults in the code were fixed, and each has
a test:

- **A heading that names a model was taken for a model.** `VaultModelIndex` lists any heading with
  something like a model number in it, so "Pressures, QX4100A only" was a second QX4100A. Neither
  could then be told for certain, and that table's values could be hidden from the real one. By the
  same route a kit's section ("Conversion kit KT2088A") could hide its values from every unit that
  might have the kit, leaving the standard value to be given alone. Only a model's own heading, with
  nothing else before its brackets, is a model in `FactModelList` now. Any heading the index lists
  still counts for saying that a unit isn't covered. `VaultModelIndex` itself is unchanged. With
  that, a title part read in full accounts for its own "only" or "except", so "Pressures, QX4100A
  only" limits its table.
- **A vault couldn't give "second stage" a meaning**, because "second" is also a unit.

One test was wrong. With no word for Delta P, the trade's words give that column the quantity its
table's title names, manifold pressure, as `partly` known. Its values are kept in case the column is
a kind of it. Tests now check that they are said under their own column and never given as manifold
pressure.

**Where it is.** `Services/Vault/Facts/` (new), plus the trade words in `TradeTemplate.FactWords`.
Only HVAC-R has words of its own. The electrical and IT templates use the general ones: common units
and hazards, and no quantities or conditions, so they can't mislabel a value.

| Type | What it does |
|---|---|
| `CoreMarkdown`, `CoreTableReader` | A core file's sections, and its pipe tables as in-memory `ManualTable`s |
| `CoreCitation`, `FactCitation` | The tables, books and pages a heading cites, and how a place is said and shown |
| `VaultFactWords`, `FactVocabulary` | `facts.json`; the trade's, the vault's and the company's words, add-only |
| `FactHeadingReader` | What one heading says, read in full or not at all |
| `FactModelList`, `FactScope` | Every spelling of every model, and `applies(to:)`: applies, excluded or unread |
| `ManualFact`, `FactCondition`, `FactValue` | One printed value with its conditions, scope, unit, notes and place |
| `FactReader` | Any `ManualTable` to facts |
| `FactAnswer` | The spoken form, the shown form and the citation, by template |
| `FactResolver` | One fact, a question back, or nothing |
| `ManualCard`, `CardBuilder`, `SafetyCards` | Prose cards, and the safety card for a card or a fact |
| `ManualFactSet` | The above over a vault's core files |

**How it stays safe.**

- **A heading is read whole or not at all.** One word, sign or footnote marker it can't place leaves
  the scope unread and drops any condition read beside it. "All other models", "090XV36C –
  090XV60C", a model the vault doesn't list, and a condition after "except" are all unread.
- **An exclusion needs a heading read in full.** A title, a row and a column are read apart. One that
  can't be read hides nothing, and doesn't undo what another one plainly says.
- **The unit has to be certain.** A fact for certain models applies or is excluded only when the unit
  is an exact listed spelling of one model, or is part of one model's spelling and no other's. A near
  match (`…60DK` for `…60CK`) is recorded by `EquipmentRecognition` against the nearest model, and
  here it is neither. A machine the vault doesn't cover gets nothing.
- **Every word of a question has to be understood.** "Nameplate", "at 8,000 feet", "not" and "the low
  side" each stop the answer, in the technician's own turn as well as in the model's arguments. A
  model that fills in "low" for "the pressure is low" gets nothing.
- **A condition that is said must be printed.** "Manifold pressure on propane" gets no value from a
  table that says nothing of fuel. The one exception is a table that splits the same quantity by that
  condition in other rows or columns.
- **What isn't clear can't be said.** An uncertain cell's fact holds no text. One uncertain row name,
  column heading or "Models" cell, a missing piece of a table, or a core row that doesn't line up
  with its header makes every value in that table unclear. The resolver then gives nothing for it.
- **Digits are kept as printed.** Nothing is rounded, filled in, interpolated or converted. `10-32`
  is left alone: a plain hyphen between whole numbers may not be a range.

**Where the code and the plan differ.**

1. **The manifold table prints no unit.** The plan's rows say `in. w.c.`, but neither the table nor
   its headings do. Taking it from nearby prose would be a guess, since a section can mention another
   pressure in another unit. The vault's words say it instead: a quantity in `facts.json` may give
   the `unit` this vault's manuals print it in, used only when nothing in the table names one. A
   company can't set it for a base quantity. `examples/vaults/lennox-slp99/facts.json` is new, for
   this, "delta p", "size code", and "low heat" and "high heat". Without it, the value is said with
   no unit. **Not checked against the printed manual:** the `in. w.c.` given for manifold pressure and
   Delta P. The same file's nameplate line says `in. w.g.`. The owner decided on 2026-12-01 that it
   is checked against the manual in a TestFlight build. That can't happen before P1, since nothing
   says a fact until then, so P1's flag stays off by default until it has been (P3).
2. **The nameplate line is not a fact.** §1 has it as a separate one, but it is prose, and facts come
   only from tables. It stays on a card, and the resolver refuses "nameplate" rather than answer
   with the table's value.
3. **The same goes for prose timings and the per-model figures**, which §1 lists as facts. In this
   vault they are sentences and bullets, so they are on cards.
4. **A part's "070 (B width)" is unread.** The model list can't say what a B width is. The "Fits"
   text is said as printed and hides nothing.
5. **`low fire manifold` with no unit asks two things.** Model and fuel both tell its four facts
   apart: "Which model is it? Natural gas or LP?" With the fuel said, it asks only for the model.
6. **An unread row is given with its label only when that's safe.** If the question named a condition
   the row doesn't print, or the column may be something narrower than the quantity asked for, the
   resolver asks with the printed headings instead.
7. **"High side" and "second stage" mean nothing until a vault says so.** They are held phrases in
   the trade's words, with "low side". Only a vault may give one a meaning. The example vault
   doesn't: its manual doesn't say that second stage is high fire.
8. **The job tier isn't capped at 400 tokens.** `LocalModelBudget.jobContextBudget` allows 864 on a
   4K window. From the committed qualification prompts for Gemma 4 E2B, by the local estimate:
   1,026 with no job, 1,455 with a job open (the vault's rules are in the job tier, not the
   persona) and 1,676 with a long one. The most safety text any of the vault's facts brings, every
   gas card and one for another hazard, is 857 tokens (item 10). With two cards that is 1,257, which
   leaves 744 and 523 of 3,456. The test checks that at least 400 is left, the floor the context
   audit uses. With the job tier at its limit it would be 309. **The owner decided on 2026-12-01 that
   P1 measures the prompt its reader really sends instead**, and that no safety card is cut. P1's
   reader is written with no persona, job tier or history.
   `testTheRealPromptFitsAFourKWindowWithEverySafetyCard` builds that prompt with the example vault's
   rules, the most safety text a question brings and two of the longest pieces, and needs them all
   to fit. **It passed on 2026-12-02.** By the reader's own estimate (bytes ÷ 3, not a model's
   tokenizer), the prompt is 2,610 tokens with two cards, 2,681 with a card and a passage, and 2,751
   with two passages, of 3,456. Each has all 8 safety cards (1,179 tokens) and both pieces, so at
   least 705 is left and nothing is cut. That is for the example vault only: a vault with longer
   safety sections takes more.
9. **A card keeps a list item or a paragraph whole when it fits.** Cutting every item between its
   sentences would put "They are factory set" on a different card from "Do not attempt to adjust".
10. **A hazard's section doesn't fit one safety card.** The gas section makes several, so the owner
    decided on 2026-12-01 that **every gas card that applies is included**. `SafetyCards` gives each
    card of each safety section whose heading names gas, and the closest card of the hazard named
    most when that isn't gas. Any other hazard still brings one card. Gas is marked in
    `TradeTemplate` (`bringsEveryCard`), so a vault or a company can add to its words but can't make
    it bring fewer. The example vault's `facts.json` counts "emergency" as gas, because its emergency
    section says to close the gas valves and no other word in that heading says so. A safety section
    whose heading names no gas word isn't included, so P2's authoring checks should look for one.
    **P1 must never drop a gas card to fit.** History gives way first, then the manual cards. If the
    gas cards still don't fit, the turn doesn't go to the local reader.

**The manifest's `facts` key is not added.** The decoder takes the file's bytes, and no P0 code opens
a vault, so nothing here needs it. Adding it now would be half a feature: the importer, the company
layer, export and the validator all have to carry the file too. That is P1's. A manifest that names
the file already decodes, because unknown keys are ignored, and the file isn't in `files`, so it
stays out of the prompt. A test covers both.

**Facts aren't stored or cached yet.** `FactReader.version` is there for the cache key. P1 caches when
it has a caller. `ManualTable.Source.vaultCore` can't be encoded, so a core table can't be stored by
mistake. It has no page (`Page.unpaged`), so P1 must cite it by `FactCitation` and not by
`TableLookup.render`, which would say page 0.

**The corpus.** `generate-corpus.py` now takes the service values, codes, parts and size codes from
`Scripts/local-tool-eval/facts/lennox-slp99-facts.v1.json`, and has no table reader of its own. It
still reads prose from the markdown. `ManualFactFixtureTests` compares that file with what the reader
gives, and writes it with `TEST_RUNNER_UPDATE_MANUAL_FACTS=1`. It holds 156 facts from 20 tables:
47 values, 72 codes and 37 parts. Each was read against the vault's own tables, and a script checked
that each matches its cell, that its numbers are all spoken, that no cell with a number was missed
and that none repeats. That checks them against the vault, not against the printed manuals. Only the
corpus header's `inputs-sha256` changed: all 719 cases and `body-sha256` are the same. The past phone
results and the qualification fixture, which are keyed to the cases, still hold. §8's new case
categories are P1's, since what they grade isn't built.

**Known limits, for P1 to weigh.** P1 closes the first and third.

- A heading that is only a kit's number ("KT2088A (conversion kit)") still counts as a model's own,
  so it can still hide that section's values. P2's authoring checks should look for one.
- A vault that puts other words before its models' brackets ("QX4100A furnace") lists no models
  here. Nothing in it is then limited to a model, and its headings are said as printed or asked about.
- A limit that is only in a section's prose isn't in its facts. The manifold section says "Valid
  0–7,500 ft", and its spoken values don't.
- A fact with no unit is said without one.
- A condition that only the model's argument names is trusted, as §4 has it. The answer always says
  its conditions, and P1 should also check the arguments against the turn (`LocalArgumentGrounding`).
  P1 must pass the turn: the check for words the model dropped needs it.
- A unit read off a nameplate is trusted as recorded. `VaultModelIndex.match` can match a longer,
  unlisted model that holds a listed spelling.
- Strict matching declines often. "For the 090" and "on the boiler" get nothing. Loosen it only on
  measured turns.
- Two rows where one is the other plus a condition ("High", "High, LP") are always asked about, and
  naming one in reply asks again. The resolver has no memory of the question it asked.
- The words are English.
- Decision 6: 41 of today's 54 chunks already fit a card (`testHowManyOfTodaysChunksAlreadyFitACard`).
  That covers the example vault's own text, because the manuals aren't committed.

**Tests** (`OpenGlassesTests/ManualFacts/`): `CoreTableReaderTests`,
`FactVocabularyTests`, `FactScopeTests`, `FactReaderTests`, `FactResolverTests`, `ManualCardTests` and
`ManualFactFixtureTests`, and one in the licence core's `VaultAuthoringTests`. Between them they cover
every test P0 lists. `TableExtractor.parseCell` had its marker rule moved out as `withoutMarkers`, for
both to use, and its own tests pass.

## P1 as built (2026-12-01)

**Built and tested in a simulator** (results under Tests below). Nothing here has been checked on
a phone or with a real model's replies. It is all behind `Config.manualFactsEnabled`, which is off by default. Its switch is in Local
Models, under Field Assist ("Values from the manual"); the owner moved it from the Developer panel. It stays off until P3's unit check is done.

**What each turn does, on a downloaded model with the switch on.** Nothing a local model writes is
heard before the turn ends while a job's facts are in use. `LocalManualPlan` settles the turn before
any model runs:

1. `LocalManualTurn` leaves actions and everything else on today's path. Every other use of the
   words comes first: anything `LocalTurnRouter` would run whatever the turn offers (a code or a
   model by itself aside), the offline keyword router, the turn classifier's readings, corrections,
   show-me and job turns, and any request to do something. While a procedure or a rule chain runs,
   only a question counts.
2. A fact, or the question that would tell two apart, is said by the app. No model is loaded.
3. A question that names something the vault prints values of, with no one fact, is told why and
   where the manual prints it. It never goes to the reader. The nameplate's 3.5 and 0.5 are in the
   same section's prose as the manifold table.
4. Another question about the manuals is one generation over two cards or passages (three on 8K),
   with no tools, history or stream (`LocalManualReader`). A question that names a quantity reads
   cards only, because a manual's extracted text can have its tables run together. Its other passages
   leave out table rows, charts, scanned pages, older editions, other models, photographed manuals
   and team learnings.
5. Any other turn is today's. A `table_lookup` the model makes there can still end it.

**How a lookup's reply ends a turn.** The tool writes its reply with `ExactToolReply.record` into a
task-local slot that is opened round that one call, the way `ToolReportText` is. The local path reads
the slot when the call returns and puts the reply on that call's `ExecutionResult`. The loop then
ends with it (`.exactAnswer`), generates nothing more and drops the model's words beside the call.
The single-shot path does the same. **A stale one can't be spoken.** No service, tool or turn holds
it, so there is nothing to clear. A call that fails or is cancelled gives none, one that times out
writes to a slot nobody reads, and only `table_lookup`, `reading` and `show_source` can give one. No
cloud path opens a slot. `noteLookedUpTable`'s pattern wasn't used, because it keeps state between
calls. A reply that is a fact, a question or a miss is always said. A reading's comparison is said
only when every other call can be too. Otherwise the model goes on and never sees it.

**The technician's words choose the fact** (P0's main risk). `FactGrounding` lets an argument explain
what the turn says ("low" in "on low") and stops the lookup when the two disagree. It can't add a
quantity, a condition, a model or a code, so what it left out is asked for. `FactConversation` keeps
the question, so the app and not the model remembers it. It waits for the very next turn, on the same
job and the same book (files, words and version), and for the same unit or the first one to be set.
A live session has no captured words, so a lookup by name declines there.

**The rest.**

- **`facts.json`:** the manifest's optional `facts` key names a `.json` file at the vault's own root,
  and nothing else is ever read for it. It is taken out of `files`, so it can't reach a prompt, and a
  name it won't read takes nothing out. Import, export, the company layer and every copy of a manifest
  keep it. A company's words are read from its own layer and added to the vault's. A missing, broken
  or newer-major file is a warning, and the vault installs. The example vault now names its file and
  its trade: without `trades` its tables are read with the General words, which have no quantities.
- **`ManualFactBook`** holds a vault's facts, tables, limits and cards. It is built once for each
  version, text and words, kept in memory, and dropped when the job ends. The files are read and
  hashed every time, so an edit is seen at once.
- **`table_lookup`:** `what` and `condition` go through the one resolver for every provider. By
  `table` and `row`, the vault's own tables are tried only when no manual's table is the one named, so
  a manual's answer never changes. Every word of the table, row and column must be the technician's.
  The cell is said as a fact, for the unit, and never as page 0.
- **Limits:** every sentence round the table with a number or a limiting word is said with the value,
  word for word, and anything else there is mentioned. Nothing decides whether a limit applies.
- **Safety cards:** every card that applies is in every fact's or answer's reply, whole, after the
  value. What is read aloud is below. In a reader turn
  they are chosen for the question and everything offered, and none is ever dropped. History is never
  there to give up, so the last cards and passages go first. If they and one whole source don't fit,
  no model is run and the technician is told.
- **Fitting:** `ManualPassageFitter` keeps every source whole. **Neither runtime counts tokens before
  it generates**, so the count is an estimate of one token for every three bytes. If it comes out low,
  both runtimes refuse the prompt before decoding (`promptTooLong`) and the technician is told. They
  can only cut history, and there is none.
- **An accepted answer** passes `ManualReadingCheck` and more. The quote is one unbroken run of the
  source's body that appears there once. Each number and unit is in the quote. Every other word of the
  answer, a few joining words aside, is in the quote's own sentences or its heading. "Not", "only",
  "before" and the like are the same in the answer as in those sentences and what introduces their
  list. A passage's cut edges aren't trusted, and a card that could mean something else by itself is
  never offered. Conditions, models and quantities agree. Anything else gets "I can't find that in
  this job's manuals", with the nearest place. The instructions and the JSON reader are copies of the
  corpus's, and a test holds them equal.
- **A reading** gets "inside", "below" or "above" (both ends are inside), then the range with its
  limits and safety notes, and nothing more. Every word of the turn has to be understood, every
  condition and the unit of measure said, and the unit certain. What the tool records and returns is
  the same either way, so no model sees the comparison.
- **No signal:** one certain, fully read fact for a certain unit, with every condition said, is a new
  `TurnPlan` (`manualFact`). The check is `FieldSessionService.factReplyWithoutModel`, reached through
  a seam, and runs after `OfflineKeywordRouter`. That file is also compiled into the qualification
  app, so the check isn't in it. Nothing is asked back or kept, and anything else goes where it did.
- **`show_source`:** the book's title has to match exactly one manual, and its page labels exactly one
  page. The reply then has a `Source:` line. Otherwise, in that turn and the next, "show me" reads out
  where it is printed and opens no older page.
- **Job tier:** one line of counts replaces the manuals line, with the rules it needs. No core text.
- **Reports and logs:** `what` and `condition` aren't reported, a fact's result shows only its size,
  and the local path logs counts and a fixed word for what happened.

**Safety notes are read in full once a job** (owner, 2026-12-01). Every card that applies is read
aloud with a job's first value. After that they are still in the chat each time, and what is said is:
"Gas safety notes still apply. They're in the chat, or say "read the safety notes" to hear them." It
names the hazards the cards' headings name. The rule is the same for every hazard: another value's
electrical or refrigerant card is a different card, and one card not heard means all of them are read.

- **How it's kept apart.** `ManualReply` is a reply in pieces, and `ManualSafetyNotes` is the piece
  with the cards, their hazards and the place. Nothing looks for the cards in the text. The pieces go
  from the tool's slot, the plan, the reader or the no-signal route to the turn's own
  `ManualReplyScope.Box`, which `ConversationTurnRunner` opens round `send`. `ManualReplySpeech.plan`
  uses them only when their text is exactly the reply that was saved. If anything was added, taken out
  or lost, the whole reply is said and nothing counts. A reply with notes in it isn't collapsed, cut at
  a follow-up tail, read for memory commands or put through the reply check, and never ends with the
  done tone. The glasses' card shows the whole reply when a reminder is said.
- **What counts as heard.** `speakReporting` has to return `.completed`. For a long reply in parts,
  every part has to have played. `UnbrokenPlaybackWatch` also has to see no call or alarm, no
  audio reset, no output that went away, and a volume above nothing at the start and the end. The turn
  can't have been cancelled, and speech can't leave a word of the reply out. Anything else is not
  heard, and they are read in full next time.
- **What it's for.** `ManualSafetyNotes.Place` is the job, the job's own id for the unit, the unit
  when it is certain, the book and a round. The round goes up when the job changes, pauses or resumes,
  when the unit changes, and when the vault is loaded again. The place is taken when the reply is made and
  checked when it is said and again when playback ends, so a late result counts for nothing. It is all
  in memory.
- **The reminder is said only when** every card was heard there, each has a hazard name, and the whole
  reply is saved in the conversation that is open. A private turn, or one that isn't saved, is read
  in full.
- **Always in full, and never counted:** no certain unit, or a value for another model than the
  job's; a reply that changed on the way (a job closed in the same turn, a team-learning lead-in or a
  model-change notice in front); a reply whose turn had already begun to stream, which reports no
  outcome; cards with a web address, which speech leaves out; and Siri, a Shortcut, the watch or a
  read-aloud button saying it. A photo answer has no pieces. Its turn opens no box.
- **"Read the safety notes"** as a whole turn, in a few plain forms, reads every card of the job's
  last reply that had any, with no model (`ManualSafetyRequest`). It works on a downloaded model's
  turns and without signal, takes no picture, and reads nothing once the vault's text changes. "Read
  them" and "read the notes" go where they did. With a cloud model selected the words go to it, as
  before.
- **Cloud turns are unchanged.** The tool result has every card every time, and the model is asked to
  give it word for word. The app can't tell what it read out, so it counts nothing and shortens
  nothing. The technician may hear them each time, or less than all of them.

**Where it stops.** `onDeviceDescription` doesn't exist, so `what` and `condition` are described
first in the tool's ordinary description. Apple's reader and Private Cloud Compute are Plan MP's.
P2's facts from imported PDFs, stored facts and authoring aren't started.

**Known limits.**

- A job's first spoken gas value is long: its section's limits and every gas card, several minutes
  in the example vault. After that it is the value, its limits and the reminder.
- "Heard" means it played to its end. Nobody can tell whether the technician was listening, had the
  glasses on or could hear it over the plant. A voice service that returns shortened audio as if it
  were whole would count, since the player finishes it.
- On glasses, a reply that moves from the call link to the music link mustn't look like a lost output.
  The two are matched by the headset's address, which hasn't been checked on real glasses. If that's
  wrong the notes are read in full every time.
- The reminder stands for the notes in the chat that is open on the phone. A technician with only the
  glasses on sees them there too when the answer card can show, and otherwise has to ask.
- A card that isn't heard is read again with the whole set, so a unit with several hazards can hear a
  long reading more than once.
- Outside the vault, or past the words above, a question still goes to today's model, which can
  answer from memory. "How do I…" turns whose words share too little with a card are among them.
- The reader's checks compare words, not meaning. Words from one sentence put in a new order can pass,
  and so can a true sentence that doesn't answer the question. A limit two sentences away isn't seen.
- A safety card is found by the hazard words in its heading, and a hazard by words in the text. A
  hazard named in other words brings no card. `prompt_rules` are still in every reader prompt.
- A comparison says where a reading falls even when the section has limits, such as altitude, that
  nobody has confirmed. They are said straight after it.
- A follow-up that names only a condition ("and on high fire?") isn't joined to the last value. It is
  a question about the manuals, so it goes to the reader and mostly declines.
- `FactGrounding` reads words with its own pass beside `FactResolver.understand`, which is private.
  One shared pass would be safer.
- A lookup by name with a persona's name at the front of the turn finds an unknown word and declines.
  Turns the app settles itself have it taken off.
- A scheduled agent's lookup that runs during a technician's turn is held to that turn's words, as
  every gate that reads `TechnicianWords` is.
- A fact said without signal is in the note the cloud model gets on return, as every phone answer is.

**Questions for the owner.** Each has the cautious answer built.

1. How much of a section's prose should be said? Built: every sentence with a number or a limiting
   word. That includes the nameplate's reference values, named as that.
2. Should a "how" or "why" question that names a printed quantity get only its place? Built: yes.
3. Should a question with nothing to find in the vault go to today's model during a job? Built: yes.
4. Should an accepted answer be said, or the manual's own sentence? Built: the answer, in almost the
   sentence's own words.
5. May a reading be compared when its section has limits? Built: yes, with the limits after it.
6. A vault that names no trade is read with the General words. Should the technician's own trade be
   used instead? Built: no.
7. Should lookups by name work in live sessions, which have no captured words? Built: no.
8. The example vault now names its trade. Anything that filters by trade reads it.

**Tests** (`OpenGlassesTests/ManualFacts/`): `ManualFactBookTests`,
`ManualFactCacheTests`, `FactConversationTests`, `LocalManualTurnTests`, `LocalManualReaderTests`,
`LocalManualWiringTests` (the real `sendLocal` on both runtimes), `LocalToolLoopExactReplyTests`,
`ManualFactSessionTests` (the installed example vault and the real tools), `ReadingComparisonTests`
and `VaultFactsFileTests`; for what is read aloud, `ManualReplySpeechTests` and
`ManualSafetyReadingTests` (a real job and a player that ends as the test says). There is a case each
in `PublishedVaultServiceTests` (a sealed pack and its layer), `ConnectivityHandoffControllerTests`,
`ConversationTurnRunnerTests` and `HUDAnswerQuestionTests`. No test plays real speech, or runs
`AppState`'s own wiring: which message is saved, whether its conversation is open, the streamed turn
that says it whole, and the turn that takes no picture. No test opens a fact's page in a loaded manual: the
manuals aren't committed, and it needs a PDF with page labels.

**Results, 2026-12-02:**

- **Debug build and 423 classes** at `b3d188a58` (main `244d434bf`), on a new iOS 26.5 simulator:
  5,557 passed, 14 skipped, 3 failed. They include the repo's guard tests and CI's
  security-regression classes. Ten of the skipped tests need manuals or source PDFs that aren't in
  the repo, one needs a private answer key, one needs iOS 27, and two cover Qwen 3's older tool
  format. Two failures are in `MyManualsStoreKitCatalogTests`, which P1 doesn't change and which also
  failed on this Mac with merged main.
- **The third failure was a wrong test.** `testACompanysWordsAddAndNeverRedefine` had a company name
  a quantity "duct draft" where the vault gives "draft" a meaning. A company can't put one of the
  vault's phrases inside a longer one of its own, so that name and its other word are left out. The
  test now checks that, and that a name without the vault's word is added. At `eaad8cfa7`, which
  changes only that test, 55 classes (P1's, the fact core's and the guards) ran: 567 passed, with none
  failed or skipped.
- **At `eaad8cfa7`:** the simulator Release build, which wasn't installed on a phone; the five
  contract scripts (16, 72, 9, 221 and 14 tests); `swift test` in `Tools/LicenceIssuance` (202 run,
  3 skipped, 0 failed); all four eval harness builds; and the corpus check all passed.
- **Phone-only build** (Debug, from a clean folder) at `a33f54961`: passed, and the app is stamped
  `phone-only`.
- **Qualification app** (simulator build, not run on a phone): it had stopped compiling on 2026-11-26,
  when the local runtimes began logging with `PrivacyToken(modelName:)`, which the app's stub didn't
  have. CI doesn't build it. `b6fe340b2` adds that to the stub, and the app builds at `a33f54961`.
- **Again on merged main**, at `274e6db6c` (main `5f00b429c`, with P0 and PRs 1319 and 1321 to 1324),
  on another new iOS 26.5 simulator: the Debug build and 447 classes, the earlier list and main's new
  tests. 5,900 passed, 15 skipped and 2 failed. The failures are the same two
  `MyManualsStoreKitCatalogTests` tests. The extra skip is another test that needs iOS 27. The
  `Tools/LicenceIssuance` tests, the eval harness builds, the corpus check, the qualification app
  build, the simulator Release build (not installed) and the contract scripts passed, with the same
  counts as above. The phone-only build wasn't repeated here. CI builds it on the pull request.
- **CI's Xcode 26.6 couldn't compile that commit; this Mac's Xcode 27.2 could.** In
  `ManualFactBook.miss`, a constant called `place` was set by a closure that calls `place(of:)`. The
  constant has been renamed and nothing else in the code changed. It hasn't been built on this Mac
  since. Only CI builds with Xcode 26.6.
- **CI then compiled it at `b6a5b3268` and ran every test: 22,113, with 19 skipped and one failed.**
  The phone-only build and the security-regression tests passed. The failure was
  `SpeechSourceTests.testTheVoiceTurnAnnouncesTheCueAndItsSpeakersWait`, which wasn't in the 447
  classes run here. It counts `speechService.speak(` calls in the app's source, and
  `finishPhoneTurnWithoutModel` now calls `sayReply(`, which says the reply through the same service.
  The wait for the spoken cue is still there, before the reply. The test now counts both calls. The
  same count fails if a wait is taken out of either method, checked with a script because the new
  test hasn't been compiled or run here.
- **Every CI check passed at `c4324bbc7`**, including the phone-only build, the security-regression
  tests and the full `test` job. It merged on 2026-12-02 as `584820fe8`, with the owner's OK, on a
  main that had gained only a CI time limit since `5f00b429c`.

**The corpus.** §8's new categories are graded by those tests, against the app's own path, and
**aren't in the corpus yet**. Its cases script a model's calls, and these turns mostly have none. They
need a case kind for a turn the app settles, written by `generate-corpus.py` from the facts fixture,
which isn't written. With the switch off no prompt or schema changes, so the qualification fixture
shouldn't either.

## P2 as built

Part A: facts and cards from a vault's imported manuals. Part B: `facts.json` annotations and
LW's authoring, and a cache so a turn reads no table (below, after part A's questions). Written
2026-12-02. Not yet compiled or run, and not checked on a phone. All of it is behind
`Config.manualFactsEnabled`, still off by default.

**What each turn now does with manuals.** The same as P1, with more to find:

- A lookup by `what` and `condition`, the no-signal route and a reading's comparison all go through
  the one resolver, which now holds the facts of the vault's own files and of its imported
  manuals' stored tables.
- `table_lookup` by `table` and `row` is unchanged: a manual's table is tried first, and the
  vault's own tables only when no manual's table is the one named.
- A reader turn offers a manual's retrieved chunk as a card when it is whole by itself, and as a
  passage, as before, when it isn't.

**Where the facts come from.** `FieldSessionService.manualFactTables` reads what `table_lookup`
reads: the tables stored in `doc_tables` for each manual in the vault's document ledger. It leaves
out a manual that is pending removal or no longer in the store, any photographed manual, and every
edition but the newest of a manual the vault holds in several. The vault's checks of tables read
from a picture are applied, and a table the organisation wants checked first gives nothing.
`FactReader` reads them with the vault's words and models, by the same rules as the core's tables.
Their facts come after the core's, so a vault with no manuals has exactly P1's facts, in P1's order.

**Nothing is stored.** The plan said facts would be made at import and on the stored manuals'
migration, and stored beside the document. They are derived instead each time the book is built,
from what is stored. The tables are already beside each document, so there is no import step and no
migration, and no new thing that an export, a pack or a link could pick up. The cache key now holds
every stored table as encoded, and whether it is withheld, beside the files, the words and
`FactReader.version`. So a table extracted again, a manual imported again, or a check that changes
a cell builds a new book. The book is in memory only, as in P1. I found no reason to persist.

**It never leaves the phone.** `VaultExporter`, the pack, link, archive and publisher paths, the
company layer and layer merge, `VaultDocumentCarry`, every exporter and the support report name
none of the fact types, and none of them can be encoded. A test holds both. A fact's reply in a
support report is still its size only, and the local path still logs counts.

**The page.** A manual's fact cites its row's printed page, as `FactReader` already did: "Table 7,
Service Manual page 67", or "PDF page 72" when the page prints no number. Its citation now also
carries the document and the PDF's own page of the row. `show_source` opens that document at that
page, found by its id and never by a page label taken as a page number, and the `Source:` line says
both: "Service Manual, page 71 (printed 67), Table 7". If the document has left the vault, or its
title now opens another document, the place is read out instead, as in P1.

**Limits.** P1 reads the prose round a core table. A manual's table has nothing equivalent that can
be read reliably: a page's extracted text runs the table's own cells into its prose, and a page can
hold several tables and sections. So no sentence there can be told for certain to belong to this
table. P2 doesn't try. Every value from a manual's table is said with "I haven't read the manual's
text round that table, so check its page for any limits." It never sounds as if it had none.
`FactLimits.wasRead` is false for it, and `isEmpty` is false.

**Printed in two places.** When the vault's own file and an imported manual, or two manuals, print
the same thing, the resolver compares them after a unit's excluded facts have gone:

- *The same question* is the same quantity named in full under the same conditions, or the same code
  or part. With a unit, both are for it. With no unit, their models have to overlap.
- *The same value* is equal as numbers in the same unit, so "3.0 – 3.8" and "3.00–3.80" are the same
  and "0.30" and "0.35" aren't. Words are the same when every word is. Nothing is rounded or
  converted. One of them must also say everything the other does: its notes, a missing note and a
  picture note. Then they are one fact. The one kept is the one read in full, then the manual's,
  whose page opens, then the first.
- Anything else is a *dispute*: a new outcome, `FactResolver.Outcome.disputed`. The reply says "This
  is printed in more than one place, and they don't say the same thing, so I can't give you one
  answer." Then it gives each value with its conditions and its place, saying which is the vault's
  own notes and which the manual. Then come each limit and safety card once, and "Check the printed
  pages before you go by either." It has no `Source:` line. "Show me" reads out both places and opens
  neither.
- The no-signal route and a reading's comparison need one certain fact, so a dispute gives neither.
  A dispute in which either value can't be read clearly is `unclear`.
- With no unit and facts that differ by model, the model is asked first, as in P1. The dispute is
  the next turn's.
- Two of the vault's own files are never a dispute: they were written together, and P1 reads them
  as it did.

**A value read from a picture** of an imported manual's table is a fact, with its picture note said.
It is never said without a model, and never compared (`ManualFactBook.isCertain` now needs no
picture note; a core fact never has one).

**Cards from a manual's chunks.** P1's reader already gave each passage its section in front, and
already left out table rows, charts, scanned pages, older editions, other models, photographed
manuals and team learnings. What was missing is the rest of §5. `ManualCard.card(from:vocabulary:)`
makes a retrieved chunk a card when it is whole by itself:

- with the vault's words written out, it is no longer than a card's 200 tokens, by the local path's
  estimate;
- it starts with a capital letter, so not inside a sentence or at a list item;
- it ends with a full stop, a question mark or an exclamation mark;
- it holds no ellipsis and doesn't run over a page break;
- it is a manual's prose.

Anything else stays a passage, read as in P1. A card from a chunk keeps the chunk. The reader checks
it as it checks a passage, since its edges are still where the page was cut (`hasCutEdges`), and
"show me" opens and marks the chunk. No answer check is weaker: the card's text is longer only by
the words written out, and every number, limit and word is checked against that text.

**Captured manuals and My Manuals** are out. Photographed manuals reach the job's vault by other
paths, even one reviewed into a vault's ledger, and none of their tables become facts. My Manuals
are outside Field Assist, where the switch does nothing.

**The switch.** Off, `manualFacts` is nil before any manual is read, and nothing else changed:
`FactReader`'s only caller is the book, and the reader offers cards from chunks only through the
plan P1 already gates. On, with no manuals, the book, its facts, its cards and every resolution are
P1's. A test compares them.

**Tests** (`OpenGlassesTests/ManualFacts/`): `ManualTableFactsTests` (facts and scope, the printed
page beside the PDF's own, limits, the same value, a dispute, no unit, an unclear value, nothing
changed with no manuals), `ManualTableFactCacheTests`, `ManualPassageCardTests` (heading, words
written out, size, what stays a passage, the reader's checks), `ManualFactsStayOnThePhoneTests`, and
`ManualTableFactsSessionTests` (the installed example vault with one made-up manual: its stored table
read on the job, its page opened by the PDF's page, a dispute with no value said and none without a
model, the switch off). Every imported table and chunk in them is made up. `FactResolverTests` and
`ManualFactSupport` handle the new outcome.

**Known limits.**

- A dispute needs both facts' quantity named in full and their conditions read. A manual heading
  that can't be read gives an unread fact, which is asked about by its printed heading as before.
  The technician can then pick one place's value without hearing that the other prints another.
- A code's meaning worded differently in two places is a dispute, so both are said in full.
- The same quantity printed in two units is a dispute, since nothing is converted.
- A manual's limits aren't read, so its value always carries the line about them.
- Only the newest edition's tables are facts. An older edition is still read by `table_lookup` by
  table and row.
- The book's key encoded every stored table each time the book was asked for. The table cache below
  replaces that.
- A chunk can run from one section into the next on the same page under the first one's name. The
  chunker does this, and a card from it keeps that name. The passage checks still apply.
- Opening a page needs the document's title to open that document. Two manuals with one title are
  read out, not opened.

**Questions for the owner.** Each has the cautious answer built.

1. Is "the same value" equal as numbers ("3.0" and "3.00")? Built: yes, in the same unit, and only
   when one of them says everything the other does.
2. When the vault's notes and its manual agree, which is cited? Built: the one read in full, then
   the manual's, whose page opens.
3. Should a dispute ask the technician which to use, rather than give both? Built: both are given,
   with where each is printed, and neither as the answer.
4. Should a code's or a part's text worded differently be a dispute? Built: yes, both said.
5. Should P2 try to read the prose round a manual's table? Built: no, and every value says so.
6. May a reading be compared against a manual's range whose limits weren't read? Built: yes, with
   that line after it, as P1 does with limits.
7. Should a value read from a picture of an imported manual's table be given at all? Built: yes,
   with its picture note, never without a model and never compared.

**Owner, 2026-12-02.** The other six questions were agreed as built. On question 3 the dispute
stays as built (both values, where each is printed, neither as certain), and the owner wants a
follow-up asking which one to use. That is built below.

### Which one to use (owner, 2026-12-02)

- **The question.** A dispute's reply ends with one short question, after its limits and safety
  notes: "Which one should I use: the Invented Service Manual, or the vault's own notes?" Each place
  is named as the reply names it; two with the same name are "the first" and "the second". It is a
  plain-words piece after the notes piece, so the notes are said and counted as before, and the
  reminder replaces only them.
- **The answer is the very next turn** (`FactConversation.askedWhich` / `choose`), with P1's rules:
  the same job and book, and the same unit or the first one set. It is read before anything else on
  that turn (`LocalManualPlan` asks the source's `choose` first; `lookUpFact` does too). Accepted:
  the value's numbers; "the first", "the second", "the last"; "the manual" or "the vault" when only
  one place is that; or words of one place's name ("the service manual", its whole title, "the
  vault's own notes"). Anything else, or anything that fits two, is no choice: the question is gone,
  the turn goes where it would have, and the dispute stands.
- **A choice holds for the rest of that job only**, for that question (quantity and conditions, or
  code or part) and that unit. It is in memory. It goes when the job ends, pauses or resumes, the
  unit changes or the vault is loaded again (`forgetSafetyReadings`, P1's round), when the book
  changes (its key is in the place), and with `forgetManualFacts`. It is never written to the vault,
  disk, a report or a log, and nothing new is logged.
- **After a choice** the chosen value is given as a fact, with its limits, safety notes and
  `Source:` line, after one line: "You chose the value from Invented Service Manual." The other place
  isn't said again.

**Questions for the owner.** Each has the cautious answer built.

1. May a chosen value be compared with a reading? Built: yes, "That's below the range you chose",
   with the choice line.
2. Is a chosen value given on the no-signal route? Built: no. A dispute gets no answer there, since
   nobody can be asked.
3. On a cloud model? Built: the same reply and question. The choice is kept when the next turn's
   `table_lookup` carries the technician's own words. If the model answers without calling it, no
   choice is made.

**Tests** (`ManualTableFactsSessionTests`): the question on the end and after the notes; each
accepted answer; an unclear or other answer, and one a turn late; the choice used later in the job and
forgotten on a unit change, a book change and the job's facts forgotten; a comparison with the chosen
value and the no-signal route refusing; the switch off.

**Known limits.** The value's numbers are matched as written, so "3.80in." reads as 3. A choice made
on one job isn't offered on the next, even for the same unit and book.

### The table cache (part A's cost on every turn)

`manualFacts` is read several times a turn, on the main actor. Part A queried SQLite, decoded every
stored table and encoded and hashed them all again for the key each time. Now
`FieldSessionService.manualFactTables` keeps them in a `ManualTableCache` under a
`ManualTableSignal`. When the signal is the same, nothing is queried, decoded, encoded or hashed.

- **The signal** is cheap to read and holds no table: the document store's new `tableGeneration`
  and which store it is, the vault's ledger as decoded, the ids of its manuals still there (not
  pending removal, still in the store, not photographed), its table checks, the organisation's
  `organizationRequiresTableChecks` and the manifest's documents (its editions).
- **`tableGeneration`** moves on every `setTables`, every document written (`insertDocument`, so a
  reimport or a rename), every language profile written and every `refresh()`, which every delete of
  a table or a document ends with. It never goes back.
- **The book's key** holds the cache's read number in place of the tables. The number never repeats
  in a cache, even after `forgetManualFacts`. A caller with no number (the tests) still has every
  table encoded, as before.
- **A vault with no manual** reads no checks and no table at all.
- **Still read every time:** the ledger, the removal journal, the checks' files (the vault's, the
  receipt, the pack and the office ledger that place them) and the core files, which P1 hashes. All
  are small files. `availabilityCheck` reads the ledger again for each manual. None of it is a table.
- **What it might miss:** a second `DocumentStore` writing the same database. The app has one.
- **Where it's read:** all on the main actor (`FieldSessionService` is `@MainActor`). Several times a
  turn (the lookup, its safety place, the job tier's counts, the no-signal route, `isStillOpen`), and
  never in a loop over rows or tokens.

### Part B: annotations

**The format.** `facts.json` gains `annotations`, version 1.1. Each is a table's label, the row as
printed, `models` (as the manual spells them, or "all models except …"), `conditions` (in the vault's
words), `page` and an optional `document` (the manual's title). An older build ignores the key. A
newer major version is refused whole, with a warning, and the vault installs, as before.

- **No value, ever.** An entry with a field that could hold one (`value`, `cells`, `range`, `min`,
  `max` and the like, `VaultFactWords.valueFields`) is dropped whole when the file is read, on every
  phone. The `Annotation` type has nowhere to keep one. An entry that can't be read is dropped too,
  and an `annotations` that isn't a list drops only the annotations. Each is counted, never kept.
- **Dropped with a warning, not an error.** Nothing in such an entry is ever read, so it can't make a
  fact wrong. Refusing the vault would stop a company's phones for one line an author can take out.
  The export's publishing check names it again before a vault is shared.

**How they are used** (`FactAnnotations`, in `FactReader`). An annotation's models and conditions are
read by the same `FactHeadingReader` as a row's own headings, so it can say only what a heading can.

- It lands on a table of an imported manual by its label (`TableChecks.sameLabel`) and on a row by its
  headings, compared as `table_lookup` compares rows (`TableLookup.normalised`), whole or after a
  group heading. Only one table and one row may fit; `document` narrows it. A core file's tables are
  never annotated.
- It is used only for a row the reader couldn't read. A row read in full keeps its reading.
- A column or table heading that says another condition or leaves the annotation's models out wins,
  and the row stays unread. So an annotation can never hide a value.
- Two annotations of one row that differ give neither. A company layer's annotation is used only for a
  row the vault's own don't annotate.
- A fact read through one is marked `isAnnotated`. It is given as any fact is, but never without a
  model and never compared (`ManualFactBook.isCertain`).

**The proposal card.** On LW's review screen, a fourth layer, **Table rows**, with the values switch on.
`FactAnnotationProposals` reads the manual's tables with the vault's words and models, as a job does,
and makes one card per table with rows it can't read: "Table 7: 3 rows I couldn't read. Check their
models and conditions?". Each row is prefilled from its own words: the vault's model spellings in it
(none when it says "all", "except" or "only") and the conditions its words name. That is a guess, so a
proposal is marked `needsAuthor` and can be kept only after **Edit**. *Keep all checked* never takes
one.

**The kit.** `PromptKit` has the layer, with the format `table | row as printed | models | conditions |
page` and a rule never to give a value. `PastedDraftParser` reads it; a row that names neither models
nor conditions is shown as unparsed. `DraftRowCheck` checks the table's label and every word of the
row on the cited page (printed page first, as LW does), and every model spelling it names in the
manual. The review then checks its words are the vault's (`wordsNotKnown` otherwise). These are in
`Tools/LicenceIssuance` (`VaultDrafts.swift`): `DraftLayer.factAnnotations`, `FactAnnotationRow`.

**Keeping.** `VaultAuthoring.keepAnnotations` writes the kept rows into the vault's `facts.json`
(`DraftKeeper.keepingAnnotations`), naming it in the manifest when it has none, and re-lays the vault
as *Add file* does, off the main thread and under its lock. The file is read only from the baseline
(P1), so the overlay can't hold it. One re-lay for every row kept together. An entry replaces one
for the same table, row and manual. A file of a newer major version, or one that isn't JSON, is never
written into.

**The validator** reads each annotation against the manuals' tables as an import extracts them, with
the vault's words and models, and warns of each that isn't used: no table, no row, more than one,
words it can't read, a row or heading that says otherwise, a code or part row, an unclear table, or
two that disagree. One that names nothing is kept, and used once a manual that prints it is loaded,
as JJ treats chains. Warnings name the table and row, never a value.

**The vault check** has a **Values** section with the switch on. An author asks for a value as a
technician would, with a model and the manual and PDF page that print it (`VaultAuthoringRecord.
factQuestions`, optional so an older record still reads). The check answers it as a job would
(`VaultFactCheckRunner`) and shows the value beside its page, so the author can see if it's the right
one for that model. It is right when it gives one value from that page. It also lists each manual
table with rows the app can't read, and how many annotations change nothing.

**The guide.** `docs/field-assist-vault-guide.md` has a section on `facts.json`: words and annotations
only, never values, the fields, and the three ways to write them; and its import warnings.

**Exits.** Annotations live in `facts.json`, which import, export, the company layer, packs and every
manifest copy already carry (P1's tests). They hold no value, and nothing derived from a manual was
added to any exit. `ManualFactsStayOnThePhoneTests` still holds.

**Tests:** `ManualTableCacheTests` and new cases in `ManualTableFactsSessionTests` (job 1);
`FactAnnotationsTests` (reading, using, never over a reading, clashes, layers, the file, the
validator) and `FactAnnotationAuthoringTests` (kit, parser, row check, review, cards, keeping, the
publishing check, the vault check). All made up, beside the example vault's core files.

**Known limits.**

- An annotated row's facts never reach the no-signal route or a comparison.
- A proposal's prefill reads only the row's own words, not its side columns.
- The vault check's value questions aren't exported, as its other questions aren't.
- A kept annotation names the manual's current title. A renamed manual's annotations land nowhere
  until the title is put back or the annotation edited.
- `facts.json` is still capped at 256 KB, about 1,700 annotations.
- The package's tests (`Tools/LicenceIssuance`) cover the new layer only through their loops over every
  layer. They haven't been run.

**Questions for the owner.** Each has the cautious answer built.

1. Should a value read through an annotation be given without a model, or compared? Built: no.
2. Is an annotation with a value an error that stops the import? Built: no, dropped with a warning,
   and named again by the publishing check.
3. Should the review show the Table rows layer with the values switch off? Built: no.
4. Should a company layer's annotation replace the vault's? Built: no, it only adds.

### Results, 2026-12-02

- **Debug build and the whole unit test target** at `347972c42` (main `d99a00d19`), on a new iOS
  26.5 simulator: 22,185 tests, 22,162 passed, 20 skipped and 3 failed. Two failures are the
  `MyManualsStoreKitCatalogTests` tests that fail on this Mac without P2. The third was a wrong test:
  `FactAnnotationsTests.testTheValidatorWarnsAndTheVaultInstalls` copied the example vault, whose
  manuals aren't in the repository, so the validator refused the copy before reaching the
  annotations. `ea24e3d15` makes the copy list no manuals.
- **At `ea24e3d15`:** P2's 30 classes (359 tests) all passed, after an incremental build. `swift test`
  in `Tools/LicenceIssuance` ran 202 tests, with 3 skipped and none failed. The four eval harnesses
  and the qualification app build, and the tool corpus is up to date. The simulator Release build
  (not installed) and the five contract scripts (16, 72, 9, 221 and 14 tests) passed.
- **Not built here:** the phone-only variant, which CI builds. Nothing has run on a phone.
- **No string catalog changed.** P2's new screen text needs translating separately.
- **On CI**, the first push failed only the Pages check: the vault guide's page and PDF hadn't been
  rebuilt for its new `facts.json` section. `Scripts/build-vault-guide-page.py --pdf` rebuilt them,
  and every check passed at `3c5cd8870`. It merged on 2026-12-02 as `9741f28c7`, with the owner's
  OK, and build 811 followed.

## P3 checklist (for the next TestFlight build)

P3 can't be run headless. This is what to do on a phone with the TestFlight build that has P1 and
P2. Send a support report after each group, and note pass or fail with the turn's words.

**Set up.**

1. Pick a downloaded model MQ qualified: Gemma 4 E2B (either kind) or Qwen 3.5 4B (GGUF). Keep
   Native tool calls on.
2. Turn on **Local Models › Field Assist › Values from the manual**. It is off by default.
3. Install the updated example vault: copy `examples/vaults/lennox-slp99` from main, with your own
   two extracted manuals in `documents/`, to the phone, and import it from **Settings › Custom
   Vaults**. If the phone keeps the old copy, remove it first. The old copy has no `facts.json`,
   `facts` key or `trades`, so manifold pressure and Delta P would have no unit and no quantity.
4. Start a job on that vault and set the unit to 090XV60C.

**Before the switch can be on by default** (the unit check):

- Ask for the manifold pressure on low fire, then on high fire, then Delta P. Check the unit said
  against the service manual's Table 39 and the line under it (`in. w.c.` or `in. w.g.`). If it's
  wrong, the fix is one line in the vault's `facts.json`.

**Values, with signal and then in airplane mode, on each RAM tier MQ qualifies:**

- A value with the unit set. Clear the unit and ask again: the app asks for the model.
- A value whose firing rate isn't said: the app asks low or high.
- A reading ("manifold reads 0.6 on low fire"): inside, below or above, with the limits after it.
- A question the cards answer, such as checking the flame signal, and one the manuals don't, such
  as the blower wheel set screw torque: the second is declined with the nearest place.
- With the phone locked, by the glasses' wake word: one certain value is said with no model, and a
  question that needs thinking is held.

**Safety notes:**

- The job's first gas value reads every gas card in full. The next value gives the short reminder.
- Take a call, or turn the volume to nothing, during a full reading: the next value reads them in
  full again. "Read the safety notes" reads them all.

**Manuals (P2):**

- A value from a table in an imported manual names the manual and its printed page, and "show me"
  opens that page.
- Where the vault's notes and a manual print different values, both are said with where each is
  printed, then "Which one should I use?". Answer "the manual": later asks on the same job give
  that value, with "You chose…". On a new job, it asks again.

**Authoring (P2):** in the vault editor's review screen, the Table rows layer shows only with the
switch on. A proposal can be kept only after Edit, and Keep all checked never takes one. The prompt
kit's paste is checked row by row against the page. The vault check's Values section answers as a
job would.

**Switch off:** the same questions behave as before P1.

**Record** the Field Assist group with facts on and off through MQ P3's runner.

## Decisions

All ten taken as recommended by the owner on 2026-11-21.

1. **Facts derived on the phone, or shipped in the vault?** **Decided 2026-11-21: derived** (at install for the
   core, at import for manuals), with `facts.json` for annotations and vocabulary only. Nothing new
   ships with a hand-authored vault, and no table content leaves a phone.
2. **Versioning.** **Decided 2026-11-21: a `schema_version` inside `facts.json` and a new optional manifest key
   `facts` naming it.** The file is kept out of the prompt the way `chains.md` and table checks are.
   An older build ignores the key, since unknown manifest keys don't fail decoding. A newer major
   version is refused with a validator warning, and the vault still installs. Derived facts carry
   the reader's version in their cache key, so a reader change rebuilds them.
3. **Does the cloud path use facts too?** **Decided 2026-11-21: yes for `table_lookup`'s resolution** (one
   resolver, scoped and exact for every model), while the core tier stays in the cloud prompt as
   today. Template answers spoken as is and the keyword route are local only at first.
4. **May the local model reword a fact?** **Decided 2026-11-21: no**: the app's sentence is spoken as is. The
   model may ask a follow-up on the next turn.
5. **Authoring model and review rules.** **Decided 2026-11-21: LW's rules unchanged**:
   - deterministic proposals on the phone;
   - an author's own model only by copy and paste;
   - every pasted row checked against its page;
   - Keep / Edit / Skip per card, *keep all checked* and never *keep all*;
   - no Avenkin-run extraction service. An Avenkin cloud model reading customer manuals would be a
     new processor of licensed text, needing its own disclosure and organisation key (as MP's
     `apple_cloud`).
6. **Card size.** **Decided 2026-11-21: at most 200 tokens (800 characters), two cards plus one safety card a
   turn on a 4K window, three on 8K.** **Changed by the owner 2026-12-01: when gas is touched, every gas
   card that applies goes with it.** Other hazards still bring one. **Also decided 2026-12-01:** read
   aloud in full with a job's first value, then shown in the chat each time with a short spoken
   reminder. They are read in full again if the unit or the cards change, if the first reading was
   interrupted, or if the technician asks. P0 measures how many of today's chunks already fit before any
   re-chunking. The chunker's 700/900 targets are left alone unless P2's retrieval eval says
   otherwise.
7. **Who owns the vocabulary.** **Decided 2026-11-21:**
   - trade words in `TradeTemplate`, maintained with the app;
   - vault words in `facts.json`, the author's;
   - a company layer adds and never redefines;
   - no per-technician words yet.
8. **Old vaults.** **Decided 2026-11-21: no migration.** A vault with no tables has no facts, and its local
   reader turns use cards from its prose and chunks. A vault whose rows can't be scoped gets
   unread-scope facts that are never hidden. The cloud path is unchanged either way.
9. **`safety.md` on the local path: whole, or as cards?** **Decided 2026-11-21: cards by hazard on the local
   path only**, with the manifest's safety rules in every prompt. The whole file is about 1,150
   tokens, a third of a 4K budget. The cloud path keeps it whole and protected, as today.
10. **Model-free answers with the phone locked.** **Decided 2026-11-21: yes, behind the flag**: only a single
    fact that is unit-scoped, with every separating condition said. Anything else is held.

## Non-goals

- Shipping extracted tables, manual text or values from a customer's PDF in any pack, export or link
  (JJ decision 1, Plan FS).
- A model of Avenkin's own reading manuals, on the phone or in a service.
- Changing procedures, `ProcedureRunner` or MN's answers.
- Judging a reading as good or bad, or advising an adjustment.
- Fine-tuning a model, or a new embedder or ranking. Retrieval is FQ's and IV's.
- Vision and photographed-page reading beyond what JN already extracts.
- The tool harness and model qualification, which are MQ's; Apple's reader and PCC, which are MP's.
