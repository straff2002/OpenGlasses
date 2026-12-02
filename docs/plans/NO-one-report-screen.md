# Plan NO — One Report Screen (choose what to send, see who gets it, read it all, then send it)

**Status:** 🚧 P0 built 2026-12-01 (see [P0 as built](#p0-as-built-2026-12-01)); its phone checks are
owed. P1 built 2026-12-01 (see [P1 as built](#p1-as-built-2026-12-01)). P2 built
2026-12-01 and merged 2026-12-02 as `4919db395` (PR 1319; see [P2 as built](#p2-as-built-2026-12-01)):
the screen, every way in and the audit record. Its phone checks are owed too. P3 built 2026-12-02 and
merged the same day as `2289d9289` (PR 1324; see [P3 as built](#p3-as-built-2026-12-02)): the old
report code is gone. Its phone check is owed. P4 written 2026-12-02 (see
[P4 as built](#p4-as-built-2026-12-02)): the new text is in all 14 languages, the old text is gone, and
the owner has chosen four wording changes and a sentence about pilot reports. An independent reviewer
found 51 important and 94 minor translation problems. All 145 are resolved, and the same reviewer
rechecked the fixes. **Nothing has been built or tested, and no native speaker has checked the
translations.** P5 isn't done.
The public pages (PR 1320) merged on 2026-12-02 as `540337fc1`, with the release that has P2 and P3, and
are live. That release doesn't have P4's translations. Drafted 2026-11-30; the owner took all ten decisions as
recommended the same day.
**Track:** Diagnostics and support, every build and every channel (store, TestFlight, phone-only).
**Builds on:**
- Plan [FV](FV-support-reports.md): the support report, its review sheet and who receives it.
- Plan [DC](DC-diagnostics-and-bug-reporting.md): the self-test, Report a Problem and the masking.
- Plan [DM](DM-privacy-safe-production-logging.md): the event log and Export Diagnostics.
- Plan [MB](MB-crash-aware-support-reports.md): crash notes, `CrashReportRoute` and `technicalOnly`.
- Plan [JQ](JQ-pilot-identity-and-daily-reports.md): pilot reports and any day's activity.
- Plan [MH](MH-app-store-compliance-gaps.md) P1 (Report this reply) and Plan
  [NI](NI-field-assist-tool-calls-in-the-support-report.md) (tool calls, without the books' text).

**Why a new plan and not more of FV:** it replaces parts of DC, FV, DM and MB. Those plans stay as
the record of why each report exists. The PR that replaces a part updates its plan.

---

## Trigger

The owner, 2026-11-30: can we clean up the different types of report, and have them all in one?

Settings › Advanced & Support has five ways to make a report. Three builders make them, and they use
three formats, three preview screens, and different rules for who receives them. Checking them for
this plan also found that some reports contain things the app says they don't. Those come first, in
P0.

## Outcome

- **One Send a Report screen.** It asks what to send, shows who will receive it and shows the whole
  report. Email, share, save and copy are buttons on that screen.
- **Every other way in opens the same screen**, with its choices filled in.
- **Technical details only** replaces Report a Problem, Copy Report and Export Diagnostics. It's
  built from a fixed list of allowed facts, so a new line can't join it unnoticed.
- **From a company phone, the app never addresses anything but technical details to the
  developer**, whatever is changed on the screen. The one exception is pilot contacts (decision
  3).
- **What the app says about a report is true**, and tests check it.

## What existed before P0 (checked 2026-11-30 on `origin/main` 5bdae664d)

Open PR 1299 isn't on `main`. Of what's described here, it changes only where the "HUD error" debug
line comes from (a fixed reason replaces the SDK's own text). It doesn't change any report builder.
Nothing here waits for it, but P0 will need to merge with it in `GlassesDisplayService`.

### The reports

| | Report | Opens from | Contains | Goes to | How it's sent |
|---|---|---|---|---|---|
| 1 | **Support report:** reply, conversation, day or job (`JobTranscriptExport`, `SupportReportSheet`) | *Send Last Conversation*, *Send Today's Activity*, *Send a Day's Activity…*; the failed-turn banner; *Report this reply* in the Chat tab, the Voice tab's conversation and a finished job; the Job tab (today, or a past day), an open job (today), a past job | What was said; each AI turn's details, web searches and tool calls; the job log (day or job); the activity trail (day); who sent it (name, company, licence, enrolment); about 30 kinds of phone and glasses lines; crash notes and app events for the period; up to 60 debug log lines (a reply or conversation is limited to its own period) | `SupportReportRecipient`: the support email; on a company phone with none, the first office address that receives job reports; with neither, no address. A personal phone with none: the developer | Email with a `.txt` attached; Share |
| 2 | **Crash report** (same sheet) | The banner after a crash, once per crash | The day of the crash, as in row 1. On a company phone sending to the developer, `technicalOnly`: phone lines, crash notes, last screens and that day's app events, with no way to add more | `CrashReportRoute`: the support email, else the developer. Never the office | As row 1 |
| 3 | **Pilot report** (same sheet) | The offer after a day with activity | That day, as in row 1. Turning conversations outside jobs off is allowed | One to three saved addresses | As row 1. Counts as sent only when Mail reports it sent or sharing completes |
| 4 | **Report a Problem** (`DiagnosticsReportBuilder`, `DiagnosticsReportSheet`) | Advanced & Support | App, system, phone, region, glasses (including their name), the model's name and id, self-test results, the last 60 debug log lines | The developer, always, even from a company phone | The text in an email body; Copy; Share |
| 5 | **Copy Report** (same builder) | A row in Settings, and the sheet in row 4 | As row 4 | Whoever it's pasted to. **The Settings row copies without a preview** | Copy |
| 6 | **Export Diagnostics** (`DiagnosticExportBuilder`, `DiagnosticExportView`) | Advanced & Support, and Settings search | App, system and phone model; every kept app event (up to 7 days and earlier runs, up to 28,000 events); crash notes; last screens | Nobody is suggested | Share: a protected file, removed after any outcome |

**Not support reports, and left alone:**

- *Transcript* in the Job tab's export menus. It uses `JobTranscriptExport` without the
  troubleshooting details and goes straight to the share sheet.
- The Developer panel's *Copy Log*. It copies the raw debug log (see P0) and stays a developer tool.
- Customer job reports, work orders, parts orders, stock reports, safety assessments, office sync
  and clinical exports.

### What the app says, and what's true

Paths are under `OpenGlasses/Sources/` unless they start with the repo root. All of this is from
reading the code; none of it was seen on a phone.

| | The app says | What the code does |
|---|---|---|
| A | Report a Problem has *"No conversations or private data"* (`App/Views/DiagnosticsSupportView.swift:145`, also in its footer, sheet and guide). The report says contacts are *"never included"* (`Services/Diagnostics/DiagnosticsReportBuilder.swift:230`) | **Not true.** Its debug log lines can hold an expert's name (`App/OpenGlassesApp.swift:6625`), part numbers and amounts (`:6643`), the messaging tool's reply, which can name a recipient (`:6488`), the title of whatever is on the lens, such as a task step or a prepared card (`Services/GlassesDisplayService.swift:986,996`), the address of the person's own Hermes server (`Services/HermesBridge/HermesBridgeService.swift:94`), and error text from servers and the system (for example `:10077`). Masking finds keys and tokens, not names or part numbers. The log does leave out what was said (`:9650` keeps only its length). **This report goes to the developer from company phones too** |
| B | The same claim | The **self-test results** can hold the start of an AI reply, the wake phrase, the glasses' name, and raw error text (`Services/Diagnostics/SubsystemProbes.swift:20,56,89`). They also go into the debug log. The report prints the model's name and id, and a person can name their own model |
| C | The crash report's technical layer has *"No conversations, jobs or names"* (`App/Views/SupportReportViews.swift:223`) | **Not always true.** When a clinic's workbook is connected, its **name** is included (`App/SupportReporting.swift:362`, `Services/FieldAssist/ClinicWorkbook/ClinicWorkbookService.swift:66`). The layer starts from the full list and leaves some lines out, so every new line joins it automatically |
| D | Export Diagnostics has events *"from this session only"* (`DiagnosticsSupportView.swift:162`) | **Not true.** It includes earlier runs, up to 7 days old. The file's explanation says so, but its header counts only this run as *"from this session"* (`DiagnosticExportBuilder.swift:72`) |
| E | The same file has *"no names"* (`:50`) | Not fully true. Tool events carry the tool's name (`Services/NativeTools/NativeToolRouter.swift:1030`), and people name their own custom tools. Model events carry model ids, which can also be custom names. `PrivacyToken` checks a value's shape, not what it means. The technical layer prints the same events |
| F | *"You see every line of it before you share it"* (`DiagnosticsSupportView.swift:37`) | **Not true in two places.** Copy Report in Settings has no preview. The support sheet shows only the first 12,000 characters, and says so (`SupportReportViews.swift:85`) |
| G | With no Mail account, the sheet says where to send the file | **It can give the wrong address.** It uses the normal support address, not the one this report opened with (`SupportReportViews.swift:401`), so a pilot or crash report can be sent to the wrong place |
| H | The sheet shows the report for what's selected | **It might not, after quick changes.** A cancelled build can still finish and replace the newer one, because nothing checks before `document = built` (`:301`). The sheet could say *This reply* above a whole conversation. Found by reading the code, not reproduced |
| I | `privacy.html:228` offers *"a pre-filled public GitHub issue"* | **Out of date.** That link is gone; the app opens the support page instead, with no report attached. The old link builder is still there but unused |
| J | Support reports from a company phone never go to the developer | **Not in every case.** `isOrganisationPhone` (`SupportReporting.swift:246`) is true only with a profile that loaded or a licence still in date. A phone with an **expired** code (after a relaunch), or a stored **profile that no longer verifies**, counts as personal. Its jobs then go to the developer unless a support email is set. Plan NN's `JobVaultPhone` already handles both |
| K | The same rule | Nothing stops a company phone's **support email, office address or pilot contacts** from being the developer's address. The published address is `g@skunkworks.kiwi`, and Plan FZ will change it to `support@avenkin.com`. A check against only today's address would miss the other |
| L | Technical details have no location | They include the language and region, the App Store country and the time zone. These aren't a location, but they're close enough that the app must say so |

**In Medical Compliance**, support reports work the same as anywhere else. The conversation lock
applies, but a personal phone's reports with conversations can still go to the developer, and none
is recorded in the audit log. That's decision 10.

## Design

### 1 · The screen

```
Send a Report                                         Done
[why it opened: the failed turn, the reply or the crash]

WHAT TO SEND   Technical details only / This reply /
               A conversation / A day / A job
               (what that includes, in a sentence or two)
               (the time, day or job, when there's a choice)
               (a day: Include conversations outside jobs)

SEND TO        The people this report can be sent to.
               A choice only when there's more than one.
               (why, on a company phone)

WHAT'S IN IT   1 job · 42 lines · 8 AI turns (1 failed)
               Masked before you saw it: …

[ Email Report ]
Share… · Save to Files… · Copy (technical details only)

THE REPORT     The whole file, one row per line.
```

- **Nothing is made until something is chosen.** From Settings, the screen opens on *Technical
  details only*, which reads no conversations.
- **The preview is the file.** One row per line in a lazy list, as Export Diagnostics already does,
  with no 12,000-character cut. Email, share, save and copy all use the same saved bytes.
- **What was built is what's sent.** A finished report keeps the choices it was built from, who it
  goes to and its bytes. Changing any choice discards it. A build that finishes late is ignored if
  its choices aren't the current ones (H). When a button is tapped, the app checks the rules again.
  If the phone or the address has changed since, it rebuilds the report and shows it again instead
  of sending it.
- **One plain-text file.** Email opens Mail with it attached, the address, the subject and a short
  message (decision 5). A person presses Send. Mail and the share sheet are presented from a value,
  never from a flag, so neither can open empty.
- **No Mail account:** the share sheet opens instead, with this report's own address shown (G).
- **Locked conversations:** choosing anything with conversations asks for Face ID. If that's
  cancelled, the choice goes back and nothing is made. Technical details never asks.
- **Private conversations:** still never in any report. *Report this reply* isn't offered in one.
- **Files:** sharing and saving use one protected, short-lived file. It's removed after sending,
  cancelling, failing, closing the screen, going to the background, or leaving the organisation;
  a file left by a crash is removed at a later launch. Email and copy write no file. A copy saved
  to Files is the person's, and the screen says so.

### 2 · Where it opens from

| From | Opens on | Can change to |
|---|---|---|
| Settings › Advanced & Support › **Send a Report** | Technical details only | The most recent conversation, a day (14 days), a job |
| Failed-turn banner | That turn's conversation, or its day if it had none | That day, technical details |
| *Report this reply* (Chat, Voice, a finished job) | **Only that reply** | Its conversation, technical details. Never the day |
| Job tab or an open job: today; Job tab: a past day | That day, with conversations outside jobs on | Conversations outside jobs off, technical details |
| Past job › *Support report* | That job | Technical details |
| Crash banner | `CrashReportRoute`'s recipient, with that day's full report. On a company phone with no support email: technical details only, to the developer | With a full report: technical details. **Otherwise nothing**, as now |
| Pilot report | That day, with the pilot contacts | Conversations outside jobs off. Nothing else: the day, the contents and the contacts are fixed |

In Settings, *Send a Report* is one row. It replaces Send Last Conversation, Send Today's Activity,
Send a Day's Activity…, Report a Problem, Copy Report and Export Diagnostics. Support email, pilot
settings, the self-test and *Delete AI Turn Records* stay. Deleting those records also clears a
built report that contains them, so the preview rebuilds without them. Job tab wording stays, and
*Transcript* is unchanged.

### 3 · Who receives it

One pure policy, `ReportPolicy`, decides from the kind of phone, the saved addresses, what's being
sent and how the screen was opened. The screen can't address a report in any other way: the only way
to make a report that can be sent is through the policy, and it refuses any pair not in this table.
`SupportReportRecipient` and `CrashReportRoute` become part of it, and their tests stay.

"Support email" means one shaped like an address that isn't the developer's (decision 2). The
developer's addresses are a fixed list, plus anything at `avenkin.com` or `skunkworks.kiwi`. The
check ignores capitals and anything after a `+`.

| Phone | Technical details | Reply, conversation, day or job | Crash | Pilot |
|---|---|---|---|---|
| **Personal** | The support email if set, else the developer. The developer can always be chosen | The support email if set, else the developer | As today: the support email, else the developer, with the full day | The saved contacts, the full day |
| **Company, with a support email** | The support email. The developer can be chosen (decision 1) | The support email. **Never the developer** | As today: the support email, with the full day. If the developer is chosen: technical details only | The saved contacts, the full day (decision 3) |
| **Company, with only an office address** | The developer. Never the office | The first office address that isn't the developer's | The developer, technical details only | As above |
| **Company, with neither** | The developer | No address: share or save only. **Never the developer** | The developer, technical details only | As above |
| **Medical Compliance, personal** (decision 10) | As personal | The support email. With none: share or save only. **Never the developer** | The support email with the full day, else the developer with technical details only | The saved contacts, except the developer |
| **Medical Compliance, company** | As the same company phone above | As above | As above | The saved contacts, except the developer |

- **What's sent decides who it can go to**, never the other way round. The choice of recipient only
  appears when that report has more than one. Choosing a recipient never adds anything.
- **On a company phone, only technical details list the developer.** Choosing a reply, conversation,
  day or job discards the report and the developer's address together. Nothing is added to a report
  already addressed to the developer. The new report goes to the company, or has no address, and the
  screen says so: *"This report can't go to the developer, so it now goes to address."* or *"…so it
  can't be emailed."*
- **Going back to technical details never brings the developer back** if there's a support email.
- **Report a Problem on a company phone** becomes this: *Technical details only*, sent to the
  developer when the person chooses it, without the debug log it has today.
- **What's a company phone** (decision 4): any phone with a stored enrolment (current, lapsed, or
  one that no longer verifies), a signed organisation code (in date or expired), or an unfinished
  departure from an organisation.
- **What the app can't control:** in Mail, the person can change the address or add to the message.
  They can also share, save or copy a report to anyone, and a company's own address might forward
  its mail. The app's rule is that it never fills in, offers or suggests the developer for anything
  the table doesn't allow.

### 4 · What technical details can contain

Built by `TechnicalReport` from **allowed facts, each with its own type**. There's no way to pass it
free text, a conversation, a job, a document, the debug log, the activity trail or the sender's
name. The full report uses the same technical section, then adds what only it may carry. Today's
approach of starting from the full report and leaving lines out (C) goes away.

| Included | Not included |
|---|---|
| App version, build, source commit, install channel, build type | Conversations, transcripts, AI turn details, tool arguments and results, web searches |
| System version, phone model, language and region, phone languages, App Store country, time zone (L) | The person's or company's name, technician ID, licence, enrolment, or the open job's number |
| Mode, the AI provider, the recogniser setting | Names of models, custom tools, glasses, workbooks, documents, vaults or cards |
| Glasses (glasses builds): whether they're connected, battery, display, link and the existing count-only lines | Photos, audio, what was on the lens, GPS or addresses |
| Counts only: documents, goals, cards, reply checks, scenarios | The two clinic lines. They say what kind of business it is, and the workbook line can hold its name |
| **Self-test results:** each test's name, pass or fail, how long it took and a fixed reason. Never its message (B). *"Not run"* if it wasn't | The debug log, the activity trail, the job log |
| **Crash notes** as Plan MB keeps them, with each crashed run's last screens | Anything in a crash note beyond MB's fixed fields |
| **App events** for the period (decision 8), with each run and any gaps marked | Custom tool and model names in those events. They print as `custom` unless the app itself defines them (E) |

The whole file still goes through both maskers, `DiagnosticsRedactor` with the saved secrets and
`LogRedaction`. They're the last check, not the reason it's safe.

### 5 · One format

Every report is one text file, in this order:

1. The title, when it was made, the app version, what it covers and what it leaves out.
2. For a full report: what was asked for (the reply, conversation, day or job) with its AI turns,
   exactly as `JobTranscriptExport` prints them today. Plan NI's rules about book text don't change.
3. Technical details (§4), in the same order in every report. A full report then adds its extra
   phone lines, such as the sender, the glasses' name and the model's name.
4. For a day: the activity trail. For a day or a job: the debug log (decision 9).

Titles are *Technical report*, *Reported reply*, *Conversation report*, *Report* (a day, or a job
with its number) and *Crash report*. A title never includes a thread's name, a person or a customer.
`Scripts/symbolicate-crash-report.sh` still reads the crash lines.

### 6 · The words on the screen

Nothing here says "private data", "personal identifiers" or "nothing else" unless a test proves it.
*(Glasses)* marks words only the glasses build shows. *The app's events* means its own log
of what happened, not what was said.

**What to send**

| Choice | Under it |
|---|---|
| **Technical details only** | The app version, this phone, *(Glasses: your glasses' connection, battery and feature results,)* the app's events, self-test results, crash notes, some settings (such as your AI provider) and counts (such as how many documents you have). No conversations, jobs, documents, photos or names. It includes your language, region, App Store country and time zone, but not your location. *(First sentence: the owner's choice, 2026-12-02.)* |
| **This reply** | Your question and this reply, how the AI answered, and the app's events from a minute before to a minute after. For web searches, Field Assist lookups and rule chains, what was asked and what came back. |
| **This conversation** (from Settings: **Last conversation**) | Everything said in it, how the AI answered, and the app's events from five minutes before to five minutes after. For web searches, Field Assist lookups and rule chains, what was asked and what came back. |
| **A day** | That day's conversations, jobs and job logs, how the AI answered, the activity trail, the app's events and recent debug messages. For web searches, Field Assist lookups and rule chains, what was asked and what came back. *(Last sentence: the owner's choice, 2026-12-02.)* |
| **A job** | Everything said on the job, its job log, how the AI answered, the app's events from five minutes before it started to five minutes after it ended, and recent debug messages. For web searches, Field Assist lookups and rule chains, what was asked and what came back. *(Last sentence: the owner's choice, 2026-12-02.)* |
| *(all but technical details, as a second line)* | It also includes details about this phone *(Glasses: and your glasses)*, and crash notes from that time. Your company, name, technician ID, licence and enrolment are included if they're set. It can contain customers' names, addresses and anything else that was said. Text from your manuals' tables and pages is left out of lookup results, but answers and rule chains can still quote it. |
| *(custom names, under technical details)* | Tools and models you named yourself are shown as "custom". |
| **Include conversations outside jobs** (a day) | Turn off to leave out conversations that weren't part of a job. The activity trail is still included, and can mention things from outside jobs. |
| **When** (technical details) | **Last 24 hours** · **Up to 7 days**. Includes earlier times the app was open. |

**Send to**

| Recipient | Under it |
|---|---|
| The developer, technical details, company phone | Avenkin's developer, at *address*. On a company phone, you can't choose the developer for reports with conversations or jobs. |
| The developer, technical details, any other phone | Avenkin's developer, at *address*. |
| The developer, anything else (personal phones only) | Avenkin's developer, at *address*. This report includes what was said. |
| Support email, company phone | Your company's support address, *address*. |
| Support email, personal phone | Your support address, *address*. Change it in Settings › Advanced & Support. |
| The office (never technical details) | The office that receives your job reports, at *address*. |
| Pilot contacts | Your pilot contacts: *addresses*. Change them in Settings › Advanced & Support. |
| Pilot contacts that include the developer, company phone (decision 3) | *As above, then:* This includes Avenkin's developer, who will receive that day's conversations and jobs. |
| No address, company phone | Your company hasn't added a support address. Ask your manager for it, or share the file with someone at your company. |
| No address, Medical Compliance on a personal phone | Add a support address in Settings › Advanced & Support, or share the file. While Medical Compliance is on, reports with conversations can't be emailed to the developer from here. |
| No address, pilot report (owner's choice, 2026-12-01) | While Medical Compliance is on, pilot reports can't be emailed to the developer from here, and there are no other pilot contacts. Add one in Settings → Advanced & Support, or share the file. |

**Under the support email, in Settings** (the owner's choice, 2026-12-02, in two steps). There's no
note when the saved address is the one used.

| When | What it says |
|---|---|
| Empty, and reports go to the developer (a personal phone) | Empty: reports go to *address*. |
| Empty, and they go to the office | Empty: reports with conversations or jobs go to *address*. |
| Empty, on a company phone with nobody to send them to | Empty: this is a company phone, so reports with conversations or jobs can only be shared or saved until its support address is added. |
| Empty, in Medical Compliance on a personal phone | Empty: while Medical Compliance is on, reports with conversations or jobs can only be shared or saved until a support address is added. |
| Mistyped, and reports go to the developer (a personal phone) | That doesn't look like an email address, so reports will go to *address* until it's fixed. |
| Mistyped, and they go to the office | That doesn't look like an email address, so reports with conversations or jobs will go to *address* until it's fixed. |
| Mistyped, with nobody to send them to | That doesn't look like an email address. Reports with conversations or jobs can only be shared or saved until it's fixed. |
| The developer's address, on a company phone | That's an address of Avenkin's developer. A company phone doesn't use it for reports with conversations or jobs. |
| The developer's address, in Medical Compliance on a personal phone | That's an address of Avenkin's developer. While Medical Compliance is on, it isn't used for reports with conversations or jobs. |
| *After either of those, with an office* | Those reports go to *address*. |
| *After either of those, with nobody to send them to* | Those reports can only be shared or saved until another address is added. |
| *Next, when the developer is the only one technical details can go to* | Technical details go to Avenkin's developer, including after a crash. |
| *Last, in every note, while pilot reports are on* | Pilot reports follow their own settings instead. |

Pilot reports have conversations and jobs. They go to their own contacts and can't be saved, so without
the last sentence the note would be wrong while they're on. It depends only on the pilot switch, not on
the contacts, and nothing that decides who a report goes to uses it.

**Under *Delete AI Turn Records*, in Settings** (the owner's choice, 2026-12-02): *"Kept on this phone
for up to 14 days for support reports: models, timings, manual pages, errors, web search queries and the
text or pages the search returned, and what Field Assist lookups and rule chains were asked and what came
back. Keys and tokens are masked."*

**Buttons and messages**

- **Email Report:** *"Opens an email to address with the report attached. Nothing is sent until you
  tap Send, and you can add to the email first."*
- **Share…:** *"Only share it with people who should see it."*
- **Save to Files…:** *"The copy you save stays in Files until you delete it."*
- **Copy** (technical details only): *"Copied. It can be pasted on this phone for 10 minutes."*
- Above the preview: *"This is the whole file. Email, share and save all use this file."* For
  technical details, the second sentence also says copy.
- **Masking:** *"Masked before you saw it: …"* or *"Nothing in this report looked like a key or
  token."*
- **After Mail:** *"Mail accepted the report. Thank you."*, *"Saved to your Mail drafts. It hasn't
  been sent yet."*, *"Not sent."* or *"Mail couldn't send the report. Share or save it instead."*
- **No Mail account:** *"This phone has no Mail account, so the share sheet opened. Send the file to
  address."* With no address: *"Share it with someone at your company."* on a company phone, or
  *"Share it with someone who should see it."* on a personal one.
- **Changed since the preview:** *"Your report settings changed, so the report was made again. Check
  it, then send it."*
- **The banners' button:** *Send a Report* (today: *Send to support*).

**Added in P2** (the plan had no words for these, so the owner hasn't chosen them yet)

- **The audit record couldn't be saved** (Medical Compliance; the owner chose to stop and explain, and
  these are the words for it): *"Nothing was opened, because the audit record couldn't be saved. While
  Medical Compliance is on, reports with conversations need one. You can still send technical details
  from Settings › Advanced & Support › Send a Report."*
- **After saving:** *"Saved to Files."*
- **The short-lived file couldn't be written:** *"The file could not be written on this phone. Try
  again."*
- **Conversations are locked, and the unlock was cancelled:** *"Conversations are locked. Unlock
  them to make this report."*, with an *Unlock* button. When another choice was being made instead:
  *"Conversations are locked. Unlock them to choose that."*
- **Nothing to choose, in Settings:** *"There's no conversation on this phone yet."* or *"There are
  no saved jobs on this phone."*
- **Nothing to report:** *"There's nothing on this phone for that."*
- **Pilot settings changed while the report was open:** *"Your pilot report settings changed. Close
  this report, then open it again."*

## Privacy checks

Every rule has a test that fails when the rule is broken. The main one is a table, so a missing
combination fails too.

1. **Every combination** (`ReportPolicyMatrixTests`): every kind of phone (personal; enrolled;
   lapsed; stored profile that won't verify; licence in date; expired code, with and without a
   personal purchase; leaving an organisation) × Medical Compliance on or off × the support email
   (none, mistyped, the company's, each of the developer's addresses, one with capitals and one with
   `+`) × the office address (none, the company's, the developer's) × every choice of contents, plus
   crash and pilot. It compares each result with a separately written table of the expected
   recipients and contents, and asserts directly that a company phone never addresses anything else
   to the developer (decision 3's pilot contacts are the one listed exception). A new case in any of
   these enums fails the test until it's added.
2. **Every change of choice:** for each phone, each entry point and each pair of choices, change the
   contents then the recipient, and the recipient then the contents. Every result must be allowed
   by the table.
3. **Planted content:** names, customers, addresses, part numbers, a job number, spoken text, tool
   arguments and results, a document title, a workbook name, custom tool and model names, a glasses
   name, a wake phrase, an AI reply in a self-test and raw error text, put into every source.
   Technical details must contain none of them. Each planted value must also show up in a full
   report that's meant to carry it; a planted value no full report carries is checked at its source
   instead. Without this, the technical check could pass because nothing was planted.
4. **Allowed facts:** `TechnicalReport` takes only its list of facts. A source test fails if
   `supportEnvironment`, `debugEvents`, the activity trail or a content store is passed to it, or if
   another file can create a sendable report.
5. **The same bytes:** the preview rows, the email attachment, the shared file, the saved file and
   the copied text are identical, including reports over 12,000 characters.
6. **Late builds:** a slow older build can't replace a newer one. Changing the phone, the address or
   *Delete AI Turn Records* after the preview means a rebuild, not a send.
7. **No automatic sending:** a source test lists the only places that open Mail, the share sheet,
   the file picker or the clipboard for a report. Each needs a tap, and none is a network call.
8. **Files:** removed after sending, cancelling, failing, closing, backgrounding and leaving the
   organisation. Leftover files are removed at a later launch, including ones in the old
   `Caches/DiagnosticExports`. File protection and backup exclusion are unchanged, and the
   `DataStoreRegistry` rows are updated.
9. **Kept behaviour:** the lock (asked for, cancelled, and never for technical details); private
   conversations; organisation policy restrictions and withheld records; pilot contacts, one day per
   report, marked sent only when Mail or sharing says it was sent, with saving and copying not
   offered; a reply starts as one reply; a failed turn starts as its conversation; crash offers once
   per crash; masking, saved secrets included; Plan NI's book text; *Delete AI Turn Records*.
10. **Wording:** a test pairs each sentence that says something isn't included with the planted
    content check that proves it, so adding a promise without a check fails. It also refuses *"this
    session only"* and *"no conversations or private data"* in app text.
11. **Both builds:** the matrix and planted content tests run in the glasses and phone-only builds.
    In the phone-only one, no text mentions glasses. Settings search, Ask Avenkin and every old entry
    point open the new screen.

Also in every PR: `Scripts/check-privacy-logging.sh`, gitleaks, the contract scripts,
`PrivacyCanaryTests`, `DataStoreRegistryTests` and the `security-regression` classes. Reports are
never added to logs.

## Decisions (all ten taken as recommended, 2026-11-30)

**1. Can a company phone send technical details to the developer?** ✅ *Taken: yes.* Someone has
to choose the developer on the screen, unless the company has no support email, when it's already
selected. The screen shows the choice before Send. This replaces Report a Problem, which already
goes to the developer but includes the debug log. With a support email, technical details go there
by default, as crash reports do. That also changes the default on a personal phone with one set:
Report a Problem goes to the developer today. *Alternative:* only the crash banner can send to the
developer. Then a problem that isn't a crash can't reach us from a company phone unless someone
forwards it.

**2. What if a company phone's support email or office address is the developer's?**
✅ *Taken: never use it for anything with conversations or jobs.* Treat it as not set, and say
why under the field in Settings. Technical details can still go to the developer. **This changes
any company phone already set up that way:** its full reports will go to the company's office
instead, or have no address. *Alternative:* treat it as the company's choice. That breaks the rule
that a company's normal reports never go to the developer.

**3. What if a company phone's pilot contacts include the developer?** ✅ *Taken: keep them, as
the one exception, and say so on the screen every time.* Pilot reports are off unless the company or
the technician turns them on, their contacts are saved in Settings, and a person reads and sends each
one. Nothing on the report screen can add the developer. Medical Compliance removes them (decision
10). *Alternative:* remove the developer here too, so the rule has no exceptions. The daily reports
we get from testers on company phones would stop unless the company forwards them.

**4. What counts as a company phone?** ✅ *Taken: any phone with a stored enrolment (even lapsed
or one that no longer verifies), any signed organisation code (even expired), or an unfinished
departure.* This fixes J. It's stricter than Plan NN's vault rule. There, an expired code stops
counting once the owner has bought Field Assist. Here it counts until it's removed in Settings,
because the company's jobs could still be on the phone. Today that owner has **no button to remove
it** (Settings shows one only while Field Assist is locked or the code is in date), so P0 adds one.
*Alternative:* use Plan NN's rule as it is.
Old company jobs on a phone whose owner bought Field Assist could then go to the developer.

**5. One file, or an email with an attachment?** ✅ *Taken: one plain-text file, always.* Email
attaches it to a short message. Share and save use the same file. Report a Problem puts everything in
the email body today, and that stops: a long report doesn't suit a body, and the body can be changed.
The message says why the report was made, when there's a reason, then has a space for what happened.
*Alternative:* put technical details in the email body as well. They'd be easier to read in the
inbox, but there'd be two copies that could differ.

**6. Does Copy stay?** ✅ *Taken: yes, for technical details only, and only from the preview.*
The copy stays on this phone (Universal Clipboard is off) and expires after 10 minutes. Nothing with
conversations or jobs gets a Copy button; preview text can still be selected. *Alternatives:* Copy
for every report, which puts customers' details on the clipboard, or no Copy, which removes the
quickest way to paste technical details into a chat with us.

**7. What happens to Discord and the support page?** ✅ *Taken: keep both out of Send a Report,
in a Get Help section below it.* The support page comes first, because it needs no account. Discord
is second, with *"Discord is public. Don't post reports there."* Neither gets a report attached.
Discord also stays in About, as now. *Alternative:* take Discord out of Advanced & Support and keep
it only in About.

**8. Does technical details include earlier runs of the app?** ✅ *Taken: yes, the last 24 hours
by default, with up to 7 days as a choice.* Someone often restarts the app before reporting a
problem, so the problem is in an earlier run. A day is usually enough, and 7 days can be several
megabytes. The file marks each run and any missing events. A crash report still covers the day of
the crash, and a full report still covers its own period. Crash notes follow the same period.
*Alternatives:* always 7 days (as Export Diagnostics does), or this run only (misses most restarts).

**9. Which reports keep the debug log?** ✅ *Taken: only days and jobs.* P0 cleans it up, but it
can still contain free text, and its lines don't say which conversation they belong to. A reply or
conversation report says nothing else is in it, so it can't include those lines. Technical details
never has it. The sentence for days and jobs names it. *Alternatives:* keep it as it is, in every
report but technical details, or remove it from all of them. Removing it loses some detail for
diagnosing problems, because not every line is also in the app's events.

**10. What changes in Medical Compliance?** ✅ *Taken: while it's on, only technical details can
be addressed to the developer, on any phone, pilot reports included.* If the pilot contacts include
the developer, the report goes to the others; if there's nobody else, it can't be emailed. Emailing,
sharing or saving a report with conversations is recorded in the audit log, with no contents.
*Alternative:* leave it as it is today, where the lock applies but a personal phone can still email
patient conversations to the developer, with nothing in the audit log.

**Also as written:** from Settings, the screen opens on *Technical
details only*; the office address never receives technical details; the app doesn't offer to add the
debug log; the screen has no free-text box, so notes are added in Mail; and the `.txt` file keeps its
English headings, as today.

## Phases

Each phase is one PR, with focused tests and a Release build first. Each updates this plan, its
README row and the plans it changes.

**P2's public pages** were their own PR (1320), merged on 2026-12-02 as `540337fc1` with the release
that has P2. The privacy policy takes effect that day.

### P0 — stop what's wrong today (before the new screen)

- **Report a Problem and Copy Report:** no debug log. Self-test results have only the name, pass or
  fail, time and a fixed reason. The glasses' name and the model's name and id come out, and the
  provider stays. Copy Report in Settings opens the preview first. The wording is corrected (A, B, F).
- **`technicalOnly`:** the two clinic lines come out, and custom tool and model names print as
  `custom` (C, E). The same for Export Diagnostics.
- **Company phones:** decision 4's rule and decision 2's address check, used by
  `SupportReportRecipient` and `CrashReportRoute` (J, K). Decisions 3 and 10 for pilot reports, and
  decision 10's rule for other reports. *Remove Licence* also appears for an expired code when
  Field Assist is unlocked another way, and asks first (see Risks).
- **Today's sheet:** the right address with no Mail account (G), late builds ignored (H), and the
  whole file in the preview (F). Reply and conversation reports lose the debug log (decision 9).
- **The debug log itself:** the lines in A and B that can hold names, parts, titles, replies, server
  addresses or error text keep only fixed words, counts and safe error types. The log is also saved
  in `Documents/debug-events.log`, which is included in backups, and the Developer panel shows it.
  Old lines in that file are cleared once, after the update. A source test lists every
  `addDebugEvent` and `onDebugEvent` message built from a value, with the reason it's safe.
- **Wording everywhere:** Settings, Ask Avenkin, `privacy.html`, `support.html`,
  `docs/support-reports-guide.md`, and *"this session"* in the diagnostics file (D, I, L).

### P1 — the policy and one format (headless)

- `ReportPhone`, `ReportPolicy`, `TechnicalReport`, the sendable report type and one file builder.
  `JobTranscriptExport` still prints conversations and jobs, and the builder adds its output to the
  shared technical section.
- The new file format isn't used yet. Tests 1–6 and 10, and the parts of 9 that need no screen. The
  old file and the new one are compared for full reports: nothing that should be there is missing.

### P2 — the screen, and every way in

- The Send a Report screen, its short-lived file, email, share, save and copy, and the audit record
  if decision 10 is taken. All entry points move in this PR, so there's never a mix of old and new
  rules. Settings gets one row, and Settings search and Ask Avenkin open it.
- Tests 7, 8, 11 and the rest of 9. UI tests for the screen on small phones, at the largest text
  size, and in VoiceOver order.

### P3 — remove the old reports

Built 2026-12-02: see [P3 as built](#p3-as-built-2026-12-02).

- Remove `DiagnosticsReportBuilder` and its link code, the old sheet and email draft types,
  `DiagnosticExportBuilder`, its view and its coordinator, and the old support sheet, each once
  nothing uses it. `DiagnosticsRedactor`, the crash section, the mail outcome type and any other
  shared piece move to their own files first. Keep clearing the old export folder at launch.
- The support guide, `support.html`, `privacy.html` and the App Store review notes have moved to
  their own PR, merged when the build with P2 is released (draft PR 1320; see P2 as built). Plans DC,
  FV, DM, MB, MH and JQ link here. A source test stops a second report builder or a second sender
  being added.

### P4 — translations (its own PR)

Written 2026-12-02: see [P4 as built](#p4-as-built-2026-12-02). The second check and the
reviewer's recheck are done.

- The new text in every complete language, and the old text removed. Text telling people what's
  included or who receives it gets a second check.

### P5 — checks on a phone (owed)

Use made-up conversations and jobs, and test addresses. Don't send to a real customer's address.

1. **Personal phone:** technical details to the developer, then to a support email. Check that the
   attachment matches the preview, and that the last 24 hours and 7 days include earlier runs.
2. **Company phone** (with a support email; with only an office address; with neither): each choice
   shows the right address. Try every order of changing what's sent and who gets it. The developer
   can only be chosen for technical details. If decision 2 is taken, try the developer's address as
   the support email and the office address. Then relaunch with an expired code.
3. **Each way in:** a failed turn, a reply (Chat, Voice and a finished job), today from the Job tab
   and an open job, a past day, a past job, a pilot day and a simulated crash. Crash reports on
   personal and company phones.
4. **Each way out:** Mail (sent, saved as a draft, cancelled), no Mail account, and share, save and
   copy, finished and cancelled. Pilot: only a sent email or a finished share marks the day sent.
   Copy: can't be pasted on another device, and is gone after 10 minutes.
5. **Locked and medical:** locked conversations (unlocked and cancelled), a private conversation,
   Medical Compliance and its audit log.
6. **Reading and size:** the biggest 7-day report scrolls smoothly and attaches to an email. Check
   VoiceOver, the largest text size, a small iPhone, an iPad, a phone-only build and a right-to-left
   language.

## P0 as built (2026-12-01)

P0 fixes problems A–L, except for the audit record in decision 10, which comes with the new screen
(P2). Nothing here was seen on a phone.

**Who reports are addressed to**

- **`ReportPhone`** is decision 4's rule. It also counts a revoked enrolment that's still stored, and
  a stored departure that can't be read. Plan NN's vault rule hasn't changed.
- **`DeveloperContact`** recognises the developer's addresses by domain, so Plan FZ can change the
  published one safely. `isPlausible` now rejects characters that could put a second address in one
  field. A company profile with two addresses in its support email field has that entry dropped.
- **`ReportAddressRules`** holds the rules for normal, crash and pilot reports. `BuiltSupportReport`
  keeps a report's file with the request, recipients and contents it was made for. The rules are
  read after the last wait while it's made, and again when Email or Share is tapped. If anything has
  changed, the report is made again for the person to check. **This was planned for P1 and P2, but P0
  needed it** to stop an old address being used.
- **A report can lose contents or pilot contacts, but never gain them.** A crash report that becomes
  technical details only stays that way, and pilot contacts taken out of an open report stay out.
- **Every button that removes a company code asks first** (`RemoveLicenceCodeButton`), including
  *Use a different key* in onboarding. *Remove Licence* also appears for an expired code when Field
  Assist is unlocked another way. A phone locked only because it has no seat still has no button.

**What reports contain**

- **`SupportPhoneLine`** lists the phone lines that technical details may print. A new line fails a
  test until someone decides where it belongs. One more problem turned up: **the bundle ID**, which
  people who build their own copy choose. Any ID but the published one prints as `custom`.
- **`TechnicalEventLine`** filters app events in technical details and Export Diagnostics. Besides
  tool and model names, a few other fields could hold words written by a server, a pack or a person:
  some event details, rejected link actions, pack versions, request IDs and error types. They also
  print as `custom`, unless they're on fixed lists in the app. **Newer or dated model IDs aren't on
  those lists, so they print as `custom` too.**
- **Report a Problem** has no debug log, glasses name, or model name or ID. Self-test results carry
  `ProbeFailureReason`, never their message. The unused link builder is gone, which P3 had planned.
- **Reply and conversation reports have no debug log.** Day and job reports still do.

**The debug log**

- Messages are fixed words, counts, case names or `SafeErrorSummary`. `DebugEventGuardTests` reads the
  source and lists every message that isn't fixed text, with the reason it's safe. A new message, or
  one more copy of a listed one, fails until it's listed.
- **`DebugEventLog`** removes the old `Documents/debug-events.log` once, before its first new line. If
  it can't, for example because the phone is locked, nothing is added to the file until the next
  launch, when it tries again. Backups made before the update can still hold the old file.
- **Nothing may block a thread while it waits for that log.** Saving its done mark waits for the app's
  main-queue observers, so a test that blocked the main thread there deadlocked. `pendingWrites()`,
  which only tests use, is async. The app only adds lines and never waits, so it wasn't affected.

**The sheet** shows the whole file, one row per line. A late build can't replace a newer one
(`CurrentReportBuild`). Mail opens from a value, and without a Mail account the sheet shows this
report's own recipients.

**Tests:** `ReportPhoneTests`, `ReportAddressRulesTests`, `TechnicalDetailsTests`,
`SupportReportSheetTests`, `DebugEventLogTests` and `DebugEventGuardTests`, plus changes to the
existing report tests. Expected recipients are written out separately from the code. **Only checked
by reading the source:** how the sheet is wired, the order the live rules are read in, how the live
app puts together its phone lines, and the questions before a code is removed.

**Phone checks owed for P0** (with P5's as the other phases are built)

1. **Company phone:** check where reports go with a support email, with only an office address, and
   with neither. Use the developer's address for each field. Relaunch with an expired code. Remove
   that code while Field Assist is unlocked by a purchase.
2. **Crash and pilot reports:** a simulated crash on a personal and a company phone. A pilot report
   whose contacts include the developer, with Medical Compliance off and then on.
3. **Settings changes while a report is open:** turn Medical Compliance on, or change the support
   email. The next tap on Email or Share must make the report again.
4. **The sheet:** scroll a long day's report, select text, quickly switch what's being sent, then use
   Mail (sent, draft and cancelled), no Mail account, and share (finished and cancelled).
5. **Report a Problem, Copy Report and Export Diagnostics:** read each one, including custom tool
   names, failed self-tests and earlier runs.
6. **Update over an earlier build:** `debug-events.log` has no old lines.
7. **Onboarding:** *Use a different key* asks first, then opens the key screen.

## P1 as built (2026-12-01)

**202 focused test classes passed** (2,857 tests; 1 skipped, which needs iOS 27). A build with Meta's
experimental features wasn't compiled. Nothing in the app uses P1's policy or file yet, and
today's reports still use P0's rules. One fix does change them: the AI turns on a day with no jobs
(see below). P1 adds no screen, stored file, setting or translation.

**The pieces**

- **`ReportPolicy`** covers §2 and §3. It gets its addresses from P0's `ReportAddressRules`, so there's
  one copy of those rules. Anything but technical details must also pass P0's own check. Only the
  policy can make a `ReportSelection` (what's chosen) or a `ReportApproval`.
- **`TechnicalReport`** is §4. It has no way to take free text. `TechnicalIdentifiers.swift` holds the
  few types that start from text, and each keeps only its own identifier's shape. The glasses
  features keep a few words as text, such as why a send to the Display failed. `TechnicalWord` prints
  only the ones the app or Meta's SDK defines. Anything else prints as `custom`.
- **`ReportFileBuilder`** makes the one file, and needs a `ReportApproval`. Technical details take
  nothing from a full report. A full report is refused unless what was read is exactly what was
  approved. `SendableReport` holds one `Data`, the rows made from it, and the choices it was built
  from. `maySend` is the check made when a button is tapped.
- **`ReportWording`** has §6's words. **`ReportGathering.swift`** collects this phone's facts for P2.
- **`JobTranscriptExporter.gather`** and **`JobTranscriptExport.said`** are today's own code, moved so
  that both files use it. The glasses, document, goal and scenario lines, and the event ring, can now
  also be printed from saved values.

**Where it differs from the design, or the design left something open**

- **`ReportPhone`** was built in P0.
- **Any change to the rules means the report is made again.** P0 still sends a report if its address
  and contents would come out the same. Here, a change to the kind of phone, Medical Compliance, any
  saved address or the pilot settings is enough. So is deleting the record of an AI turn in the
  report. If the list of recipients has changed, the default is selected again.
- **A personal phone whose support email is the developer's** still uses that address, as in P0. It's
  named as the developer, and the published address isn't offered as well. §3 says that email doesn't
  count as a support email, but on a personal phone the report goes to the developer either way.
- **Crash reports:** the developer can only be chosen after changing to technical details, because
  what's sent decides who it can go to. These always cover the day of the crash.
- **Documents are counts only in technical details**, as §4 says. P0's technical details also have a
  line for each document (its language and search model, never its name). Full reports keep those.
- **The time zone is printed as its offset** (*UTC+13:00*), as in today's file. Its full name can
  include a city.
- **Full reports repeat what technical details leave out,** so nothing is lost. After the technical
  section, *More about this phone* has the sender, the app's bundle ID if it isn't the published one,
  and any group of phone lines that isn't already there in full. *App events with their names* repeats
  the events where a name printed as `custom`. The sender has moved here from the top of the file.
- **Full reports also have the self-test results**, because every report has the same technical
  section. A report over more than one day has its dates marked.
- **A day with conversations outside jobs turned off, and no jobs**, has no AI turns.
  **This also fixes today's day and pilot reports, and it's the only change P1 makes to them.** They
  left out what was said, but still printed those turns under *Other AI turns*, with what they
  searched for. Found by reading the code. Both now use `JobTranscriptExport.dayTurns`.
- **A job's number** is used in the title and file name only if it looks like a number: no spaces, and
  at most four letters. Someone types or says it, so it could be a name. The job's heading inside the
  file always has it. A number that would be masked in the file isn't used either. A day's title no
  longer gives the number of jobs.
- **Settings:** the policy allows any conversation, day or job. P2's screen must offer only the most
  recent conversation, the 14 days and the saved jobs.
- **§6 has no words for a pilot report that Medical Compliance leaves with nobody to send to.** It
  keeps P0's until the owner chooses some.

**Tests:** `ReportPolicyMatrixTests`, `ReportPolicyChangeTests`, `ReportPlantedContentTests`,
`ReportFileTests`, `ReportWordingTests` and `TechnicalReportGuardTests`. The expected recipients are
written out separately. Where the policy means to differ from `ReportAddressRules`, the matrix lists
each difference by name. The comparison with today's full reports has one exception, the title. The
test also drops each line in turn and checks that it's found missing. Lost contents and pilot contacts
are checked for every pair of 24 phones. The words are compared with this plan's text.

**Only checked by reading the source:** what can be put in `TechnicalReport`, that only the builder
can make a report and only the policy an approval, which facts the app gathers, that every phone line
is handed to a full report, the self-tests' names, and that nothing in the app uses any of this yet.
The first two are also shown to find a planted mistake. The last is removed in P2. The comparison
with today's file uses made-up phone lines, because a test can't run `AppState`.

**Left for P2:** the rest of check 9 (the lock, private conversations, records an organisation
withholds, marking a pilot day as sent, one offer per crash), and checks 7, 8 and 11.

## P2 as built (2026-12-01)

**266 focused unit test classes passed** (3,716 tests; 2 skipped: one needs iOS 27, and the other needs
licensed manuals). **All four `ReportScreenUITests` passed** on an iPhone 16e simulator, including
Apple's accessibility audit at the largest text size, apart from the findings the test defers. Nothing
has been seen on a phone, and a build with Meta's experimental features wasn't compiled.

`SettingsAccessibilityTests.testSettingsHubPassesAccessibilityAudit` failed in the same run: the text
in the *Search Settings* box may be clipped at larger text sizes. P2 doesn't change that box. Plan
[NE](NE-settings-search-and-pins.md) added it on 2026-11-25, while the nightly audit wasn't running any
tests. It isn't fixed or deferred here.

**The pieces**

- **`ReportScreenModel`** holds the choices, the one report made for them and how it's sent.
  Everything around it comes in through `Seams`, so a test can drive all of it. The live side is
  `AppState.reportSeams`, in `ReportGathering.swift`.
- **Making it:** unlock if needed, wait for everything that has to be waited for, then read the rules
  and the stores with no pause between them. The file is built off the main thread. That's the last
  wait, so the rules and the kept AI turns are read again before it's shown. If they've changed, it's
  made again before anyone sees it. After several in a row, it stops and says there's nothing for that.
- **`reportToSend()`** is the first thing each tap does. It reads the live rules and the kept AI turns.
  If either has changed, nothing is presented, written, copied or recorded. The report is made again
  under `ReportPolicy.updated`, and the screen says so. A pilot report whose settings have changed
  can't be made or sent again.
- **`ReportScreen`** draws it. **`ReportSending.swift`** has the only three things that open over it:
  Mail, the share sheet and the file picker. They're all presented from one value
  (`ReportScreenModel.Sheet`).
- **`StagedExportCoordinator.report`** (`Caches/ReportExports`) holds the one short-lived file.
- **`ReportAudit`** is the audit record. **`RetiredDiagnosticExports`** empties the old folder.
- **`UITestReportScreen`** is made-up data for the UI tests, in Debug builds only.

**Choosing a job in Settings:** finished jobs only, newest first, with the number, date and vault, and
a search over the number, vault and machine. These are the Jobs list's own rows
(`JobTabModel.pastJobs`), so a job an organisation has withheld isn't there. *A day* lists today and
each of the last 14 days with something on it. Neither is read until that kind is chosen and
conversations are unlocked.

**Sending**

- **Email** has the file attached as data, so it writes nothing. With no Mail account, the share sheet
  opens with this report's own address shown. If someone swipes Mail away without its saying how it
  ended, that counts as *Not sent*, because nothing can be sent after that.
- **Share and Save** write the file after the tap. It's marked as in use until iOS says it has
  finished, however that went, and is then removed. Going to the background doesn't remove a file
  that's in use. Closing the share sheet or the screen removes it only if iOS never asked for it, so a
  file that's still being copied stays. The file picker can't be swiped away: its own buttons say how
  it ended. If iOS never says it's finished, the file goes at a launch over an hour later, as for every
  other export. **Leaving an organisation** closes every report screen and removes every report file,
  even one being shared.
- **The file has the report's own name.** Every other export's file is named by a UUID, which would
  leave someone with a meaningless name in Files. `SendableReport.fileName` can't hold a person's,
  a customer's or a conversation's name. Any name that isn't plain becomes a UUID.
- **Copy** is only for technical details: this phone only, for ten minutes.
- **The old folder:** anything in `Caches/DiagnosticExports` is removed at launch, however new it is.

**The audit record**

- **While Medical Compliance is on**, each email, share or save of anything but technical details has
  one record as it opens and another when it ends. Copy has none, because only technical details can
  be copied. With no Mail account, it's recorded as a share. Crash and pilot reports are days.
- **What it holds:** how (`reportEmail`, `reportShare` or `reportSave`), which kind (`replyReport`,
  `conversationReport`, `dayReport` or `jobReport`), and how far it got (`started`, then `succeeded`,
  `draftSaved`, `cancelled` or `failed`). It also has the usual time and policy version, *wearer* as
  who did it, and *wearerRequest* as why. The fingerprint is of an ID made up for that tap, so a start
  and its end can be matched. The log has no fingerprint of the report itself.
- **A start with no end** means how it ended isn't known, for example because the app closed first. A
  draft's record stays `draftSaved`: Mail can send it later, and the app can't tell.
- **If the first record can't be saved, nothing opens** (the owner's choice, 2026-12-01): no Mail,
  share sheet or file picker. The file is removed and the screen says why. The log is left as it was.
  This is stricter than clinical exports, which go anyway. Technical details, and any report while
  Medical Compliance is off, need no record and aren't held up. If only the *end* can't be saved, the
  report has already gone, and the log has its start.
- **These are new cases, not new fields,** so every digest is worked out as before. Older logs decode
  and verify, and so does anything that checks an exported log. An *older build* can't read the new
  cases. It would move the log aside and keep it, as with any new kind of event.

**Where it differs from the design**

- **Cancelling the unlock on a report that opened on conversations** leaves nothing to go back to. The
  screen says so, with an *Unlock* button, and technical details can still be chosen where the policy
  allows it.
- **When one way in has one choice**, such as a pilot day, it's a line of text.
- **Settings search and pins:** a result or a pin for *Send a Report* opens Advanced & Support with the
  report screen over it. The six old names still find it, and a pin for an old row becomes a pin for
  this one.
- **Self-test results** are kept in memory until the app closes, so a report from any way in has them.
  P0's Report a Problem only had the ones from its own page.
- **Every report closes when an organisation is left.** Only pilot reports did before.
- **`ActivityDayMenu`, the six rows and the functions that opened the old sheet are gone.** The old
  sheets, builders and coordinator are still there, unused, for P3.
- **§6 has the owner's words** for a pilot report with nobody to send to. The other new messages are
  listed there under *Added in P2*, and the owner hasn't chosen them.

**Public text that P2 makes out of date.** The first two are about who receives a report or what it
has. **The owner's choice (2026-12-01): the changes are their own PR, merged when the build with P2 is
released, so the pages match the version people have. Don't release P2, to testers or the store,
without merging it.** It covers `privacy.html`, `support.html`, the guide and the App Store review
notes, which P3 was going to update. It also says the activity trail is still included when
conversations outside jobs are left out.

1. **Who it goes to:** `privacy.html` ("Report a Problem is addressed to us, even on an organisation's
   phone", and "Export Diagnostics has no address filled in"), `support.html` ("an email addressed to
   us") and `docs/support-reports-guide.md` ("addressed to the developer of Avenkin, even from a
   company phone", and "The app doesn't suggest who to send it to"). Technical details now go to the
   support email if there's a usable one, on any phone. Otherwise they go to the developer.
2. **What it has:** `privacy.html` and `support.html` describe two separate reports. Technical details
   now have both together. A report to the developer has the app's events, crash notes and last
   screens, with the App Store country, phone languages, time zone, app mode, recogniser setting and
   counts, as well as what Report a Problem had. `privacy.html` and the guide don't say that full
   reports now have the self-test results.
3. **Names and steps:** Report a Problem, Copy Report, Export Diagnostics, Send Last Conversation,
   Send Today's Activity, *Email to Support*, *Share the File…* and the banner's *Send to support* in
   `support.html`, `privacy.html` and the guide, and the App Store review notes.

**What the activity trail has.** The owner's choice (2026-12-01): keep the trail when the switch is off.
The words beside the switch and in the file say it's still included, and can mention things from
outside jobs. What follows was found by reading the code.

With *Include conversations outside jobs* off, a day's file says it leaves them out. **Its activity
trail can still have some of what was asked for or said outside jobs.** Both the old report and this
one print that day's whole trail (`JobTranscriptExport.swift:1354`, `ReportFile.swift:294`). Its rows
don't say whether they were part of a job.

- **Approved actions** keep the line the person approved, up to its first quotation mark
  (`ActivityTitler.swift:50` and `:65`). Some lines have no quotation marks: a Home Assistant command
  (`PromptInjectionPolicy.swift:98`), a request to the OpenClaw gateway (`:104`), a coding request
  (`:108`) and other tools' values, which can include what was searched for (`:110`). Names of people
  messaged or called (`:80`–`:92`) come before the quotation mark, so they're kept too.
- **Plan steps** keep the plan's goal, which is the model's version of the request or the request
  itself (`PlanExecutor.swift:102`, `AgentPlanner.swift:34`, `ActivityRecorder.swift:166`).
- **Scheduled tasks** keep their name and the first 200 characters of the result
  (`ActivityRecorder.swift:204` and `:214`).
- **Updates the app spoke** keep their first 200 characters (`:232`).
- **In Medical Compliance and private conversations**, only titles are kept (`ActivityStore.swift:89`).
  A scheduled task's name is in its title.
- **The debug log** has none of this: what was heard is only a length (`OpenGlassesApp.swift:9682`),
  and `DebugEventGuardTests` checks every message.

**Tests:** `ReportScreenModelTests`, `ReportScreenSendingTests`, `ReportAuditTests` and
`ReportWaysInGuardTests`, which replaces P1's check that nothing used its code, with the UI tests
`ReportScreenUITests`. What each way in offers, and every audit record, are written out separately.
The older log in the audit tests has digests worked out apart from the app.

**Only checked by reading the source:** what the live app gives the model, the order it reads things
in, how the view is wired, the launch and departure clean-up, and the enrolment check before a pilot
day is marked sent. Also: every way in, the old route and the ways out, each shown to find a planted
mistake.

**Phone checks owed for P2** (with P5's)

1. **Share and save:** AirDrop, Save to Files from the share sheet, and *Save to Files…* to the phone,
   iCloud Drive and another app's folder. The saved file must be whole, with its proper name. Then look
   in `Caches/ReportExports` after finishing, cancelling, swiping the share sheet away, going to the
   background in the middle of each, and closing the screen.
2. **Closing:** does iOS call back when the share sheet is swiped away, and only after it has finished
   with a file it took? Does the file picker always say how it ended, and only once the copy is there?
3. **Mail:** sent, draft, cancelled, and swiped away.
4. **Each way in**, from each tab. Reply reports over a conversation opened from Memory. A report
   opened while another sheet is up. A Settings search result and an old pin.
5. **Something changes:** change the support email or turn Medical Compliance on while a report is
   open, then tap each button.
6. **Locked conversations:** cancel Face ID from each choice, then unlock. Technical details never ask.
7. **Medical Compliance:** read the audit log after each action and end, and export it. If there's a
   safe way to stop the log saving, check that nothing opens and the screen says why.
8. **Leaving an organisation** with a report open, and with the share sheet up.
9. **Size and VoiceOver:** the largest 7-day report, how long it takes to make, scrolling it, the
   largest text size on the smallest iPhone, each spoken message, and the phone-only build.

**Left for later:** P3 removes the old code (`ReportWaysInGuardTests` lists every part). The public text above
has its own PR, merged with the release. P4 translates the new text. P5's checks are still owed.

## P3 as built (2026-12-02)

**Tested on `b654e111e`:** it compiled the first time. **All 293 focused unit test classes passed**
(3,903 tests; 3 skipped: two need iOS 27, and the other needs licensed manuals) on an iPhone 17 Pro
simulator. On an iPhone 16e simulator, **all four `ReportScreenUITests` passed**. Of the eight
`SettingsAccessibilityTests`, only `testSettingsHubPassesAccessibilityAudit` failed, and only because
the *Search Settings* box may clip its text. P3 doesn't change that box; PR 1323 fixes it. The contract
scripts passed. So did a signed Release build, which is `STORE-SAFE` and wasn't installed. The new
guard's tests take about 2 seconds in total. The check for old parts takes about half a second; it
used to take about 12. Nothing has been seen on a phone.

P2 merged as `4919db395` (PR 1319). The public pages are draft PR 1320. **No build with P2 goes to
testers or the store until 1320 is merged with that release.** P3 doesn't change that.

**This is a removal.** Reports, recipients, privacy rules, audit records, *Transcript* and crash
handling are meant to work exactly as before. No screen text, stored key, raw value or file location
changes.

**What moved** (nothing else about it changed)

- `DiagnosticsRedactor`, `SupportReportRecipient` and `DiagnosticsEmailOutcome` have their own files.
  The last has Mail's result mapping with it.
- The published support address was on the old builder, so it's now `DeveloperContact.supportEmail`.
- `CrashReportSection`, `CurrentReportBuild`, `SupportPhoneLine` and the pilot pieces were already in
  files that stay.

**What went**

- **Report a Problem:** the snapshot, report, builder, sheet, email draft, Mail wrapper, share item and
  Mail-or-share choice, and the self-test's lines for it. A report prints its own.
- **Export Diagnostics:** the builder, its document and environment, the view, and the file's
  coordinator, lease and share item.
- **The support report:** the sheet and its Mail wrapper, `SupportReportRequest`,
  `BuiltSupportReport`, the old build key and the functions that made, checked and finished one. The
  old sheet's two notes about addresses went too: `ReportWording` has the new ones.
- **From `JobTranscriptExport`:** everything that only printed the old file. That's the technical-only
  crash file, the phone, crash and event sections, its masking and counts, and the inputs to them.
  `supportEnvironment` now gives only who the report is from, the activity trail and the debug log.
  It used to collect the phone's lines, events and crash notes a second time, and the new file never
  used them.
- **`SupportPhoneLine.technical`:** `TechnicalReport` is the list of what technical details may say.

**What stayed, and why**

- **`RetiredDiagnosticExports`**, its launch call, its registry row and its log channel. Phones
  updating from an older build still need `Caches/DiagnosticExports` emptied.
- **`JobTranscriptExport.document`, `lease` and the exporter's failures:** *Transcript* uses them. It
  can no longer be given troubleshooting details. `gather`, `said` and the section printers make full
  reports.
- **`ReportAddressRules`, `SupportReportRecipient` and `CrashReportRoute`,** with `delivery` and
  `allows`. `ReportPolicy` gets every address from them, and checks each full report with `allows`.
- **`CurrentReportBuild`:** the screen's model uses it for late builds.
- **`SupportReportViews.swift`** keeps its name. It holds the banner and where a reply's report opens.
- **`DiagnosticRing`'s `entries`, `previousEntries` and `timeline`.** Only tests use them now, but
  they're how the ring's own tests read what it kept.
- **The old names** that Settings search still finds, and the replacements for old pins.
- **All saved data.** Nothing here reads or writes it differently: pilot days, audit logs, crash
  notes, AI turn records, events and pins.

**How coverage was kept**

- **P1's comparison with the old file** is now a comparison with text written out by hand
  (`ReportExpectedText`). It has every line each kind of full report must have, exactly what's printed
  for what was asked for, and what each kind must leave out. It also has what technical details must
  have, from all three old technical files.
- **None of it comes from the new code.** It was written by reading the old code and the fixtures.
  Then a Python copy of only the old code, with its texts read from `4919db395`, made the same five
  full reports for both builds. They matched the written text exactly. Technical details were only
  traced by hand. Dropping any one line still fails the test.
- **Tests for jobs, conversations, replies, tool calls, crashes and masking** used the old file. They
  now use the screen's policy and builder (`ReportFixtures.report`).
- **Some things only the old code's tests checked,** so they have new tests: the share sheet's item, a
  crash matched to its run, a token in an event, a period with no events, glasses that aren't
  connected, the AI provider line, *Transcript*'s short-lived file, and `allows` on its own. The canary
  test now goes from the event ring to a report's file.
- **A new kind of phone line** still can't be added until someone decides whether technical details
  have it. The test for it doesn't compile until then.

**The guards**

- **`ReportOneRouteGuardTests`** is new. It lists the only places that can make a report, print its
  parts, read what it's made from, or have the report or an address that reports go to. One use more
  or fewer fails. So does a new type named like an old one, such as `SupportReportSheet`. Every entry
  and 31 whole mistakes are planted and found. Customers' reports, *Transcript*, stock, safety, office
  sync and clinical exports don't fail it, and a test checks examples of them.
- **`ReportWaysInGuardTests`** now checks that every old part is gone, with no uses allowed, and that
  the old folder is still emptied. Its checks of every way in and way out are unchanged. Both guards
  share one read of the source and search its bytes, because the old scan took about 12 seconds.

**What the old reports had that the new ones don't.** The new screen was already like this in P2. It
was found by reading the code.

- **Export Diagnostics:** milliseconds in each event's time; how many events each run had; *"exit
  reason unknown"* for a run with no crash note; and the note explaining fingerprints and private log
  fields. Runs, missing events and crashes are still marked.
- **Report a Problem:** headings for what happened and the steps. The email has a space for notes
  instead (decision 5). With glasses not connected, it also said whether there was a Display.
- **Technical details:** a line for each document (§4, counts only).
- **Names of files:** a shared or saved file has the report's own name, not a UUID (see P2).

Nothing that protects someone was found only on the old route.

**Not tested:** on a phone, or in a build with Meta's experimental features. Nothing in the
experimental code uses anything removed here: it was searched, and its `#if` blocks were read. The
phone-only build wasn't made locally; CI makes it.

**Left for P4:** remove the text nothing in the app uses any more, along with translating the new
text. Nothing in `Localizable.xcstrings` has changed. **Left for P5:** every phone check listed for
P0, P2 and P5. P3 adds one: update over a build that used Export Diagnostics, and check that
`Caches/DiagnosticExports` is empty.

## P4 as built (2026-12-02)

**Nothing has been built or tested, and no native speaker has checked the translations.** P4 changes the app's string catalog and the plans. It also makes the four
wording changes below and adds a sentence about pilot reports, with their tests.
**Who any report goes to hasn't changed.**

**The owner hasn't chosen the wording in §6's *Added in P2*.** If any of it changes, its translations
have to change too. PR 1320 (the public pages) merged on 2026-12-02 for the release that has P2 and P3. That release went
out without P4.

### The four wording changes (the owner's choice, 2026-12-02)

The first two came from problems found while translating, the last two from the review. §6 has the
words.

1. **A day and a job** now say they include what was asked and what came back for web searches, Field
   Assist lookups and rule chains. They always did, but only a reply and a conversation said so. A pilot
   day shows the same description.
2. **The note under the support email** says *reports with conversations or jobs* where it used to say
   only *reports*, says they can be saved as well as shared, and says *Technical details go to Avenkin's
   developer, including after a crash.* It used to say only that a crash report could go to the
   developer, with technical details only. The new sentence has the same condition as the old one. In
   `ReportPolicy`, whenever that's true, the developer is the default and only choice for technical
   details, and crash reports have nothing else.
3. **Technical details** also names results from the glasses' features, some settings (such as the AI
   provider) and counts (such as how many documents there are). The second and third sentences haven't
   changed.
4. **The text under *Delete AI Turn Records*** now says the records also have what Field Assist lookups
   and rule chains were asked and what came back.

**Pilot reports needed a decision of their own.** The first approved note would have been wrong while
they were on. They have conversations and jobs, go to their own contacts and can't be saved. If Medical
Compliance leaves nobody to send one to, it can only be shared, whatever the support email is. In a
model of 192 combinations, those sentences were used in 108 and wrong in 81, every one with pilot
reports on. The owner chose to add one last sentence to the note: *Pilot reports follow their own
settings instead.*

- **When it's there:** in every note while the pilot switch is on, even with no valid contacts. If
  there's no note, it doesn't add one.
- **The switch:** `DiagnosticsSupportView` watches the same saved value as the *Pilot reports* toggle on
  that page, so the note changes with it. `PilotReportStore.enabled`, which offers and reports use,
  reads that value too. It's passed to `supportEmailNote(pilotReportsAreOn:)` as a plain value. The
  rules don't store it, and the policy doesn't use it.
- **Whether it's the office** comes from the rules' own recipient: it's the office unless
  `DeveloperContact` says the address is the developer's. Displayed text isn't compared.

**Tests for all four**

- **`SupportEmailNoteTests` is new.** It has 288 combinations, which include the 192 plus a switch
  that's off with saved contacts and one that's on without any. The expected notes, recipients and
  technical details recipients are written out. Each note is also compared with `ReportPolicy` without
  using those rows. It also checks:
  - pilot reports go only to their own contacts
  - neither the note nor the pilot settings change who any other report goes to
  - what the screen lets someone email, share and save
  - the live switch, by reading the source
  - planted mistakes in the words, against the policy and in the source are found
- **`ReportAddressRulesTests`** runs all its old cases with pilot reports off and on. No case has gone.
- **`ReportPlantedContentTests.testEveryFullReportHasWhatWasAskedAndWhatCameBack`** is new. It looks for a
  web search, a rule chain and a lookup in every kind of full report. `ReportWordingTests` checks the
  sentence in all four descriptions, and that it isn't in technical details'. It names the tests that
  prove it.
- **Shared test data:** the made-up AI turns had no lookup, so they now have a table lookup. Its name,
  what was asked and the answer are planted too, so technical details mustn't have them. In
  `ReportExpectedText`, `jobAsked` and `talk` changed: the *tools* line has one more tool, with four new
  lines after the rule chain. That covers every full report: a reply, conversation, day, job and crash.
  **The new lines were written by hand** from the code that prints a tool's details, which is the same
  now as before P0. The dropped-line check covers every one.
- **Technical details:** `TechnicalDetailsTests` checks that everything the sentence names is in the
  file. It uses a real document store to show that the count is the library's, and that nothing inside
  the documents is printed. `ReportWordingTests` names these tests, so a claim can't lose its proof.
- **AI turn records:** `TurnTraceTests` checks that a lookup's and a rule chain's question and answer are
  kept with keys masked, that *Delete AI Turn Records* deletes them, and that the row uses the approved
  words.
- **The exact counts in `ReportOneRouteGuardTests` haven't changed.** In Python copies, its count, type
  and live rules checks pass, with none of 231 planted uses missed. `ReportWaysInGuardTests`' source
  checks of the old route, ways in, ways out and Settings page pass too, and so do the live switch's,
  which caught all 15 planted mistakes.

### The catalog

**Added: 84 keys in all 14 languages.** The report screen, its email and the banner's button have 61 of
them. *Send a Report* is also the row in Settings. Of the rest, 11 are in the note under the support
email, seven are on the rest of the Advanced & Support page, four are about licence codes and one is the
description of pilot reports.

- **Finding them:** Apple's extraction tool, on every Swift file the four PRs changed. Its usual mode
  misses text passed through a `LocalizedStringKey` parameter, such as a section's heading, so every
  possible key in those files was listed too. Each file that draws or words a report was also read.
- **`%lld lines`** has plurals, with each language's own forms. English never shows *1 lines*:
  technical details are always longer. Other languages use their *one* form for other numbers too. For
  example, Russian uses it for 21.
- **Every other key is plain text with at most one value,** always text: one or more addresses, or the
  file's name. None needs an English entry.
- **Two keys go into the email:** *The report is attached (…)* and *Anything else you noticed:*. They
  were already marked for translation, so they're translated.

**Left out on purpose**

- **`Open the report`:** Debug-only UI test data.
- **Report files, email subjects, file names, self-test lines and event lines** stay in English, so
  support can read them. *custom* stays in English in every language because that's what the file
  prints.
- **Ask Avenkin's help:** almost none of it is translated (111 of its 112 strings aren't in the
  catalog), so it needs its own work.
- **`Job number, vault or machine`:** that prompt is being changed separately.

**Removed: 56 old entries.** Plan NO P4 calls for this, although a catalog sync normally only adds.

| From | Entries | What they were |
|---|---|---|
| P0 (PR 1305) | 16 | Wording about reports in Settings, Report a Problem, Export Diagnostics and the old sheet, which P0 changed. P3's list of 38 doesn't include them |
| P1 (PR 1314) | 0 | It replaced no text |
| P2 (PR 1319) | 11 | The old Settings rows and their messages, the Discord row's old description and the banner's old button |
| P3 (PR 1324) | 27 | The old sheet, its email and the Export Diagnostics view |
| P4 | 2 | The old note for a mistyped support email with nobody to send reports to, and the old text under *Delete AI Turn Records* |

Earlier P4 commits also added eight keys that the wording changes replaced. They've been removed, so
they're in neither total.

- **Finding them:** each PR's Swift text was extracted before and after it, both ways. Every key that
  went was checked again on this branch, and all 38 on P3's list could go. The ten that P4 replaced
  were checked the same way.
- **Checking them:** every Swift file was searched, including tests, extensions and the watch, and code
  in any `#if`. So was every plist, script and JSON file. That included interpolated and joined strings,
  and keys that differ only in case or punctuation. The few places that look up a key from a variable
  were read: none can be given one of these.
- **Two are still in Swift, but never looked up:** *The file* is part of an add-on error. A test's list
  of sentences has *There's no conversation on this phone yet*; the screen's sentence has a full stop
  and its own key.
- **Kept:** Settings search's seven old names, and text these PRs didn't replace. That includes some
  older report text nothing uses, such as two notes that name *Settings → Diagnostics & Support*.

**Fixed before the review: 29 older translations in 5 keys.** The review changed nine of them
again. Before the review, each older key used by the report screen, its messages,
*Reports* and *Get Help*, the pilot settings and the banners was read in every language. So were the
text at the top of the page and the *Delete AI Turn Records* row. Only real mistakes were fixed, not
style:

| English | Languages | What was wrong |
|---|---|---|
| Nothing is ever sent on its own… | ar, fr-CA, ja, ko, zh-Hant | It could be read as nothing being sent alone, or by itself. Arabic also said you *record* every line, not see it |
| | zh-Hans | It said nothing had been sent separately, and didn't say who sees every line |
| | it, pt-BR | It said a report is made only when you ask for it and see every line |
| Include conversations outside jobs | ar, fr-CA, hu, it, ja, ko, nl, pt-BR, zh-Hans | The word meant employment, work, the workplace or tasks, not the app's word for jobs. The Dutch verb can also mean *record* |
| Email Report | ar, it, ja, ko, nl, zh-Hans, zh-Hant | It named a report about email, or an email report, not what the button does |
| Discord | it, ko, nl, pt-BR | The app's name had been translated as the word for strife |
| Masked before you saw it: … | hu | It used the word for someone wearing a mask |

**The catalog edits**

- **Each kind of change has its own commit:** three of additions, three of removals and three of fixes.
  With `git diff --minimal`, the additions remove no lines (7,168, 880 and 264 added) and the removals
  add none (4,782, 616 and 264 removed). The fixes change 29 lines, then 240, then 23, one for each value. A
  script checked that the 240 are only translation values, in the languages and keys listed.
- **Nothing else changed:** against `main`, there are 9,774 keys instead of 9,746, and 172 older values
  in 34 keys are different. The other 9,656 entries are byte for byte the same. Keys are
  still in Xcode's order, with no duplicates and no new stale keys. The scripts that prove this
  caught every planted mistake.
- **The widget, watch and watch widget catalogs have none of these keys,** so nothing in them changed.
- **The phone-only build's copy of the catalog** leaves out entries with certain words in any language.
  It keeps all 84 new keys and 32 of the 33 fixed
  older ones. The other is about the band check, and `main`'s copy leaves it out too.

**How the translations were checked**

- **By script, for the 84 new keys in all 14 languages:**
  - nothing missing, empty or left in English
  - placeholders, numbers, separators, final punctuation, quotation marks, product names and *custom*
  - the wrong script or language, such as Russian letters in Ukrainian or Simplified characters in
    Traditional Chinese, and lengths that stand out
  - every Settings path, *Medical Compliance* and *Field Assist*, exactly as each is translated in the
    catalog. *Files* is written as the catalog writes Apple's app, which in Hungarian takes an ending
  - brackets in pairs, and the same ones as the English where it has any
  - 36 phrases and terms, each written one way. They include a pilot, an AI turn, who a report goes to,
    an empty field, who sends a report, and the report as the subject of *but not your
    location*. The two long paragraphs match after their first sentence
  - counts of negations, limits (*only*, *until*, *while*, *still*, *can*) and *developer* and *company*.
    The differences were read: each was only how that language says it
- **Planted mistakes:** the scripts caught all 43. The catalog guard allows up to 5% of a language to be
  missing, so the exact count has to show a missing translation, and it does.
- **By looking them up:** a compiled copy had no warnings. Foundation looked up all 84 keys in every
  language, with sample values and line counts of 0, 1, 2, 3, 5, 11, 21 and 100. It also looked up the
  161 older values that had changed by then. All 1,435 results were right. That was before the last 23
  fixes. The final catalog compiles with no warnings. Foundation puts direction
  marks around addresses and file names in Arabic and Urdu.
- **By running the extraction again:** the only report text still missing is what was left out on
  purpose, and the failed-turn reason below. Each of the 84 keys was taken out in turn. The mode that
  lists every possible key reported all of them, and the usual mode reported 76.
- **By Python copies of the guards:** the tests that read the catalogs, except
  `testCompleteLanguagesAreOfferedAsBundled` and `LensButtonRowLanguageTests`, which need the app. No
  lens button uses any of these keys. Every language still has all its translations: 9,689 of 9,689
  before, and 9,717 of 9,717 now.
- **By reading them:** the translator checked each translation against the English, language by
  language, and then its negations, limits and recipients. The review below is separate.

### The independent review

A reviewer who hadn't made the translations read 65 of the new keys and 38 older ones, in all 14
languages. These say what's in a report, who receives it, or how it's sent, kept or recorded. The
reviewer also read `%lld lines`. The reviewer isn't a native speaker.

| | Found | Correction used | Fixed with different words | Rejected |
|---|---|---|---|---|
| Critical | 0 | 0 | 0 | 0 |
| Important | 51 | 47 | 4 | 0 |
| Minor | 94 | 70 | 24 | 0 |

- **Each finding** was checked against the English, the code and the rest of the catalog before it was
  decided. For 21 minor findings, the reviewer was unsure: 13 of those suggestions were used, and eight
  were fixed with different words. A script checked that all 145 have a decision, and that each final
  text is the one in the catalog.
- **Six were in keys the new English replaced:** four important ones (Chinese technical details, where
  *it includes* could be about what's left out) and two minor ones (in the text under *Delete AI Turn
  Records*). They're fixed in the new keys, and all 14 languages now say it's the report that includes
  those details.
- **The same mistakes elsewhere:** another 101 values had the same problem as a finding, or used a term
  that changed. Altogether 240 values changed in 54 keys: 22 new keys and 32 older ones. That includes
  three descriptions of support reports on the Jobs tab, three French ones on the glasses pages, the hint
  under *Report this reply* and the name of *Delete AI Turn Records*. Where *Pilot reports* has a new
  name, every sentence about them uses it. No other sentence names *Delete AI Turn Records* or *Include
  conversations outside jobs*. No extension's catalog has any of these keys.

| What | How it's written now |
|---|---|
| A pilot (a trial) | ar المشروع التجريبي · es-MX programa piloto · fr-CA projet pilote · hu pilot- · it progetto pilota · ja 試験運用 · ko 시범 운영 · nl pilot · pt-BR programa piloto · ru пилотный проект · uk пілотний проєкт · ur پائلٹ پروجیکٹ · zh-Hans 试点 · zh-Hant 試用 |
| An AI turn | ar تفاعل مع الذكاء الاصطناعي · es-MX turno de la IA · fr-CA échange avec l’IA · hu AI-forduló · it turno dell’IA · ja AIターン · ko AI 턴 · nl AI-beurt · pt-BR interação da IA · ru обращение к ИИ · uk звернення до ШІ · ur AI ٹرن · zh-Hans and zh-Hant AI 回合 |
| Who a report goes to | ru, ja, ko and Chinese name the recipient or address. uk says who it's addressed to. The others use an ordinary word for *go* |
| *Empty:* | ja, zh-Hans and zh-Hant now say the field is empty, not *if it's empty* or *leave it empty* |
| A support report | In all the text the app uses, it's now *rapport de soutien* in fr-CA and *rapporto di supporto* in it |
| *This report says where* | Every language now says it's where in the app |
| *Nothing is sent until you send it* | ar, hu, it, ja, ko and ru now say that the person is the one who sends it |
| *That day's* | In the pilot description, the debug messages are now separate in every language. *These*, under the pilot contacts, is clearly the addresses, and only the offer of a report depends on them |
| A job | One job, or something that isn't part of any job, never being at work |

- **For a native speaker to check first:**
  - the word for a pilot in ar, es-MX, hu, ja, nl (for the Netherlands and Belgium), pt-BR, ru and ur.
    zh-Hant 試用 is also the word for *try*
  - who a report goes to, in ru and uk
  - an AI turn in ar, and *Empty:* in both kinds of Chinese
  - Hungarian *Bejelentés* for reporting a reply, and *a job* in Urdu

**The reviewer's recheck (2026-12-02).** The same reviewer read 296 final values again: the 42 new ones,
the 240 that changed, and *%lld lines* in every language. They also read the support email note's
sentences together in the app's order in every language. They weren't shown how each finding had been
decided.

- **Of the first 145 findings,** 139 are fixed (47 important and 92 minor). The other six were in text
  the new English replaced, and the new text doesn't have those problems. Nothing was lost in the fixes.
- **No critical problems.** There were 11 new important ones and 18 minor ones, some in text outside the
  296. All 11 were in three older strings about exporting a job or a day on the Jobs tab. *Manual pages*
  had become pages made by hand, and a transcript had become a record of the work. None of the 11 was on
  the report screen, in the support email note or under *Delete AI Turn Records*.
- **All 21 definite corrections were used:** the 11 important ones and 10 minor ones. Four of those make
  it clear in both kinds of Chinese that the whole report can have customers' names, not just the company
  details. The other eight minor findings are low confidence, so they're left for a native speaker.
- **Two more, on the *Export a day…* button, weren't from the review.** In Korean it used the word for
  exporting goods, and the Hungarian wasn't grammatical. Both now match *Export transcript…* in their
  language. So 23 values changed in seven keys, and nothing else. **The reviewer hasn't seen these 23 in
  the catalog.** 21 are the reviewer's own words.
- **Limits:** 104 of the final values are exactly what the reviewer first suggested, so the recheck was
  partly of their own words. One of their scripts also loaded a list they'd been told not to read. They
  say they didn't use anything from it, and replaced the script straight away. The reviewer isn't a
  native speaker, so no language is fully verified.

**Found, and not changed.** The owner hasn't decided about any of these. The reviewer raised most of the
English ones, and each was checked against the code.

- **What's in a report**
  - The note under *Include conversations outside jobs* only says the activity trail is still included.
    A day's report still has the app's events and the newest debug messages too. Neither is limited to
    jobs.
  - The descriptions say *what was asked and what came back* and *everything said*, but some of that can
    be cut or missing:
    - Searches, lookups and rule chains: long questions and results are cut. A lookup's result leaves
      out the book's text, or only its size is kept. If the AI provider ran a search itself, only the
      pages and passages it cited are kept.
    - Live voice modes don't record AI turns, and private conversations don't keep these words. AI turn
      records are removed after 14 days, or sooner if they reach their storage limit. The app keeps 200
      conversations, so an older job's AI replies may be gone.
    - The text under *Delete AI Turn Records* has the same limits.
  - Full reports also have the region, App Store country, time zone and self-test results. *Details
    about this phone* doesn't name them.
  - The pilot reports description doesn't say that:
    - the debug messages are the newest 60 lines when the report is made
    - nothing is offered without valid contacts, or while a job, a live session or CarPlay is open
    - days from the last week can be offered
  - *This report includes what was said* is shown for every full report to the developer, even a day with
    nothing said.
- **Who it goes to**
  - *Send a report so we can fix it?* is shown even if the report goes to a support email, which can be
    the company's.
  - When a licence code is removed, the message says reports *can be addressed to the app's developer*.
    They can't while another usable support email is saved, because full reports only go to that.
  - *You can't choose the developer*, on a company phone, isn't true of its pilot contacts. The note
    about the developer's own address on a company phone doesn't cover them either. It only says pilot
    reports follow their own settings while they're on.
  - *Who will receive that day's conversations and jobs* (pilot contacts) sounds certain, but nobody has
    received anything until it's sent and delivered.
- **The support email**
  - *Your company hasn't added a support address* is also shown when one was added but can't be used,
    because it's mistyped or the developer's, and there's no usable office address.
  - The notes say reports can only be shared or saved until the support email is added or fixed. There
    are other ways that can change: on a company phone, adding an office address the app can use, and on
    a personal phone, turning Medical Compliance off. *Will go to … until it's fixed* can also change
    before then, if the office address changes.
  - The field's hint says it's where reports are emailed, but the saved address isn't always used. The
    note under the field says so.
- **Sending**
  - *Mail couldn't send the report. Share or save it instead.* and *Email, share and save all use this
    file* both say a pilot report can be saved, but it can't. The second also mentions email when there's
    no address, and so no **Email Report** button.
  - The note under **Email Report** says it opens an email. If the phone can't send mail, the share
    sheet opens instead. The app only knows that mail can't be sent (`canSendMail()` is false), which may
    not mean there's no account.
  - Two *This phone has no Mail account* messages, the ones without an address, can't appear, because
    there's no **Email Report** button without an address.
  - The pilot report's no-address sentence uses *→* in its Settings path. The other new text uses *›*.
- **Text on the screen that's always English:**
  - The reason for a report from a failed turn (*An AI turn failed at …*), which also goes into the
    email. The reasons for crash and reply reports are translated.
  - *No job number*, where a job has none.
  - What's on each day in the day menu, such as *2 jobs, 1 conversation*. It can also say *1 AI turns*
    or *1 activities*.
  - What was masked, which shows the app's own names, such as `labelled_secret`.
- **Older translations outside the report screen:** *Jobs* as a title means recruitment or employment in
  Korean, Hungarian and Portuguese. In the Jobs tab's description of a support report, *manual pages*
  can mean pages done by hand in Arabic, French and Hungarian.

**Public pages:** PR 1320's pages, guide and review notes, merged and live since 2026-12-02, were read against the new words. They
already say a day's or job's AI turns include searches, lookups and rule chains, that these reports can
be shared or saved when there's no address, that technical details go to the developer when there's no
usable support address, and that pilot reports go to their own contacts. They also already list what
the new technical details and AI turn record text adds: the mode, AI provider, speech setting, counts,
glasses results, lookups and rule chains. Nothing in them needs to change. One optional change: the
support guide says Settings *shows where reports go instead*. With no address to use, it says they can
only be shared or saved. Nothing on that branch was edited.

**Still to do:** the focused tests and a Release build. P5's phone checks include
a right-to-left language. In P5, also turn pilot reports on and off in Settings and check that the note
changes. A native speaker hasn't read any of these translations.

## Risks

- **A technical report may be less useful without the debug log.** Events already cover most of it.
  If something important is only in the debug log, it becomes an event with fixed words, through
  `PrivacyLog`, not free text in the report.
- **A company may stop getting reports where it expects them** (decisions 2 and 4). Settings shows
  the address reports go to now, and why. The PR and release notes say what changed.
- **Removing a code doesn't remove its jobs.** With no enrolment, removing the code makes the phone
  personal, but its earlier jobs stay. Reports with those jobs could then be addressed to the
  developer. This is already the case today. *Remove Licence* will say so and ask first, and the
  screen says who each report goes to and that it includes what was said. Stopping it completely
  means recording which jobs belong to a company, which is a separate change.
- **Pilot reports are the one way the app can address a company's jobs to the developer** (decision
  3) while it treats the phone as a company's. It's one named case in the policy and its test. A
  second exception fails the test.
- **The developer's address can't always be recognised.** A personal address or one that forwards
  mail won't match. The list covers the published ones and both domains.
- **Moving every entry point at once makes P2 the biggest PR.** Moving them one at a time would leave
  two sets of rules working side by side, which is worse. P1 does the hard part without a screen.
- **Large files.** Up to 28,000 events can be kept. The preview draws lines only as they're scrolled
  to, the file is built off the main thread, and P5 tests the largest size on a phone.

## Out of scope

- Customer job reports, work orders, parts orders, stock reports, safety assessments, office sync,
  clinical exports and *Transcript* exports. They aren't merged or renamed.
- Sending anything automatically, a server, or a crash-reporting or analytics SDK.
- Changing what Plan NI leaves out, how long anything is kept, or which crash details are kept.
- Screenshots, audio or video in a report.

## Search box (2026-12-02)

The job picker's search box now shows iOS's own "Search"; its old prompt was cut off at the largest
text size and had no translations. "Search by job number, vault or machine" is a line that wraps,
shown from when the box is tapped until something is typed, and is in all 14 languages. See
[Plan NE, "The other search boxes"](NE-settings-search-and-pins.md#the-other-search-boxes-2026-12-02). A look on a phone, with VoiceOver, is owed.
