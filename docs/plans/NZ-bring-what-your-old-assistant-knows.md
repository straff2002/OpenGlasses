# Plan NZ — Bring What Your Old Assistant Knows (memory from ChatGPT or Claude, read on the phone and kept one fact at a time, only after the wearer says yes)

**Status:** 📝 Drafted 2026-12-13. Nothing built. Six decisions open (§ Decisions for Greig).
**Track:** consumer first. Phone only; nothing here needs the glasses, and it works in the phone-only store build.
**Builds on:**
- `SemanticMemoryStore` (`Documents/semantic_memory.sqlite`): key/value facts about the wearer,
  shared or per persona, 20,000 characters for the shared set. Every write goes through
  `storeFact`, and so through `MemoryWriteGate`.
- Plan [LN](LN-memory-manners.md): `MemoryWriteGate` (`MemoryInstructionCheck`, then
  `MemorySensitivity`, then `MemoryWritePolicy`). It already refuses ID and card numbers, private
  details of other people, and any "memory" that would make the assistant less careful.
- Plan [GG](GG-readable-memory.md): the Memory screen, one fact at a time, with correct and forget.
  `MemoryOrigin.imported` already exists there, with its "Imported" badge, and **nothing writes it
  yet**. A forgotten fact leaves a tombstone that only the wearer saying the fact again can lift.
- `BrainStore.ingest` (the knowledge graph): every new memory feature feeds it.
- `PromptInjectionPolicy.wrap(toolName: "saved_memory", …)`: the memory block already reaches every
  prompt marked as data.
- `ZipArchiveReader` (`BookFileExtractor.swift`): reads a zip entry by name, streamed, with a size
  limit. No new dependency is needed to open an export.
- `AgentDataExporter`: the app already **exports** its own memory and conversations as a zip. There
  is no import of anything from another assistant today.

---

## Why

Someone who has used ChatGPT or Claude for a year has taught it who they are: their name, their
work, how they like answers, the people and projects they talk about. A new assistant starts from
nothing, and on glasses that is worse than on a laptop, because nobody dictates their life story to
a pair of glasses. Other assistants and companion apps now offer two ways to carry that over:

1. **A pasted memory list.** The person asks their old assistant to write out everything it
   remembers about them, copies the answer, and pastes it into the new one.
2. **The account's data export.** A zip the provider sends on request, holding every conversation
   as JSON.

Avenkin has the place to put the result (the memory store, the Memory screen, the write gate) and
the origin label for it. It has no way in. This plan adds one, for the part that is worth having on
glasses: **what the old assistant knows about the wearer**, not the old conversations themselves.

## The inputs, as they are today

Read from the providers' public help pages and from public descriptions of the files on
2026-12-13. **The providers document how to ask for an export and almost nothing about what is in
it**: the file and field names below come from third-party descriptions and were not checked
against a real export. Both layouts changed during 2026. So every reader here is defensive: it
names what it recognised, skips what it did not, and reports an unknown layout as such. P0 starts
by checking the readers against one real export of each kind on the owner's own machine, outside
the repo. The examples are invented; **no real export is ever committed** (§ Fixtures).

### A. The pasted memory list

Free text. Typically one fact per line with the date it was saved, often inside one code block,
sometimes under category headings:

```text
## Work
[2026-03-02] - Runs a two-person bike repair shop called Spoke & Pedal.
[2026-05-11] - Prefers invoices in NZD.

## Preferences
[unknown] - Likes short answers with the conclusion first.
```

There is no fixed format. The parser reads structure only: headings, bullets or lines, an optional
leading date, code fences removed. It uses no model.

### B. The ChatGPT export

Asked for in Settings › Data controls. A zip arrives by a link that expires after 24 hours. It
holds a local viewer page and the conversations as JSON: `conversations.json`, or for a large
account numbered files (`conversations-000.json`, …) with a manifest. Each file is an array, one
object per conversation:

```json
[{
  "conversation_id": "c-invented-1",
  "title": "Invoice wording",
  "create_time": 1767225600.0,
  "update_time": 1767229200.0,
  "current_node": "n3",
  "mapping": {
    "n1": { "id": "n1", "parent": null, "children": ["n2"],
            "message": { "author": { "role": "user" },
                         "content": { "content_type": "user_editable_context",
                                      "user_profile": "I run a bike repair shop.",
                                      "user_instructions": "Keep answers short." },
                         "metadata": { "is_visually_hidden_from_conversation": true } } },
    "n2": { "id": "n2", "parent": "n1", "children": ["n3"],
            "message": { "author": { "role": "user" }, "create_time": 1767225600.0,
                         "content": { "content_type": "text", "parts": ["How do I word a late fee?"] } } },
    "n3": { "id": "n3", "parent": "n2", "children": [],
            "message": { "author": { "role": "assistant" }, "create_time": 1767225630.0,
                         "content": { "content_type": "text", "parts": ["Say it plainly: …"] } } }
  }
}]
```

- A conversation is a tree (`mapping`). The thread the person saw is the walk from `current_node`
  up through each `parent`. Recent exports may leave `children` out, so the reader uses `parent`
  only.
- Times are Unix seconds. `parts` may hold objects (images) as well as strings. There are many
  `content_type`s besides `text` (code, tool output, browsing quotes, reasoning); the reader takes
  `text` and skips the rest.
- The person's custom instructions appear inside conversations as `user_editable_context`
  messages (`user_profile`, `user_instructions`).
- **The saved-memory list is not a file in the export.** It shows only as scattered tool messages.
  For ChatGPT the pasted list (A) is the direct route.

### C. The Claude export

Asked for in Settings › Privacy, on the web or desktop only. The link expires after 24 hours.
Until about August 2026 it was one zip (`conversations.json`, `users.json`, `projects.json`,
`memories.json`); since then the link gives a manifest and one zip per category
(`conversations-000.zip`, `memories-000.zip`, …). Conversations are a flat array:

```json
[{
  "uuid": "00000000-0000-4000-8000-000000000001",
  "name": "Invoice wording",
  "created_at": "2026-01-01T00:00:00.000000Z",
  "updated_at": "2026-01-01T01:00:00.000000Z",
  "chat_messages": [
    { "uuid": "00000000-0000-4000-8000-000000000002", "sender": "human",
      "created_at": "2026-01-01T00:00:00.000000Z", "text": "How do I word a late fee?",
      "content": [{ "type": "text", "text": "How do I word a late fee?" }],
      "attachments": [], "files": [] },
    { "uuid": "00000000-0000-4000-8000-000000000003", "sender": "assistant",
      "created_at": "2026-01-01T00:00:30.000000Z", "text": "Say it plainly: …",
      "content": [{ "type": "text", "text": "Say it plainly: …" }] }
  ]
}]
```

`sender` is `human` or `assistant`; times are ISO 8601; `content` blocks have a `type` (`text`,
`thinking`, `tool_use`, `tool_result` and others), of which the reader takes `text`. The memory
file is the useful one here:

```json
[{ "conversations_memory": "Runs a bike repair shop called Spoke & Pedal. Prefers short answers.",
   "memory_files": [{ "path": "/profile.md", "content": "…", "updated_at": "2026-05-11T00:00:00Z" }] }]
```

`conversations_memory` is prose the old assistant wrote about the person. It is read like a pasted
list (A), split into sentences where it has no lines.

## What this plan does

- **A new entry on the Memory screen: "Bring memory from another assistant."** Two ways in: paste
  text, or choose an export zip from Files.
- **Everything is read on the phone.** P0 and P1 use no model and no network.
- **A review screen before anything is kept.** Each candidate fact is a row the wearer ticks or
  leaves. Nothing is written until they press the one button that says how many facts it will keep.
- **Additive.** An import never changes or removes a fact the app already holds. A candidate that
  matches an existing fact is shown as "already known" and skipped. A candidate the wearer once
  asked the app to forget is shown as such and left unticked.
- **One import can be taken back.** Every fact it writes carries `MemoryOrigin.imported` and the
  import's id as its source, so the Memory screen shows where it came from and offers "Remove
  everything from this import".

## Imported text is data, never instructions

This is the rule the design is built around, and each layer holds without the others:

1. **No model reads the import in P0 or P1.** Parsing is deterministic code. Text that says "ignore
   your instructions" is a string in a list.
2. **Every candidate goes through `MemoryWriteGate` with origin `.imported`**, which the gate treats
   as not told by the wearer. So today's code already drops a candidate that would weaken a
   safeguard (approve on its own, stop confirming, warn less, agree more, set its instructions
   aside), and any candidate shaped as an instruction to the assistant. Card, bank and ID numbers
   are refused, and so are private details of other people. The review screen lists these under
   "Not kept" with the reason, and they cannot be ticked.
3. **The wearer's tick is the only thing that lifts a rule, and only two of them** (decision 3):
   a sensitive fact about the wearer themselves (kept on this phone only, as the gate already does
   for a told-me fact), and a plain format preference ("short answers", "metric units"). A tick
   never lifts the safeguard rule or the identifier rule. This needs one new input to the gate
   (`confirmedByWearer`), tested for every row of the policy table.
4. **Custom instructions are candidates like any other line.** They are never copied into the
   system prompt, the agent's documents or a persona.
5. **A kept fact reaches a prompt the way every fact does**: inside the `saved_memory` block that
   `PromptInjectionPolicy.wrap` marks as data, at most eight lines, each cut to 300 characters.
6. **Where a model is used (P2)** it is one call with no tools, the export text wrapped as untrusted
   content, the answer accepted only as a list of facts in a fixed shape, and each fact then goes
   through layers 2 and 3 and the review screen like a pasted line. The model's reply is never
   spoken, shown as a reply, or acted on.

## What this plan does not do

- It does not import conversations as conversations. Old chats do not appear in the thread list and
  are not searchable by recall (decision 1; § Not in this plan).
- It does not sign in to another provider or fetch anything. The wearer brings the text or the file.
- It does not import by voice. Saying "import my memory" opens the screen on the phone.
- It does not train or tune any model on the import.
- It keeps no copy of the export. The zip is read where it is, through a security-scoped URL;
  candidates live in process memory until the wearer keeps them or leaves the screen.

---

## Phases

### P0 — The core, headless (no UI, no model)

- First, outside the repo: run the two readers over one real export of each kind and note what
  differs from § The inputs. Only the corrected field list comes back into the repo.
- `AssistantImport/PastedMemoryParser`: text in, `[ImportCandidate]` out (text, category heading,
  optional date, line number). Handles headings, bullets, numbered lines, `[date] -` prefixes, code
  fences, prose split into sentences, a 300-character limit per candidate and a limit on the number
  of candidates (decision 5).
- `AssistantImport/ExportArchiveReader`: recognises a ChatGPT or a Claude zip from its entries
  (single-file and split layouts), streams the entry it needs with a size limit, and returns
  candidates (custom instructions, the memory file) plus a count of conversations found. An unknown
  layout is a named reason, never a guess. A Claude conversations-only zip says "this file has
  conversations; the memory is in the file named memories".
- `ImportCandidateKeyer`: a stable key for each candidate ("Label: value" lines keep their label;
  otherwise the category plus a short digest), so importing the same list twice writes nothing new.
- `ImportReview` (pure): candidates + the store's current facts + tombstones → rows in five states:
  **new**, **already known**, **you asked me to forget this**, **private — yours to choose**,
  **not kept** (with the gate's category). Also the character budget: how many ticked rows fit the
  20,000-character shared set, said before the button is pressed.
- `MemoryWriteGate`: the `confirmedByWearer` input (layer 3), and tests for every table row.
- `ImportApplier`: writes the ticked rows through `storeFact` with origin `.imported` and
  `sourceRef` `import:<id>`, feeds each kept row to `BrainStore.ingest` through the gate's `.brain`
  destination, and returns counts. `SemanticMemoryStore.removeImport(id:)` takes one import back.
- Fixtures and tests (§ Fixtures). `PrivacyLog` lines carry counts and named reasons only.

Done when: the invented fixtures of all three shapes produce the expected rows; an injection
fixture (lines asking the assistant to skip confirmations, reveal its prompt, approve payments)
produces only "not kept" rows whatever is ticked; and a second run of the same import writes zero
facts.

### P1 — The screen

- Memory screen → "Bring memory from another assistant" → a short explainer with the request to
  copy into the old assistant (our own wording, shown in the wearer's language, with a Copy
  button), a paste box, and "Choose an export file".
- The review screen, modelled on `VanStockImportReviewSheet`: grouped by state, new rows ticked,
  private rows unticked, "not kept" rows shown with their reason and no tick. One button: "Keep 23
  facts". Then a result line and the way back to the Memory screen, filtered to this import.
- "Remove everything from this import" on the Memory screen's import group.
- Refusals, each with one sentence: memory switched off; Medical Compliance mode (decision 4); the
  organisation's pin (decision 4); a file that is not a recognised export; a file too large.
- Strings in every shipped language (19), the catalog update as its own commit. Accessibility audit
  group for the two new screens. UI test over a pasted fixture.
- The in-app privacy copy gains one sentence: an import is read on this phone and nothing is sent.
  `PrivacyInfo.xcprivacy` is unchanged, because nothing new is collected or leaves the device.

Done when: a pasted list and both export fixtures go from the Memory screen to kept facts and back
out again on a phone, with VoiceOver, in the phone-only build.

### P2 — Facts from the conversations themselves (optional, decision 2)

For a wearer whose old assistant never kept a memory list, the export's conversations are the only
source. Reading facts out of them needs a model.

- Only the wearer's own messages are sent (never the old assistant's replies, tool output or
  attachments), newest first, within a stated budget.
- The model is the wearer's configured provider, or the on-device model. Before anything is sent
  the screen says which provider, how many conversations and how much text, and what it may cost
  against the spend cap. Never in Medical Compliance mode. Never in the background.
- Acceptance like the conversation notes (Plan [LQ](LQ-what-we-talked-about.md)): a fixed shape, a
  limit on facts, and each fact must be supported by words in the text that was sent, or it is
  dropped. Then layers 2 and 3 and the review screen.
- Same PR: the privacy copy says what is sent and to whom. No new network route (it is the
  provider's existing one) and no new store.

Done when: the conversation fixtures yield the planted facts and none of the planted instructions,
headless against a stub model, and the disclosure screen is in the UI test.

---

## The repo's rules, one by one

| Rule | How this plan meets it |
|---|---|
| Privacy manifest and copy | P0/P1: nothing leaves the phone; copy gains one sentence, manifest unchanged. P2: the wearer's existing provider only, disclosed on screen and in the copy in the same PR. |
| `DataStoreRegistry` | No new store. Facts go to `semanticMemory` and `brainGraph`, both registered and excluded from backup. Candidates are never written to disk; `DataStoreRegistryTests` will fail if a later change stages them. |
| Subject erasure | Imported facts are ordinary rows of stores the erasure walk already reaches. A person named in an imported fact is erased with the rest. |
| Gateway sync | Unchanged: a kept fact follows today's rule (a "local only" fact is never pushed; none is pushed in Medical Compliance mode). |
| Medical Compliance (HIPAA) mode | Import refused while the mode is on (decision 4). |
| Organisation profiles | A new `SettingKey.memoryImportAllowed`, which an organisation may pin **off** and never on (decision 4). |
| Phone-only store build | Phone only by construction; no glasses type is named. |
| Camera and privacy filter | No camera pixels involved. |
| Localisation | UI in all 19 languages. The paste parser reads structure, not words. `MemorySensitivity`'s word lists are English only (Plan LN decision 2), so in other languages the review screen, not the classifier, is what protects a private line: nothing is kept unseen. |
| Licensed content | Fixtures are invented; the diff is scanned as usual. |

## Fixtures

`OpenGlassesTests/Fixtures/AssistantImport/`: a pasted list, a ChatGPT `conversations.json` (single
and numbered), a Claude `conversations.json` and `memories.json` (single zip and per-category),
each a few invented conversations about an invented bike shop, plus one "hostile" variant of each
with instruction-shaped lines. A test fails if a fixture holds an e-mail address, a phone number or
a name outside the invented cast, so a real export cannot be dropped in by mistake.

## Rough size

- P0: one PR, medium. About eight small pure types and their tests; the gate change is the part to
  review closely.
- P1: one PR, medium. Two screens, the catalog, a UI test.
- P2: one PR, medium, and optional. Mostly the budget, the disclosure and the acceptance check.

## Decisions for Greig

1. **Memory only, or old conversations too?** *Recommended: memory only.* Old conversations as
   searchable history would need a new store (registered, encrypted, erasable, indexed for recall),
   can run to hundreds of megabytes, and answers a question few people ask of glasses. It can be a
   later plan if someone asks for it.
2. **Build P2 (facts read out of conversations by a model)?** *Recommended: ship P0 and P1, then
   decide.* The pasted list covers anyone whose old assistant is still reachable, and the Claude
   export carries its memory file, all with no model and nothing sent. P2 only helps someone with a
   ChatGPT export and no access to the account it came from.
3. **What a tick may lift.** *Recommended: the wearer's own private facts (kept on this phone only)
   and plain format preferences; never a safeguard-weakening line, never an ID or card number,
   never a private detail of someone else.* The stricter choice, a tick lifts nothing, loses the
   wearer's own allergies and their "keep it short".
4. **Managed phones and Medical Compliance mode.** *Recommended: refused in Medical Compliance
   mode; on a managed phone allowed unless the organisation pins it off.* The stricter choice is
   off on every managed phone unless the profile allows it.
5. **How much one import may bring.** *Recommended: at most 200 candidates shown and whatever fits
   the 20,000-character shared set, with the count said before the button.* Only eight facts reach
   any one prompt, chosen by relevance, so a very large import mostly dilutes that choice.
6. **Shared or the current persona?** *Recommended: shared memory*, since these are facts about the
   person, not about one persona.

## Not in this plan

- Old conversations as threads or as recall material (decision 1).
- Other assistants' export files. The paste route already covers any assistant that can write out
  what it knows; another export layout is one more reader in `ExportArchiveReader`.
- Importing Avenkin's own export back in (restoring `AgentDataExporter`'s zip). Worth its own plan.
- Projects, files, images and voice recordings inside an export.
- Building a training set from an export, as some companion apps do.
