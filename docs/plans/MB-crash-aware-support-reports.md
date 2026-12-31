# Plan MB — Crash-Aware Support Reports (the phone notes where a crash happened, and the report says so)

> **Changed 2026-12-01 by Plan [NO](NO-one-report-screen.md) P0:** on a company phone or in Medical
> Compliance, the developer's own address counts as no support email, and a crash report addressed to
> the developer has technical details only. Those are now a fixed list of lines. Section 6 is out of
> date on these points.
>
> **P2 (written 2026-12-01, merged 2026-12-02)** opens the Send a Report screen from the crash banner, whose
> button is now *Send a Report*. A crash is still offered once, and where it goes hasn't changed.
>
> **P3 (built 2026-12-02)** removed `DiagnosticExportBuilder` and `technicalOnly`
> from the exporter. `TechnicalReport` prints the crash section now, and `CrashReportRoute` stays. See
> NO's *P3 as built*.

**Status:** 🚧 P0–P2 built 2026-11-26 (one branch); P4 (Apple's crash logs name the open screens)
built 2026-11-29; P3 device pass owed, and P4's first TestFlight log. All six decisions taken
(five as recommended, the sixth by the owner). See *Built* at the end.
**Track:** Diagnostics, every build and every channel (store, TestFlight, phone-only).
**Builds on:**
- Plan [DC](DC-diagnostics-and-bug-reporting.md): `DiagnosticsReportBuilder`, `DiagnosticsRedactor`
  and its rule that a report exists only when someone makes one. This plan keeps that rule and the
  "no crash-reporting SDK" stance in DC's *Out of scope*.
- `DiagnosticRing` (`Services/Diagnostics/DiagnosticRing.swift`) and `DiagnosticExportBuilder`: the
  local, bounded event history that already survives relaunches.
- The screen breadcrumbs added with the September list hardening (`ea965c4ba`): `.diagnosticScreen()`
  and `.ogFormStyle()` in `App/Views/Components/OGDesign.swift`, and `ChatListView`'s `listUpdated`.
- Support reporting (`App/SupportReporting.swift`): `SupportPrompt`, the review sheet, nothing sent
  without Send.

**Sits beside:** `DataStoreRegistry` (every store on the phone declared, with retention and delete),
`PrivacyLog`'s classification table, `TelemetryOptOutGuardTests`.

---

## Trigger

Build 688 crashed three times in forty minutes on one tester's phone. Organizer showed UIKit's
*invalid number of items in section* assertion, raised while a SwiftUI `List` applied an update, and
not one frame of our code. We could say *a list repeated a row id* but not *which list*. A sweep of
every `ForEach` found eleven that could; we fixed all eleven and still cannot say which one crashed.

The phone knew. Every `Form` and `List` screen styled with `.ogFormStyle()` logs when it appears, and
`DiagnosticRing` keeps those events for seven days across runs. But:

- nothing tells the tester the app crashed, or asks them to send a report;
- a report that is sent says of the earlier run *"exit reason unknown"*
  (`DiagnosticExportBuilder.swift:83`), so the run that crashed reads like any other;
- the ring writes to disk on a one-second delay (`DiagnosticRing.swift:405`), so a crash can lose the
  very events that matter;
- and Apple's crash logs in Organizer cannot carry any of it.

## Outcome

- **After a crash, the next launch says so, once.** *"Avenkin closed unexpectedly at 9:45 pm. Send a
  report so we can fix it?"* Tapping it opens the same review sheet as today; nothing leaves the phone
  without Send.
- **The report names the run that crashed and what was on screen.** The earlier run's section reads
  *"Ended in a crash at 21:45:20 — SIGABRT, NSInternalInconsistencyException (UICollectionView):
  invalid number of items in section %ld …"*, followed by the last screens that run opened, newest
  last.
- **Our own frames can be named on the Mac.** The report carries the crash's call stack as binary
  UUIDs and offsets; a script symbolicates it against the archive.
- **The last screen survives the crash.** Screen changes are written at once, not a second later.
- **A list that repeats a row id is caught before it crashes** — by a source test for new
  text-keyed loops in a `List` or `Form`, and by a count-only event when a list's data repeats an id
  at run time.

## What exists, and what doesn't

**Exists (verified against `main` on 2026-11-16):**
- `DiagnosticRing`: up to 14,000 events per run, 7 days, a launch window that is never evicted, each
  entry tagged with its run's random id; persisted on a 1 s coalesced write; cleared by
  `DiagnosticRing.shared.clear()`; declared as `.diagnosticBreadcrumbs` in `DataStoreRegistry`.
- `.diagnosticScreen(_:)` logs `screenAppeared` / `screenDisappeared` with the call site's file name
  (fixed vocabulary, never a title). About 163 call sites use it through `.ogFormStyle()`; the app has
  about 192 `List {` / `Form {` bodies, so some screens are not covered.
- `DiagnosticExportBuilder` prints the current run, then *"Previous run (may be a different app
  build; exit reason unknown)"*.
- `SupportPrompt` + the review sheet: offered today only after a failed AI turn, with a quiet period
  after a dismissal.
- `AppBuildIdentity`: build, commit and channel at the top of every report.

**Doesn't exist:**
- Any MetricKit use. The app never learns that it crashed.
- A crash-time-safe record of the last screens.
- Any check, at build time or run time, that a list's rows have distinct ids.

## Design

### 1 · Crash diagnostics from MetricKit, kept on the phone

`MXMetricManager.shared.add(_:)` at launch. On the next launch after a crash, iOS hands the app an
`MXDiagnosticPayload` with an `MXCrashDiagnostic` (and `pastDiagnosticPayloads` holds ones delivered
while the app was not subscribed). MetricKit sends nothing anywhere; it is a local delivery from the
OS. On iOS 27.3 the Objective-C exception reason moves to `CrashDiagnostic.ObjectiveCExceptionReason`;
the deployment target is iOS 26, so the reader takes the `MX…` types and the newer struct behind
`#available`, and both decode to one value type.

`CrashNote` (pure, `Codable`) is what is kept, built from the payload's `jsonRepresentation()` so
the core is tested on JSON fixtures, headless:

- when: the payload's time window and the crash's own timestamp where present;
- app build and OS version from the diagnostic's metadata;
- `exceptionType`, `exceptionCode`, `signal`, `terminationReason`;
- for an Objective-C exception: `exceptionName`, `className`, and `formatString` with only its
  **numeric** arguments filled in. `composedMessage` is not kept: an exception message can embed an
  object's description, which can be user text. *"invalid number of items in section %ld … (%ld)
  must be equal to … (%ld)"* is what we need, and it survives.
- the call stack tree as frames of (binary name, binary UUID, offset), capped at the crashed thread
  plus 40 frames — no symbol names are resolved on the phone.

Stored in `CrashNoteStore` (Application Support, `completeUntilFirstUserAuthentication`, excluded
from backup), at most 10 notes, 7 days, cleared with the ring. Declared in `DataStoreRegistry` as
`.crashNotes`, data class `.operationalAudit`.

### 2 · The report names the crashed run

`CrashRunMatcher` (pure) matches each note to a run in the ring: the run whose events span the crash
time (first event ≤ crash ≤ last event + 5 s), and whose build matches the note's. No match, or two,
and the note is printed on its own under *"A crash the phone recorded (run not identified)"*.
`DiagnosticExportBuilder` then prints, for a matched run, *"Ended in a crash at …"* with the
summary line and the crash's frames, in place of *"exit reason unknown"*. An earlier run with no note
keeps today's wording: no note is not proof of a clean exit.

### 3 · Ask once, after a crash

On the launch that receives a new note (newer than the last one shown), the support banner shows
*"Avenkin closed unexpectedly at 9:45 pm. Send a report so we can fix it?"*. It opens the review
sheet with the day of the crash and the troubleshooting layer, as Settings' report does. One banner
per note; dismissing it is final for that note; a note older than 24 hours when it arrives is kept
for the report but not offered. Copy names no plan letters.

### 4 · The last screens survive

`LastScreens` (pure ring of 8 tokens + run id + times) written atomically on a utility queue on
every `screenAppeared` / `screenDisappeared`, with no coalescing delay; a few hundred bytes. The
export prints it for the crashed run when the ring's own tail stops short of it. The modifier stays
the only writer, so the vocabulary stays file names.

Coverage: P0 lists every `List {` / `Form {` body without `.ogFormStyle()` or `.diagnosticScreen()`;
P1 adds the modifier to each, or records why not.

### 5 · Repeated row ids, caught before the crash

- **Source guard (`RowIdentityGuardTests`).** Scrapes `OpenGlasses/Sources/App` for `ForEach` and
  `List(…, id:)` whose key is `\.self` or a field (not `\.id`, `\.offset`, `\.rawValue`) in a file
  that has a `List` or `Form`, and fails on any site missing from `RowIdentityRoster`, a
  compile-checked list where each entry says why its ids cannot repeat (*constant*, *de-duplicated at
  file:line*, *menu picker*, *not a list row*). The 2026-11-16 sweep's verdicts seed it. The same
  shape as `OutboundFrameConsumerTests`.
- **Run-time event.** `RowIdentity.repeats(in:)` (pure) counts repeated ids. A `.uniqueRowsCheck()`
  helper on the eleven sites fixed in that sweep, and on any rostered site whose data is not
  constant, logs `listRowsRepeated` with the screen token and the count — never the ids. It never
  changes what is shown.

### 6 · Where the crash report goes (the owner's rule, 2026-11-26)

Every other support report keeps the rule commit `5ee295030` made (`SupportReportRecipient`): on
an organisation phone it never reaches the developer — the support address, else the office that
receives job reports, else no address and share only. The crash report, the one the banner after a
crash opens, has its own rule, built as one pure policy (`CrashReportRoute`) that chooses the
recipient and the contents together:

- **an organisational support email is set** (`Config.supportReportEmail`, when it is shaped like
  an address) → it goes there, with the report's normal contents under the existing rules — the day
  of the crash with the troubleshooting layer, as Settings' report sends it;
- **otherwise → the developer, on every phone**: a personal phone, and an organisation phone with
  no support email. Never the job-report office (`organizationReportRecipients`), never "no
  address": a crash is the developer's to fix, and the office cannot.
- When an **organisation** phone's crash report goes to the developer it carries **only the
  technical layer** (`JobTranscriptExporter.Options.technicalOnly`): the crash note and its frames,
  the last screens, the app's event log, the build identity and the phone, OS and glasses state as
  the report already prints them. No conversation text, job content, transcript, document or manual
  title, From line, debug log, activity trail, company, technician, licence or enrolment line, open
  job number, saved model name or glasses name. The exporter reads no store in that mode, so
  nothing else can reach it. A personal phone's crash report to the developer has the normal
  contents.

The review sheet shows the recipient before Send, as it does for every report; on the technical
layer it says what is in it and offers no way to widen it. A crash is rare and the banner offers
each one once, so this does not reopen the flood the general rule closed.

## Decisions for the owner

**All five decisions taken 2026-11-26 as recommended.** A sixth, on where the crash report goes,
was taken by the owner the same day (6 below).

1. **MetricKit, on by default.** *Recommended:* yes; it is an OS delivery to the app, nothing is
   transmitted, and the note leaves only inside a report the person sends. *Alternative:* a
   Developer switch, off by default — which misses exactly the testers who never open Developer.
2. **What of the exception message is kept.** *Recommended:* name, class, format string and numeric
   arguments only. *Alternative:* the composed message through `DiagnosticsRedactor`, which is more
   readable and occasionally carries text we cannot predict.
3. **The banner after a crash.** *Recommended:* once per crash, within 24 hours, in every channel.
   *Alternative:* TestFlight builds only.
4. **Disclosure.** *Recommended:* one sentence in the in-app privacy copy (*"If Avenkin closes
   unexpectedly, the phone keeps a short technical note of where. It is sent only in a report you
   choose to send."*) and no `PrivacyInfo.xcprivacy` change, since nothing is collected off the
   device.
5. **The source guard.** *Recommended:* yes, failing the build on a new unrostered site.
   *Alternative:* a warning only.
6. **Where a crash report goes** — taken by the owner: the organisation's support email when one
   is set, otherwise the developer, never the job-report office; an organisation phone's report to
   the developer carries only the technical layer. See Design §6.

## Phases

### P0 — the deterministic cores (headless)

- `CrashNote` from MetricKit JSON fixtures (a SIGABRT with an ObjC exception, a SIGSEGV, a watchdog
  termination, a payload with no crash), including the numeric-argument filter.
- `CrashNoteStore` (bounds, age, clear) + its `DataStoreRegistry` entry, kept green under
  `DataStoreRegistryTests`.
- `CrashRunMatcher` (match, no match, two candidates, build mismatch).
- `DiagnosticExportBuilder`'s crashed-run section, and `LastScreens`.
- `RowIdentity.repeats(in:)`, `RowIdentityRoster` seeded from the sweep, `RowIdentityGuardTests`.
- The list of `List`/`Form` bodies without a screen breadcrumb.
- ~25 tests.

### P1 — live

- The MetricKit subscriber at launch, `pastDiagnosticPayloads` on first subscribe.
- The crash banner through `SupportPrompt` and the review sheet.
- `LastScreens` written from `.diagnosticScreen`; the missing breadcrumbs added.
- `.uniqueRowsCheck()` on the fixed sites; the privacy copy sentence.

### P2 — symbolication on the Mac

`Scripts/symbolicate-crash-report.sh <report> <xcarchive>`: finds the crash section, matches the
app binary's UUID to the archive's dSYM, and runs `atos` on our frames. System frames stay as
offsets (the Mac rarely has the device's system symbols; see the Organizer note on mis-symbolication).

### P3 — device pass (owed)

On a phone: Xcode's *Debug › Simulate MetricKit Payloads* for the banner, the review sheet and the
crashed-run section; then the next real crash a tester sends, for the last screens and the
symbolicated frames against the archive. No deliberate-crash control is added to the app.

### P4 — Apple's crash logs name the open screens

Build 799 crashed with UIKit's *invalid number of items in section* again, on a phone whose owner we
could not identify, so no support report was coming. Everything in P0–P3 needs one. Apple's log
reaches us without it, and although it carries no breadcrumbs it names our functions on **every**
thread, not only the one that crashed. It came back on build 846 (2026-12-14, a TestFlight tester
whose feedback gave no email), with every earlier fix in place and still no screen.
P4 was written 2026-11-29 but left uncommitted; it was moved onto build 851's code on 2026-12-15.
The marker is fed only by `.diagnosticScreen`, and none of the five tab roots had it, so a crash on
the home screen would have named only screens already closed. The six tab roots (Avenkin, Modes,
Field Assist, Job, History, Settings) now carry it too. A Release simulator build aborted on the home
screen gave a log that `Scripts/crash-log-screens.py` read as `VoiceTab`; the Modes tab reads as
`PersonaPickerSheet`, the file `PersonaPickerTab` lives in.

- `LocalPackages/CrashScreenMark` (C, first-party): one function for each letter, digit, `_`, the
  separator and "other", 65 in all. It is C because each must stay a separate, named function in a
  Release build.
- `OpenScreens` (pure): the open screens, so a list under a sheet is still named. It spells the
  newest four different names, newest first.
- `CrashScreenMarker`: one parked thread with those names on its stack, fed only by
  `.diagnosticScreen`. The names are source file names. Nothing is stored or sent by the app.
- `Scripts/crash-log-screens.py` reads the names from a `.crash`, `.ips` or `.xccrashpoint`.
  `Scripts/check-crash-screen-symbols.sh` fails unless all 65 functions have their own addresses;
  **run it on every archive before uploading it.**
- Disclosure: one line in the in-app privacy footer, and `privacy.html`. `PrivacyInfo.xcprivacy` is
  unchanged, because the app collects nothing new.

Checked 2026-11-29: all 65 functions have their own addresses in a Release app and its dSYM. A signed
Release build was aborted from the Mac on the Chat list in the iOS 26.5 simulator, and its log read
back as `ChatListView`. `CrashScreenMarkerTests` (14) and 15 related classes pass in Debug. Not
checked yet: a TestFlight log, a physical phone, or a crash with more than one screen open. The
new in-app privacy line still needs its translations.

Limits: it names screens, not the cause. The thread updates just after a change, so a crash in that
moment can show the previous screens. Only tracked screens are named. It needs a symbolicated log,
and Apple to have received one.

### P5 — rows that came back in the same update (2026-12-16)

Without a log naming the screen, the screens where people add and remove rows were reviewed and
driven in a Korean-language simulator. **Advanced Actions reproduced the assert**, and the P4
marker named `QuickActionsSettingsView` in the simulator's log. The screen offered Delete on the
app's own actions (Record and the travel templates), which `SpeedDialEditor.isDeletable` already
says cannot be deleted. The swipe removed the row, the reload merged the action straight back
(`mergeBuiltInQuickActions`), and the count UIKit expected was wrong. Delete is now offered only
where `isDeletable` allows, and a swipe removes exactly the rows it took
(`AdvancedQuickActionsView.deleting(at:from:)`). Checked on the fixed Release build in the same
simulator: Record offers no Delete, and an added template deletes cleanly. The field logs reach the
assert through SwiftUI's deferred batch update rather than the swipe itself, so this is a
confirmed cause of the same kind, not proof it was the tester's. It is not specific to Korean.

The same pass fixed four screens where rows and data could fall out of step:
- **Custom Vaults** takes a swiped vault out at once, and a re-read during its uninstall does not
  bring it back. Each vault id is listed once, so the ledgers built from the list cannot trap on a
  repeat.
- **ClawHub** keeps each skill's slug once across pages, sort and search. Compatibility answers are
  written back by slug, not by position.
- **On-device models** keep a row for every model while a download runs, dimmed rather than
  removed.
- **The home grid and the dock** list each id once (`RowIdentity.firstOfEach`).

Tests: `ListRowsInStepTests`, `HomeGridTests` and `RowIdentityGuardTests`.

## Risks

- **MetricKit delivery is the OS's to time.** Payloads usually arrive on the next launch, sometimes
  later. The banner may come a launch late; the 24-hour cut keeps it from coming days late.
- **Run matching can be wrong across a quick relaunch.** The 5 s slack and the build check keep it
  conservative; an unmatched note is printed on its own rather than guessed.
- **The source guard can be noisy.** A roster entry is one line with a reason; the cost is meant to
  fall on a new text-keyed list in a `Form`, which is the case that crashes.
- **iOS 27.3's API change.** Both shapes decode to one `CrashNote`; fixtures cover both.

## Out of scope

- **Any crash-reporting SDK or server.** Nothing is uploaded on its own, as in Plan DC.
- **Sending anything through Apple's TestFlight and Organizer crash logs beyond the open screens'
  names.** They carry no breadcrumbs, only code; P4 uses that for the screen names and nothing else.
- **Hang, CPU and disk diagnostics** from the same payloads. Kept for a later plan if crashes prove
  the shape works.
- **Symbolicating on the phone.** Release builds carry no symbols; the Mac does it.

## Built (2026-11-26, P0–P2)

**P0 — pure cores, headless.**
- `CrashNote` (`Services/Diagnostics/CrashNote.swift`): from an `MXDiagnosticPayload`'s JSON (iOS
  26) and from the newer `CrashDiagnostic` struct (behind `#available(iOS 27.0, *)`), both to one
  value; the numeric-argument filter (`numericOnly`); a stable fingerprint so a crash delivered
  twice is one note; the one-line summary.
- `CrashNoteStore` + `LastScreens` + `LastScreensStore` (`CrashNoteStore.swift`): ≤10 notes, 7
  days, first-unlock class, out of backup, cleared with the ring (`DiagnosticRing.clear()` now
  clears both); registered as `.crashNotes` (`.operationalAudit`). `LastScreens` keeps 8 screens per
  run and the last 8 runs, each with its build.
- `CrashRunMatcher` + `CrashReportSection` (`CrashRunMatcher.swift`); `DiagnosticExportBuilder`
  prints each earlier run under its own heading — *"… ended in a crash after its last event at …"*
  with the summary, frames and last screens for a matched run, *"exit reason unknown"* for every
  other, and an unmatched note under *"A crash the phone recorded (run not identified)"*. The
  support report gains a *"Crashes the phone recorded"* section.
- `CrashReportRoute` and `CrashBannerPolicy` (`CrashReportRoute.swift`).
- `RowIdentity.repeats(in:)` + `.uniqueRowsCheck()` (`App/Views/Components/RowIdentity.swift`),
  `RowIdentityRoster` (`Services/Diagnostics/RowIdentityRoster.swift`) and `RowIdentityGuardTests`.
- Tests: `CrashNoteTests`, `CrashNoteStoreTests`, `CrashReportRouteTests`, `RowIdentityGuardTests`.

**P1 — live.** `CrashDiagnosticsSubscriber` subscribes at launch (`MXMetricManager`, past payloads
on first subscribe; on iOS 27 also `MetricManager.diagnosticReports`; the store de-duplicates). The
crash banner goes through `SupportPrompt` (`crashNoteID`) and the existing review sheet; dismissal
is final for that note and does not quiet the failed-turn offer. `LastScreens` is written from
`.diagnosticScreen` at once on a utility queue. The privacy sentence is in the three in-app privacy
texts (`SettingsView`), `privacy.html`, and the crash-report exception in `privacy.html`, the
support reports guide and Plan FV.

**P2.** `Scripts/symbolicate-crash-report.sh <report> <xcarchive>`: reads every frame line, matches
its UUID to an archive dSYM (`dwarfdump --uuid`), adds the `__TEXT` load address (`otool -l`) and
runs `atos`. Tested on a synthetic report against an archive-shaped folder holding a locally built
arm64 binary's dSYM; not yet run on a real app archive and a device report (P3).

**Where it differs from the design, and why.**
- *iOS 27, not 27.3.* The Xcode 27 SDK marks the new `CrashDiagnostic` API `iOS 27.0`, so that is
  the `#available` check. Its fixture is decoded into the real struct on the simulator.
- *Matching has no leading slack.* MetricKit stamps a crash to the minute, so a run that started and
  crashed inside the same minute reads as unidentified rather than risk matching the relaunch.
- *Last screens are printed for every matched run*, not only when the ring's tail stops short: eight
  lines at most, and the summary helps even when the ring has them.
- *The scrape skips loops that are distinct by construction* (`allCases`, `indices`, ranges, a
  dictionary's keys) as well as `\.id`/`\.offset`/`\.rawValue`, so the roster holds the sites that
  need an argument: 95 of them, each with a reason read from its code. Seven verdict kinds;
  `menuOptionsMayRepeat` records four Picker/Menu sites whose options can repeat (not list rows),
  and `watched` one site (`VaultAuthoringView`'s procedures) whose distinctness the code could not
  show, which runs `.uniqueRowsCheck()` and fails the guard if it stops.
- *Three loops fixed instead of rostered:* `ProcedureRulesView`'s issues, warnings and suggestion
  warnings could repeat a sentence in a list section (two tests reading the same answer); they are
  keyed by position now.
- *`.uniqueRowsCheck()` sits on the sweep's ten position-keyed sites* (Memory ×4, assisting handover
  ×2, expert card licences, org profile dropped lines, playbook variables, vault files) and the
  watched one. The sweep's two de-duplicated sites (model tier providers, skill pack settings) have
  data that cannot repeat, so they carry none.
- *Breadcrumbs.* The scan found 43 `List`/`Form` bodies with no `.ogFormStyle()` or
  `.diagnosticScreen()` in their view; 41 now carry `.diagnosticScreen()`, and the other two
  (`ConversationPageHeader.list`, `GoalsView.content`) are sub-views of a body that already logs.
  No gap is left.

**Owed (P3, device):** Xcode's *Debug › Simulate MetricKit Payloads* for the banner, the review
sheet (both routes) and the crashed-run section; that iOS 27 delivers through both APIs without a
second banner; then the next real crash a tester sends, symbolicated against its archive.
