# Plan NE — Settings Search and Pins (find any screen or setting by typing, and keep the ones you use most at the top)

> **Changed by Plan [NO](NO-one-report-screen.md) P2 (written 2026-12-01, not yet compiled):**
> `send-a-report` replaces `send-todays-activity`, `report-a-problem` and `export-diagnostics`. The old
> names still find it. A pin for an old id becomes a pin for the new one
> (`SettingsIndex.replacements`), which is how an id can be replaced without losing a pin.

**Status:** 🚧 P0–P2 built 2026-11-25 (headless: focused suites green; checked by CI, no local Release build); P3 catalog
sync + translation owed as its own PR; P4 deferred. Built on the recommended answers below (still
the owner's to change). The index holds 172 entries: 87 screens (15 categories' own screens and 72
screens inside them) and 85 individual settings. See "As built" at the end for where the build
differs from the design. The search field's prompt was too long for the largest text sizes, so it
was changed on 2026-12-02 (see "The prompt"; a look on a phone is owed). So were the app's twelve other
search boxes (see "The other search boxes" at the end; phone checks owed).

## Why

A tester wrote on 2026-11-25: the app is great, and they wish Settings had a search and a way to pin
the settings they use most.

Settings has 9 hub rows over 15 categories, roughly 110 screens behind them, and many more switches
on those screens. Plan HA chose not to have a settings-wide search. The concern was managed phones:
a search must never show a technician a setting their organisation hides, and a Simple Mode phone
must not show what Simple Mode hides. This plan keeps that guarantee. Search and pins draw only from
what the person in front of the phone may see, so they cannot reach anything the hub could not.

Today the only search near Settings is the tool list's (`ToolsSettingsView`, a substring match on one
screen). There is no index of screens or settings, and `SettingKey` (the organisation's allow-list)
carries no display names, so the index has to be written down.

## What the person sees

- **A search field at the top of Settings** (iOS's own prompt, "Search"). Typing replaces the hub with
  results. Each result shows its name, an icon for its category and where it lives ("Assistant ›
  Voice & Triggers"). Tapping a result opens that screen. For a setting, it opens the screen the
  setting is on.
- **Results cover screens and individual settings.** "memory" finds What Avenkin Remembers, User
  Memory and Memory Suggestions. "hipaa" finds Medical Compliance. A few plain keywords per entry
  catch the words people use ("blur", "faces", "wake word", "hey", "dark").
- **A pin on every result.** The button at the end of each result pins it, and pressing it again
  unpins it. Pinned entries appear in a **Pinned** section on the hub, between the Organisation
  section and the category rows. A pinned row's context menu (also offered to VoiceOver as actions)
  has Unpin, Move Up and Move Down. Up to 8 pins. The section is not drawn while nothing is pinned.
- **Nothing hidden ever shows.** A setting hidden from a technician, a category Simple Mode hides, a
  glasses screen on a phone-only build or on a phone without glasses support, Agent Mode screens
  while Agent Mode is off: none of these appear in results or pins. A pin that becomes hidden (a
  profile arrives, Simple Mode goes on) is not drawn, and it is kept, so it comes back when the
  screen does.
- **Lock Settings still locks.** While the owner gate's cover is up there is no search field and no
  pinned section.

## Design

### P0 — the index, the filter, the ranking and the pins (pure, headless)

All of this lives in `OpenGlasses/Sources/Services/SettingsHub/`, beside `SettingsCatalog` and
`SettingsGroupCatalog`, and follows their rules: pure data and pure functions, with no `Config`, no
`UserDefaults` and no views.

- **`SettingsIndexEntry`** has these fields:
  - `id`: stable, a short kebab-case string. Pins store it, so **never change one**.
  - `title`: `String(localized:)`, reusing the exact English the screen draws, so the existing
    translations apply.
  - `keywords`: `String(localized:)`, comma-separated.
  - `kind`: `.screen` or `.setting`.
  - `category`: `SettingsCategoryID`.
  - `destination`: `SettingsDestination`.
  - `gate`: `SettingsIndexGate`.
- **`SettingsDestination`** has one case per openable screen, plus `.category(SettingsCategoryID)`
  for a setting drawn on a category's own screen. The view mapping is an exhaustive switch in a view
  file, so a new case cannot compile without a screen.
- **`SettingsIndexGate`** says what besides the category decides visibility. It is a list of
  conditions, all of which must hold:
  - `.managed(ManagedSetting)`: the existing `.key`, `.area`, `.row(in:)` or `.tool`.
  - `.glassesBuild`: not the phone-only build.
  - `.glassesSupported`.
  - `.agentMode`.
  - `.fieldAssistUnlocked`.
  - `.watchInstalled`.
  - `.notSimpleMode`.
  - `.myDayOn`.
- **`SettingsIndex.entries`** is the whole index, written down. Dynamic rows (one per vault, per
  handover or per add-on) are not indexed; their parent screen is.
- **`SettingsSearchConditions`** is a plain value. It holds Simple Mode, the
  `ManagedSettingsContext`, the `SettingsHubPhone`, whether the build is phone-only, whether
  Assisting is present, and the runtime switches the gates read. The view builds it from `Config`,
  `AdminGate` and the services.
- **`SettingsIndex.visible(in:)`** keeps an entry only when all of these hold:
  1. Its category is in `SettingsHub.visibleCategories(simpleMode:in:on:assistingPresent:)`.
  2. `SettingsVisibilityPolicy.presentation(.category(c), in:)` is shown.
  3. Every `.managed` condition's presentation is shown.
  4. Every other condition holds.

  `.readOnly` counts as shown, which matches what the screens draw: the `alwaysShown` protections
  are visible and locked.
- **`SettingsSearch.results(for:in:)`** matches case- and diacritic-insensitively, in the current
  locale. Every word of the query must appear in the title, the keywords or the breadcrumb. Matches
  rank in this order:
  1. title starts with the query;
  2. a title word starts with a query word;
  3. title contains it;
  4. a keyword matches;
  5. only the breadcrumb matches.

  On a tie, screens come before settings, then index order. A blank query has no results.
- **`SettingsPins`** is a value type: an ordered list of ids, capped at 8. It has `pin`, `unpin`,
  `toggle`, `move(up:)` and `move(down:)`, and drops duplicates and unknown ids on read.
  `SettingsPins.visible(in:)` resolves the ids through `SettingsIndex.visible`.
- **`SettingsPinStore`** reads and writes `[String]` at `settingsPinnedEntries` in a `UserDefaults`
  it is given (defaulting to `.standard`), so tests use their own suite.

### P1 — the hub

- `SettingsView` gets `.searchable(text:placement:prompt:)`. It is attached only while the owner
  gate is not covering the hub. With a non-blank query, the page's body becomes the results list.
  With no results, it says *No settings match “⟨query⟩”*.
- The **Pinned** `OGSection` goes between the Organisation section and the category rows.
- Opening a result or a pin sets `@State openedEntry`. It is pushed by its own
  `.navigationDestination(item:)` into **`SettingsIndexDestinationScreen`**, which re-reads
  visibility on every draw, as `SettingsHubRowScreen` does. A hidden entry draws `ManagedHiddenScreen`
  rather than the screen. This way a pushed sub-screen never skips the category's lock.
- The existing call expressions that `SettingsHubTests` reads from `SettingsView`'s source stay
  verbatim.

### P2 — guards

- **Nothing hidden leaks.** The test sweeps every entry across the unmanaged, technician (standard,
  all-locked, partly open), administrator and ceilings-only contexts, Simple Mode on and off, glasses
  and no glasses, and the phone-only build. It asserts that no visible entry belongs to a hidden
  category or carries a hidden `ManagedSetting`. It also asserts that search results and visible pins
  are always a subset of `visible(in:)`.
- **The index stays complete.** Every screen in `SettingsHubTests.inventory`, and every switch title
  `SettingsGroupCatalog` draws, has an index entry, or an exemption with a written reason.
  `InfoToggle("…")` titles in the settings screen files are checked the same way. A new screen or
  switch without an entry fails the suite.
- **Ids are stable and unique.** There is a pinned list of ids, and every `SettingsDestination` has
  at least one entry.

### P3 — the words (own PR)

Sync the new strings into the catalog (Pinned, Pin/Unpin, Move Up/Down, the
no-results line and the keywords), and translate them into the complete languages. Titles reuse
existing keys, so they are already translated. Until P3, keywords match in English only.

### P4 — deferred

Opening a found setting scrolls its screen to it and briefly highlights it. That means giving each
indexed row an id inside its `Form`, which is a change to many screens. It waits until people have
used P1.

## Decisions (recommendation first; built on the recommendation)

1. **Index screens and individual settings, not screens alone.** Recommended, and what the owner
   asked for on 2026-11-25. Most searches are for a switch ("blur faces"), not a page.
2. **The index is written down, not scraped from the views at runtime.** Recommended. SwiftUI cannot
   enumerate a `Form`'s rows, and the screens' titles are `LocalizedStringKey` literals that can't be
   read back. The completeness guard (P2) stops the list from drifting.
3. **Read-only settings appear; hidden ones never do.** Recommended. This is what the screens draw.
4. **Pins are per phone and not set by an organisation profile.** Recommended for now. A profile key
   for starting pins can follow if an organisation asks.
5. **At most 8 pins.** Recommended. More than that and the hub stops being the hub.
6. **A pin that becomes hidden is kept, not dropped.** Recommended. It reappears when the screen
   does, and a technician never sees it in the meantime.
7. **Pins appear above the category rows, below the Organisation section.** Recommended. The status
   card stays on top.

## Out of scope

Searching content (manuals, memories, notes); voice search of settings ("open blur faces settings"
is a later tool); syncing pins across devices.

## As built (2026-11-25)

Files: `Services/SettingsHub/SettingsIndex.swift` (entries, gates, destinations, conditions,
`visible(in:)`, `opens(_:in:)`, breadcrumbs), `SettingsSearch.swift`, `SettingsPins.swift`
(`SettingsPins`, `SettingsPinStore`); `App/Views/SettingsSearchViews.swift` (the search field
modifier, results page, Pinned section, `SettingsIndexDestinationScreen`); `SettingsView.swift`
(body split into the search/hub swap and `hub`); tests `SettingsIndexTests`, `SettingsSearchTests`,
`SettingsPinsTests`.

Where it differs from the design above:

- **`SettingsDestination` is two-level**: `.category(SettingsCategoryID)` and
  `.screen(SettingsScreenID)`, with `SettingsScreenID` a `CaseIterable` enum of the 72 screens. This
  keeps "every destination has an entry" and "the view switch builds each screen" testable without a
  hand-kept `allCases`. The view switch over `SettingsScreenID` is exhaustive.
- **`gate` is a list** (`[SettingsIndexGate]`), with more conditions than the design names:
  `.groupMember(SettingsGroupMemberID)` (an Everyday row, gated by
  `SettingsGroupCatalog.presentation(of:in:)`, which already combines the category, key, tool and
  "also opened by" locks), `.categoryVisible(_)` (Display Backend needs Display & HUD visible, as the
  Glasses page does), `.phoneOnlyBuild` (the teleprompter lives under Hardware & Privacy there),
  `.fieldAssistOn` (Field Assist's job settings are drawn only while it is on) and
  `.healthLinkUnderDevices` (Health & Fitness under Devices & Privacy, where Everyday is not on the
  hub).
- **An opened result re-checks its screen, not the setting** (`SettingsIndex.opens(_:in:)`): a
  screen entry for the destination must be visible. A switch moved on that very screen (Agentic
  Features off, say) does not take the screen away under the person; a lock, Simple Mode or a
  profile still does. A test holds that every visible entry's screen opens.
- **Pins are moved among the visible pins**: `move(up:among:)` passes the previous *drawn* pin, so a
  pin kept while hidden never makes a move look like nothing happened. A full list (8, hidden pins
  included) disables the pin button on an unpinned result.
- **The breadcrumb** uses " › " between the hub row and the screens; a category's own screen shows
  where it sits ("Assistant" for Voice & Triggers, "Settings" for a category that is its own row).
- Screens built in their parent with the parent's state (Smart Routing, Hardware & Privacy) are
  built with that state seeded from `Config` the same way, and Hardware & Privacy writes the
  microphone back on leaving, as Devices & Privacy does.
- **Not indexed, with reasons in the tests:** the Temple Taps screen's own switch (the screen's
  entry opens it), the per-trigger Hands-Free switches (the Hands-Free Triggers entry), and the
  Display & HUD link on the Glasses page (the category's entry). Dynamic rows (per vault, model,
  add-on, handover) are not indexed; their screens are. Things to Try, About and the Organisation
  section are on the hub, not behind it.

## The prompt (2026-12-02)

The field first used its own prompt, "Search Settings". Apple's accessibility audit of the hub
(`SettingsAccessibilityTests` at the default text size, `DynamicTypeAccessibilityTests` at the
largest) reported it as text that may be clipped. That went unnoticed because the nightly audit ran
no tests from 11 to 30 November.

**The audit was right.** iOS keeps a search prompt on one line and shrinks one that doesn't fit.
Nothing was cut off, but "Search Settings" was drawn smaller than the chosen size at the largest text
size, and smaller still once the field was tapped. The French, Ukrainian, Hungarian and Arabic prompts
also shrank at that size. Typed text isn't shrunk. It stays at the chosen size and scrolls.

**It was the wording, not iOS's field.** In one test build, at both text sizes, the audit flagged
"Search Settings" and nothing for "Search", iOS's own prompt or "S". So there is no audit exception.

**Now** the field sets no prompt, and iOS shows its own translated "Search". The "Settings" title above
says what it searches. VoiceOver reads the prompt as the field's name. The unused "Search Settings"
string is gone from the catalog. Both hub audits first check that the field is there, can be tapped
and has a name, so they can't pass because it's missing.

**Checked** on an iPhone 16e simulator (iOS 26.5): all 8 `SettingsAccessibilityTests` and the
largest-text hub audit passed. The hub's deferred findings are unchanged (11 at the default size, 2 at
the largest). In English and all 14 complete languages at the largest size, the prompt was translated,
was shown in full and had no clipping finding. A search at that size found and opened a result.

Screenshots, all at the largest size on that simulator:
[before and after](evidence/NE/search-prompt-before-after-largest-text.png) (top row before, bottom
row after: English, English once tapped, French, Ukrainian, Arabic) and
[every language after](evidence/NE/search-prompt-every-language-largest-text.png).

**Owed:** a look on a phone at the largest text size, with VoiceOver on. No one has listened to
VoiceOver here; the field's name was read from the accessibility tree.

The other screens' search prompts, and the Memory screen, are in the next section.

**Corrected later the same day:** that was checked before the box is tapped. Once it's tapped, French
"Rechercher" doesn't quite fit at the largest size either (see the next section).

## The other search boxes (2026-12-02)

Twelve other search boxes set their own prompt. All twelve now use iOS's own, as Settings does. Every
one was measured on an iPhone 16e simulator (iOS 26.5): Apple's `textClipped` audit with nothing
filtered out, and screenshots before and after the box is tapped, at the default and largest text
sizes. The old prompts, except the four marked *, were also measured in French, Ukrainian and
Hungarian at both sizes.

| Screen | Old prompt | Old prompt in English, largest size | Audit, old prompt | Audit, now |
|---|---|---|---|---|
| Help * | Search Help | fits, shrinks once tapped | reported | reported |
| Tools | Search tools | fits, shrinks once tapped | reported | reported |
| Skill Store | Search skills... | shrinks, more once tapped | reported | reported |
| Manuals | Search manuals | shrinks, more once tapped | reported | reported |
| Scheduled Tasks | Search tasks | fits, shrinks once tapped | reported | reported |
| Memory | Search memory | shrinks, more once tapped | reported | reported |
| Jobs | Search by job number, customer or machine | tiny **and** cut off | reported | reported |
| Stock, the phone's list | Part number or description | shrinks, more once tapped | reported | reported |
| Stock, held by another system * | Part number or description | shrinks, more once tapped | reported | reported |
| Which line is this? (a scanned carton) * | Part number or description | cut off ("Part numb…") | nothing | nothing |
| Choose a site | Customer, address or site | cut off ("Customer,…") | nothing | nothing |
| Report: choose a job * | Job number, vault or machine | cut off ("Job numb…") | nothing | nothing |

The audit gave the same result for a box at both text sizes. At the largest size, every translated
prompt measured shrank or was cut off before it was tapped, except Ukrainian on Scheduled Tasks.
"Search Help" and "Job number, vault or machine" had no translations. Some others had the wrong
meaning (the Hungarian for "Search tools" means *tools for searching*). iOS's own prompt fixes both.

**The audit can't find these.** Its result follows where the box is, not what it says:

- **In a sheet** the box is at the bottom, and a prompt that doesn't fit is cut off. The audit reported
  none of the three, even when its prompt was cut off.
- **In a navigation bar, where iOS can hide the box on scrolling** (all nine boxes), the audit reports
  it whatever its prompt, plain "Search" included, though that's drawn in full.
- **In a navigation bar, always showing** (as on Settings), the audit is right. Memory, Tools and Jobs
  were made to always show in a test build: "Search" wasn't reported in any of six audits, and the old
  prompts were in all six. With the box as it is now, all twelve were reported. That's why changing
  the wording cleared Settings and doesn't clear these. No box was made to always show: it would take
  that space on every scroll only to quiet a false alarm.

So `SearchPromptGuardTests` reads the source instead, and fails if any search box sets a prompt.

**What you can search by.** Six of the prompts, on five screens, said what a search looks through. The
owner chose where that goes (2026-12-02): a line that shows when the box is tapped and goes once
something is typed, like a prompt. `SearchHelpLine` puts it first in the list, where it wraps. The
other choices were to show it always (several lines above the list at the largest size) or only when
nothing matches. It has three new strings in all 14 languages, and Jobs reuses its old one. The Arabic
for that said "employee number" and now says "job number". Seven unused prompts are gone from the
catalog.

**iOS's prompt isn't perfect.** At the largest size, once the box is tapped, French "Rechercher"
shrinks a little in a navigation bar and is cut off in a sheet ("Recherch…"). English, Ukrainian,
Hungarian and Arabic were full size wherever they were captured tapped. The other ten languages
weren't checked once tapped. It's iOS's own wording, so it's left alone. In Ukrainian at the largest size, the
Jobs line is five lines long, and the last is partly behind the keyboard until you scroll.

**The Memory screen** needs no change. The audit also reported "Nothing saved yet", the "remember
that…" line and "Goals". Screenshots show all three in full, wrapped, at the default size, XXXL, AX1,
AX3 and AX5 in English, and at AX5 in French, Ukrainian and Hungarian. They're predictions that text
*may* clip at a larger size, and it doesn't. Only the empty screen was checked, so there's no audit
exception or audit test for Memory.

**The Jobs exception** in `WorkizAccessibilityTests` covered the search box and any clipping finding
with no element, on two screens.

- *The search box* stays, because it's still reported with plain "Search". Its reason was wrong: the
  prompt doesn't scroll.
- *Findings with no element* were added on 2026-11-08 after run 42462704177 failed
  `jr-assigned-jobs-dark-default` once and passed on the rerun. Its detailed result has expired. Its
  log shows 11 findings on that screen, against 6 in every other run from 7 to 9 November, so more than
  the search box was different. The old reason said it was the prompt; that can't be shown. In 88 audits
  of the two screens here (64 with the new prompt, 24 with the old; light, dark, default and largest)
  there were none. That isn't a loaded CI runner, so the exception now covers only
  `jr-assigned-jobs-*-default`, where it was seen, in both appearances. These findings now fail on the
  other six screens. Removing it needs repeated clean CI runs. They can be real, too: Skill Store
  reported one at the default size every time, with either prompt, and nobody has looked into that.

Screenshots, at the largest size unless the name says otherwise. In the first two, the top row is
before and the bottom row after, in the table's order. [The boxes](evidence/NE/search-boxes-before-after-largest-text.png),
[the boxes once tapped](evidence/NE/search-boxes-tapped-before-after-largest-text.png),
[the help line](evidence/NE/search-help-line-languages-largest-text.png) (Jobs, Stock, Choose a site
and the report's job picker, in French, Ukrainian, Hungarian and Arabic, all but French Jobs taken
before its spacing was tightened) and [the Memory screen](evidence/NE/memory-empty-text-sizes.png) (top
row: English from the default size to the largest; bottom row: French, Ukrainian and Hungarian at the
largest). The screens were opened by a temporary test build. Their content is made up, and Manuals and
the stock lists were empty.

**Owed, on a phone:** the help line on Jobs, Stock, a scanned carton, Choose a site and the report's
job picker, at the default and largest sizes, and with VoiceOver on. VoiceOver used to read the help as
the box's name. It should now be the first thing after the box, but nobody has listened to it.
