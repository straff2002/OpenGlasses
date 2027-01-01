# Plan PW — Setup by What You Want It For (pick a purpose, see the few switches that matter, come back any time)

**Status:** 🚧 P1 and P2 merged 2027-01-01 (#1763): the five lists, Set up in Things to Try, in settings search and
in Help, and the first run that leads into a list. Not yet run on a phone. P0 (showing the lists to three
people), P3 (the phone pass) and the new words' translations are left. The owner settled all seven
decisions the same day.
**Track:** App-wide, first use and settings.
**Builds on:** [Plan KH](KH-from-capabilities-to-use.md) (the "What do you want it for first?" choice,
the scenarios, Things to Try), [Plan NE](NE-settings-search-and-pins.md) (the settings index),
[Plan PL](PL-settings-you-can-walk-up.md) (Automation & Agents and The whole path).
**Works beside:** [Plan OS](OS-setting-up-by-ear.md) P2, which adds the Blind Assistant row to setup.

---

## Trigger

Someone who recommends the app said there are too many settings, that they wished for a wizard or
profiles, and that they need more time to understand each option. They also called the app very
advanced.

The owner, the same day: some people will want the complicated features, and we can enable those.

So there are two people to serve. One wants a useful app without reading
through roughly 110 settings screens. The other wants the advanced parts and cannot tell where to start.

## Outcome

- You pick **Everyday life** and see four rows: My Day, a morning briefing, Memory Suggestions, your
  home. You switch on the two you want and press Try it now.
- You pick **Automation and agents** and see the switch that lets Avenkin work on its own, pairing your
  computer, and tool servers, in the order they make sense.
- A month later you open Things to Try, press **Set up**, and pick a different one. What you turned on
  before is still on.
- Nobody has to open Settings to get a useful app, and nobody is shown a switch that does nothing on
  their phone.

## What exists today (read 2027-01-01, `main` at build 985)

| Piece | Today |
|---|---|
| The choice | Setup's last page asks "What do you want it for first?" and offers Everyday life, Reading and seeing, Getting around, Work. |
| What it changes | The order of the suggestion cards, and the first thing tried. **It changes no setting.** |
| Asking again | The Voice tab's Things to Try card asks the same question, until it is closed or three ideas have been tried or dismissed. After that nothing asks it. Setup itself cannot be reopened. |
| Off by default, and useful | My Day, its morning briefing, Memory Suggestions, saving where you parked, translated captions, Reading Accessibility, letting Avenkin work on its own. |
| Already on | Memory, AI Smart Home Control, AI Messaging, Health Summaries. These need no row unless something is still to be connected. |
| The advanced path | Automation & Agents suggests one thing to try next, and The whole path lists its four stages. Both are only found by opening that screen. |
| Finding a screen | `SettingsIndex` names the screens and most settings, where each opens, and when a company, Simple Mode or the build hides it. It does not know about Medical Compliance or purchases, and it hides a row that is waiting on another switch. |
| Company phones, and phones with Field Assist | Not offered the choice. They go straight to the job. |

## Design

### A list, not a profile

Picking a purpose opens a short list. It writes nothing by itself. Every change is a switch the person
moves, or a screen they open to connect something.

Profiles that set many things at once were considered and left out:

- Switching between them would overwrite what someone chose by hand.
- When something changed, nobody could say which choice did it.
- People want more than one. Someone can want Everyday life and Automation and agents.

So the purposes are not exclusive, nothing is "active", and opening a second list leaves the first
one's switches alone.

### The five lists

Each has at most five rows. A row that is already done says so and stays, so the list also answers
"what is on?".

| Purpose | Rows, in order |
|---|---|
| **Everyday life** | My Day (switch) · Morning briefing (switch, needs My Day) · Memory Suggestions (switch) · Apple Home (permission) · Home Assistant (connect) |
| **Reading and seeing** | A model that can see pictures (connect, only when the chosen one can't) · Blind Assistant (the row from Plan OS P2, when built) · Reading Accessibility (switch) · Describe Screenshots (connect) |
| **Getting around** | Location (permission) · Save where you park (switch) · My Day, for when to leave (switch) · Translated captions (connect) |
| **Work** | My Day (switch) · Email and Message Checks (connect) · Meeting Records (connect) · My Manuals (connect, only for someone who has it) |
| **Automation and agents** | Email and Message Checks (connect) · Let Avenkin work on its own (switch) · Your computer (connect, needs the switch) · Tool servers it can use (connect) · The whole path (link) |

The rows are where P0 starts, and P0 may change them. Each answers to one test: would someone who
picked this purpose miss it if it were off?

### The advanced list

- It is a purpose like the others, last in the list, so an experienced person finds it on day one and
  everyone else reads past it.
- It leads with the daily check, which needs no switch, then the switch. That is the order Plan PL
  settled on.
- It repeats no explanation. The whole path stays the one place that describes all four stages.
- Running your own agent server and coding agents are reached through The whole path, not given rows.
  They are for the few who already have one.
- It does not turn on Experimental features, and it does not change what must be asked first.

### Rules

1. **Nothing is switched on by picking a purpose.** No row is on beforehand unless it was already on.
2. **A consent keeps its own switch and its own words.** Anything that sends something new off the
   phone is a *connect* row that opens its own screen, never a switch in the list. That covers
   translated captions, which can send sound to a cloud service.
3. **Never offered here:** sharing health data with the AI, Memory Enrichment, Medical Compliance, and
   anything Experimental.
4. **A row is drawn only where it works.** A setting hidden by a company, Simple Mode, Medical
   Compliance, a phone without glasses support or a missing purchase is left out. The index already
   decides the company, Simple Mode and glasses cases, and is asked rather than copied. Medical
   Compliance and purchases are checked here, with the rule each feature already has.
5. **A row that needs another is dimmed, and says which.** It does not appear from nowhere. The index
   would hide it, so the two gates that mean "waiting" (My Day, and working on its own) are read apart
   from the ones that mean "not for this phone".
6. **Permissions are asked when the row is used,** never on opening the list.
7. **No row on the first screen of Settings.** It lives in Things to Try, and in settings search as
   "Set up".
8. **No introduction and no footers that only explain.** A title, one line and a switch.

### Where it appears

- **First run.** The last page asks as now, with the fifth purpose added. Its button becomes
  **Continue**. Setup closes and the chosen list opens over the Voice tab, with **Try it now** at the
  bottom, which runs the same first turn as today. **Skip for now** still goes straight in.
  The list opens after setup because most of its rows open screens that need the running app.
- **Things to Try.** A **Set up** row at the top opens the five purposes. Unlike the Voice tab's card, it stays.
- **Settings search.** "Set up", "wizard", "profile", "get started" and "recommended" find it.
- **By voice.** "Help me set up" gets a topic in the app's own help, which names the place. Nothing is
  switched by voice in this plan.

A company phone, or one with Field Assist, keeps the first run it has. Someone who uses Field Assist
on their own phone still finds Set up in Things to Try. A company phone shows it only if the company
opened Everyday.

### How it is built

- `SetupPurpose`: the five purposes. Its own type, not a new `ScenarioIntent` case: a stored intent an
  older build does not know would make that build drop the whole Things to Try record. Four of them map
  to an intent, and the fifth has none.
- `SetupListCatalog` (pure data): for each purpose, its rows. A row names an entry in `SettingsIndex`,
  so its title, its screen and its hiding rule come from there, plus what kind of row it is and what
  it needs first. Morning briefing, saving where you park and The whole path have no entry of their
  own and get one. Location and Apple Home are permissions, so those rows name the permission.
- `SetupListState` (pure): from a plain reading of the phone gives, per row, done, off, waiting on
  another row, or not drawn.
- `SetupListStore`: reads the settings and writes through the setters that exist. My Day and Memory
  Suggestions go through `SettingsGroupStore`, so Everyday shows the same thing.
- **Some switches do part of their work in their own screens,** so one turned on here would only half
  work. Each needs one writer that both places call:
  - Letting Avenkin work on its own starts and stops the scheduler from the Automation page.
  - Saving where you park asks for location from the Parking page.
  - Morning briefing asks for notifications when it is turned on, and that has to happen here too.
- **Reading Accessibility needs a fix first.** Its tools are added only while the app starts
  (`NativeToolRegistry.init`), so by the code, turning it on does nothing for a spoken request until
  the app is next opened from closed. That is true of its own screen today, whatever happens to this
  plan. It was read in code and not tried on a phone.
- Nothing new is stored beyond the list the last page of setup asked to open, which joins the Things to
  Try record and is cleared as the list opens. That record is already in the data store list.

## Phases

- **P0, on paper.** Put the five lists in front of three people, the one who made the comment if they
  are willing. Ask which purpose they would pick, which rows they would turn on, and what is missing.
  No code.
- **P1, the lists.** The types above, the shared writers, the Set up screen, its row in Things to Try and its search entry. Useful to
  everyone who already has the app. Tests listed below.
- **P2, first run.** The fifth purpose, Continue, and the list after setup.
- **P3, a phone pass.** A new install; an existing one; VoiceOver through one list; the largest text
  size; one right-to-left language. New words go to the string catalog in a change of their own.

P1 and P2 are built now, in one pull request, and P0 runs beside them: what it finds changes the lists,
which are data. The Reading Accessibility fix is a change of its own.

## Tests

- Every row names a real index entry or a permission, and no list has more than five rows or the same row twice.
- Opening a list, or moving between lists, writes nothing.
- No list holds a setting from rule 3, and every row that sends something new off the phone is a
  connect row.
- A row hidden by the index is not drawn: checked for a company phone, Simple Mode, Medical Compliance
  and a phone without glasses support.
- Morning briefing waits for My Day, and Your computer waits for the switch.
- Turning on a switch here and on its own screen leaves the phone in the same state: the scheduler,
  the location question and the notification question.
- Reading Accessibility turned on while the app runs is offered to the model on the next turn.
- A stored record without the new field still reads, with its tried and dismissed ideas intact.
- The first-run button still runs the same first turn for each of the four purposes.
- `OnboardingFlowTests`, `SettingsIndexTests` and `ScenarioIntroCardTests` cover the changed screens.

## How we'll know

The app sends no usage data, so this is checked by watching people:

- Three new users each finish setup with at least one useful thing switched on, without opening
  Settings.
- Someone who already had the app finds Set up without being told where it is.
- Someone who wants the advanced parts pairs a computer or adds a tool server on the first day.

## Decisions

**Taken by the owner, 2027-01-01. The first six are as recommended; the seventh is not:**

1. **A list you switch yourself,** not profiles that switch for you.
2. **Automation and agents is shown to everyone on first run,** last in the list.
3. **The list comes before the first try,** with Try it now at the bottom of it.
4. **The five lists start as the table has them,** and P0 changes them.
5. **My Manuals is under Work only for someone who has it,** so setup never sells anything.
6. **It is called "Set up",** and the fifth purpose "Automation and agents", to match Settings.
7. **Build it now.** The recommendation was to wait for the App Store launch, since P2 changes the first
   thing every new person sees.

## Out of scope

- Hiding advanced settings, or folding Settings by level. It was built in Plan DE and removed in
  Plan HA.
- Simple Mode, which is for handing the phone to someone else.
- Moving settings between screens. That is Plan PL P4 and P5.
- Describing each setting in the app. Help and "how do I…" already answer that.
- Changing any default. Everything here is off until someone turns it on.
