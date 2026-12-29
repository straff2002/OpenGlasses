# Plan PD — Job Dimensions and a Size Check (sizes kept on the job, and "will it fit?" worked out by the app)

**Status:** 🚧 Drafted 2026-12-28. P0 and P1 are merged, P2 is built and in a PR; P3 and P4 are not built. **All eight decisions taken
2026-12-28 as recommended.**
**Track:** the size check is a free tool for everyone. Dimensions on a job are Field Assist.
**Builds on:**
- Plan [GB](GB-field-test-round-3.md): `SpokenReading`, the `reading` tool and corrections.
- Plan [MV](MV-manuals-a-small-model-can-use.md): `ExactToolReply`, a tool's answer said word for word.

**Leaves room for:** Plan [JX](JX-journeyman-engine.md) §3 (instruments over Bluetooth) and Plan
[GZ](GZ-expert-annotations.md) (marks on a picture). Neither is needed here.

---

## Trigger

"The gap is 900 wide." Later: "Will this cupboard go in the space?"

The assistant can often answer that today, because it still has the sentence. Three things are weak:

1. **The model does the sum.** It converts units and compares sizes itself. A 895 mm cupboard in a
   900 mm gap leaves 5 mm, which is no place for a guess.
2. **A saved size has no number in it.** A reading's value is text, as said. "36 and a quarter" can't
   be compared with 920 mm.
3. **Most models don't see saved readings.** See the finding below.

## Found while drafting

`FieldSessionService.promptContext`, which feeds the cloud models and live conversations, never lists
the job's readings. `FieldSessionContextSnapshot.entries` builds the job's working memory from the
audit log, and handles the technician's own words, team learnings and capture records. The
`reading_recorded` and `reading_corrected` events fall through its `default`. `field_session recall`
uses the same entries, so it can't find them either, although its description offers "readings".

A spoken reading is still known through the sentence it was said in. A reading taken from a photo has
no such sentence, so once that turn has left the conversation the model no longer knows the value. One
from a connected tool would never be known at all. The downloaded on-phone model is given the
readings directly (`localPromptContext`), so the two paths disagree. This is P0, and can ship alone.

## What it does

**Two separate things.** The size check is a tool. Dimensions are part of the job. The tool can use
the job's dimensions, but needs neither a job nor Field Assist.

### Anyone, with no job

> "Will a cupboard 895 wide, 600 deep and 2100 high fit a space 900 by 620 by 2400, in millimetres?"
>
> "It fits. 5 millimetres to spare in width, 20 in depth, 300 in height."

Nothing is saved.

### On a job

> "The alcove is 900 wide." → "Alcove width, 900 millimetres."
>
> "And 620 deep." → "Alcove depth, 620 millimetres."
>
> "Will a cupboard 895 by 600 go in the alcove?" → "Width and depth fit, with 5 and 20 millimetres to
> spare. I don't have a height for either."

The dimensions print in the work record, and any later question on the job can use them.

## Design

### 1 · `Length`: exact, in both systems

A whole number of nanometres. One inch is exactly 25,400,000 nm and 1/64 inch exactly 396,875 nm, so
metric sizes and inch fractions are both exact and no `Double` is involved. Pure.

- **Reads:** `900 mm`, `90 cm`, `1.2 m`, `1,2 m`, `36 1/4"`, `36.25 in`, `6' 4 1/2"`. Fractions down
  to 1/64.
- **Refuses, with a sentence:** no unit, a fraction it can't hold exactly, zero, a negative.
- **Never guesses the unit.** 900 is not assumed to be millimetres (Decision 3).
- **Prints in the system it was said in,** with the other system only when asked or when a check
  mixes the two.

### 2 · The size check

A read-only native tool, `size_check`. The model says what to compare; the app does the arithmetic
and writes the answer.

| Action | Takes | Answers |
|---|---|---|
| `fits` | a space and an item, each as sizes or as the name of something on the job; an optional gap to leave | each side's spare or shortfall, then the verdict |
| `area` | a length and a width, or a named room | floor area, and the distance round it |

**Verdicts**

| Verdict | When |
|---|---|
| Fits | every side is known for both, and every side has room |
| Doesn't fit | any known side is too big. Said even when other sides are missing |
| Too close to call | the spare is smaller than the measuring doubt (Decision 4). "Measure again" |
| Not enough to say | no known side fails, but one is missing. It names the missing side |

**Rules**

- "Fits" is never said with a side missing.
- Height stays height. If the item fails as given but fits with width and depth swapped, the answer
  says so. It is never tipped on its side.
- The app adds no clearance of its own. A gap for air or a door comes from the wearer or from a cited
  manual page, and the answer repeats it.
- The answer is about the opening only. A tight fit adds one short reminder: skirting, walls out of
  true, and the way in.
- A size judged from a picture by eye is never an input. A size **read** from a label or drawing is,
  and is said back first.
- `size_check` joins `ExactToolReply.tools`, so the downloaded model says the answer unchanged. Other
  models receive it as the tool's result.

### 3 · Dimensions on a job

A dimension is a reading with three more optional fields, not a second store:

| Field | Example |
|---|---|
| `subject` | "alcove", "kitchen", "cupboard" |
| `side` | width, height, depth, length, diameter |
| `nanometres` | 900000000 |

`value` and `unit` still hold what was said. Being a reading, a dimension gets corrections, the work
record, the expert handover and the connector write-back without new plumbing. A reading without
these fields stores exactly what it stores today.

- **Taking one:** the `reading` tool gains `subject` and `side`. The reply is the size as the app
  understood it, so a misheard number is heard at once. "No, 890" corrects it, as now.
- **When the model leaves the fields out:** "alcove width, 900 mm" is still taken as a dimension,
  because the name ends in a side and the unit is a length. Downloaded models' router only knows a
  quantity.
- **The job's unit** is the last size's. Feet are not carried over ("30" after "6 ft" can be inches),
  nor is a unit that would make the size longer than 20 m: both are asked again.
- **When unsure, it asks before saving:** no unit, or no way to tell which side.
- **Several of the same side:** walls are rarely square, so "top 902, bottom 897" keeps both. A check
  uses the smallest for a space and the largest for an item, and says which.
- **They belong to the job, not to one machine.** Readings are shown per unit
  (`belongsToCurrentEquipment`, `unitScope`). A room does not change when the technician moves to the
  next unit, so dimensions are listed for the whole job.
- **Same name, two things:** the check asks which. It never picks. "Cupboard" with a left and a right
  one on the job is asked about, and so are two sizes of one side more than a tenth apart, which are
  taken for two things and not one uneven wall (a starting figure).
- **A size given with the question comes first.** A saved one only fills a side nobody gave, and the
  answer says so.
- **In the record:** a "Dimensions" block grouped by subject, apart from the other readings. Avenkin
  Office reads the record's readings and ignores fields it doesn't know, so it lists a size as an
  ordinary reading ("alcove width 900 mm") under the unit it was taken on (code checked 2026-12-29).
  Grouping sizes there is a change to the office, not part of P2.
- **Source:** said, typed, or read from a photo today. JX §3 can add an instrument without changing
  the shape. GZ or a later plan can point a line on a photo at a reading's id.

### 4 · Every model sees the job's readings

`promptContext` and `recall` list current readings, dimensions included. A corrected value never
appears as current. The list is bounded, newest first, and says when some were left out. Values are
quoted data, as the other records are. A live conversation gets the list when it starts and hears
later ones through the tool's result.

## Phases

| Phase | What | Status |
|---|---|---|
| P0 | Current readings in `promptContext` and `recall`, for every reading. Ships alone | Merged, [PR 1667](https://github.com/straff2002/OpenGlasses/pull/1667), 2026-12-29 |
| P1 | `Length`, the parser, `size_check` with typed-in sizes, free, no job needed | Merged, [PR 1668](https://github.com/straff2002/OpenGlasses/pull/1668), 2026-12-29 |
| P2 | `subject`, `side` and `nanometres` on a reading; the `reading` tool; the record's block; `size_check` by name | [PR 1710](https://github.com/straff2002/OpenGlasses/pull/1710), 2026-12-29 |
| P3 | Dimensions listed on the Job tab, added and corrected by hand; catalog sync | Not built |
| P4 | Device pass, below | Not built |

### Tests

- **`Length`:** every accepted spelling; 1/64 inch to millimetres and back exactly; comma decimals;
  every refusal.
- **`size_check`:** each verdict; a miss by one 1/64 inch; mixed units; a missing side never gives
  "fits"; the width and depth swap; an asked-for gap; two of one side.
- **Readings:** an old job file decodes and re-encodes unchanged; corrections carry the new fields;
  dimensions survive a move to the next unit; two subjects with one name are asked about.
- **P0:** a photo reading reaches the cloud context and `recall`; a corrected value is not listed as
  current; the bound holds.
- **Guards:** the tool's effect class, private conversations, on-device tool set and activity titles
  all have a guard test that fails until a new tool is entered. `size_check` is a read.

### P4 · Device pass

1. Say ten sizes through the glasses with a drill or fan running: millimetres, inches and fractions.
   Count the ones read back wrong.
2. Ask "will it fit?" on a cloud model, the downloaded model and a live conversation. The figures must
   match.
3. Measure a real gap and a real cupboard, ask, then try it.

## Not in this plan

- A Bluetooth tape or laser measure: JX §3, once a maker's terms are known.
- Lines drawn on photos.
- Floor plans, 3D models and any size worked out from a picture. Plan
  [LI](LI-where-things-are-kept.md) leaves room maps and floor plans out too.
- The way in: doors, stairs and turning a corner. The answer mentions it and does not work it out.

## Decisions (all taken 2026-12-28, as recommended)

| # | Question | Decision |
|---|---|---|
| 1 | Is the size check free, with or without a job? | Yes. It is arithmetic, and useful to anyone |
| 2 | Are sizes kept outside a job? | Not in this plan. The tool uses what was said; a wearer who wants to keep one can ask for a note |
| 3 | A number with no unit? | Ask once per job, then use that unit until told otherwise. With no job, ask each time |
| 4 | How close is "too close to call"? | Under 3 mm (1/8 inch for inch sizes). A starting figure, not a measured one; the device pass should test it |
| 5 | Confirm each dimension before saving? | No. Say it back and save it; ask first only when something is missing. A yes for every size is slow with full hands |
| 6 | Extend the reading, or make a separate dimension list? | Extend it. Corrections, the record and handover already work |
| 7 | Does P0 go first, alone? | Yes. It fixes photo readings for every trade today |
| 8 | Should `area` be in the first version? | Yes. A room's floor area is the other question people ask, and it uses the same parts |
