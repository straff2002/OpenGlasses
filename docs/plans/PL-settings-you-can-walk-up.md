# Plan PL — Settings You Can Walk Up (Automation & Agents on the hub in four steps, names that say what a thing does, and Help apart from Advanced)

**Status:** 🚧 P1–P3 built 2026-12-30, in the same PR as this plan, and on a phone as a signed
Release build. On 2026-12-31, after the owner had it on that phone: Your computer came out of the
Experimental section, and the page stopped being four numbered steps. It is settings in the order
they are used, with one suggestion of what to try next on top and the four stages on a screen of
their own ("Settings first, a guide on top", below). P4–P6 are not started.
**Related:** Plan [HA](HA-settings-hub-and-org-lockdown.md) (one list, the company lock), Plan
[KH](KH-from-capabilities-to-use.md) (the eight hub rows, Everyday), Plan
[NE](NE-settings-search-and-pins.md) (search and pins), Plan
[OI](OI-experimental-sections-and-the-meta-review-build.md) (Experimental sections), Plan
[OW](OW-a-catalogue-of-shortcuts.md) (Shortcuts, the daily checks), Plan
[OB](OB-your-own-agent-address.md) (your own agents), Plan
[NO](NO-one-report-screen.md) (the report screen).

## Trigger

The owner, 2026-12-30: "Can we do some reorganising there? Agentic features is being buried away but
has capability." Then: "we want people to step up to these capabilities, so we need them to be able
to walk to use more, and make names / comments less confusing and more capability focused." And:
"think about how we simplify advanced & support, so much is buried in developer that should be
easier to see."

It came up because Read Notifications Aloud, which uses no AI model and no agent, was placed under
Agentic Features, where it shows only with Agent Mode on.

## What was wrong (build 969)

- **Agentic Features was the last row of the sixth section of the Assistant page.** With its switch
  off the page was that switch and nothing else, so nobody could see what it gives.
- **The app disagreed with itself about where it is.** About twenty strings said "Settings, Agentic
  Features, Your computer". About ten said "Settings → Assistant → Agentic Features".
- **Agent capability was in four places:** Agentic Features, Connections (Gateways, MCP Servers),
  the tools list (MCP Server, Custom Tools, Suggested Skills) and Everyday (Scheduled Tasks).
- **A gate that was not needed.** Email and Message Checks showed only with Agent Mode on. The
  intents that run them never read that setting.
- **Three screens could not be found by search:** Agent Safety, Remote Agents, Email and Message
  Checks.
- **One switch had three names:** Agentic Features, Agentic Mode, Agent Mode. "Meta Agent" read as
  the glasses maker. "MCP Server" and "MCP Servers" differ by a letter and mean opposite things.
- **One section held 18 links**, mixing permissions, document libraries, skills and a server.
- **One screen had three names.** The Services screen is "Services & Integrations" in one row,
  "Camera, Recording & Streaming" in another, and titled "Services". It mixes voices, speech
  recognition, web search, the camera and live streaming.
- **Duplicates.** Recordings, Meeting Records and Memory were each linked twice.
- **Developer, three taps down, held switches a wearer should see:** Speak as it writes, Check Blind
  Assistant answers, Field-mode tool profile.

## What the person sees

### The hub

Nine rows, ten on an expert's phone. The status card stays on top.

| Row | Holds |
|---|---|
| Assistant | Models, personality, how it behaves, Voice & Triggers |
| Everyday | Memory, My Day, getting around, home, translation, health, My Manuals |
| **Automation & Agents** | The four steps below |
| Devices & Privacy | Glasses (with Display & HUD behind them), watch, ring, privacy, recordings, going live |
| Tools & Skills | What the assistant can do, your library, skills, your apps and services |
| Accessibility | As before |
| Field Assist | As before |
| Assisting | An expert's phone only, as before |
| Look & Feel | As before |
| Advanced & Support | As before until P5 |

### Automation & Agents

One page, four steps, each with a line that says what you get. Every step is drawn whether or not
the one before it is on. A step that cannot be used yet is dimmed and says "Turn on step 2 first".
The one exception is a company phone whose profile pins the switch off: steps 2 to 4 are not drawn
there, as before.

| Step | What you get | Rows |
|---|---|---|
| 1. Hear what needs you | Runs from Shortcuts. No agent, nothing to switch on here. | Read Notifications Aloud (lands with its own PR), Email and Message Checks, Notification Digest, a link to Describe Screenshots |
| 2. Let Avenkin work on its own | Tasks on a schedule, check-ins on your goals, and jobs of more than one step, without asking each time. | The switch; Scheduled Tasks; Shortcuts it can run; What it must ask first; Quick questions and check-ins |
| 3. Connect your computer and agents | Hand a job, or a picture, to an agent on your computer or in the cloud. | Your computer (pair with Avenkin Desk by a code on its screen); Coding agents; Send a picture with a task; then the Experimental section: Connect your own agents, Your agents, Agent activity |
| 4. Run your own | Your own agent server and tool servers, and the agent's own files. | Your own agent server; Tool servers it can use; Let other apps use this phone; Tools you made; Skills it suggests; The agent's own notes; onboarding, export, reset |

Read Notifications Aloud lives in step 1. Describe Screenshots stays in Accessibility, because that
row is kept in Simple Mode and under a company lock; step 1 has a second link to the same screen.

### Names

A name says what the thing does. A supporting line says what you get. The stable ids behind them do
not change.

| Was | Now |
|---|---|
| Agentic Features (the row and the page) | Automation & Agents |
| Agentic Features / Agentic Mode / Agent Mode (the switch) | Let Avenkin work on its own |
| Let Agents See | Send a picture with a task |
| Agent Safety | What it must ask first |
| Remote Agents | Coding agents |
| Agent Model, Behavior, Check Frequency (three sections) | Quick questions and check-ins (one screen) |
| Agent Model | Model for quick questions |
| Run On-Device Model | Answer quick questions on this phone |
| Chattiness | How much it speaks up |
| Connected / Disconnected: every N min | Check every N minutes with glasses on / with glasses off |
| Meta Agent | The agent's own notes |
| Gateways | Your own agent server |
| MCP Servers | Tool servers it can use |
| MCP Server | Let other apps use this phone (the row was removed on 2026-12-31) |
| Custom Tools | Tools you made |
| Suggested Skills | Skills it suggests |
| Connections (the row) | Tools & Skills |
| Tools the AI Can Use (one section of 18) | What it can do · Your library · Skills |

Other sentences speak of the switch as a sentence, not as a name: "Avenkin isn't allowed to work on
its own yet. Turn that on in Settings, Automation & Agents."

## Where every screen goes

Left where it is unless it is in this table.

| Screen | Was under | Now under | Phase |
|---|---|---|---|
| Agentic Features page | Assistant › How It Behaves | Hub row Automation & Agents | P1 |
| Scheduled Tasks | Agentic Features, and a link in Everyday | Step 2; the Everyday link stays | P2 |
| Shortcuts | Agentic Features | Step 2 | P2 |
| Agent Safety | Agentic Features | Step 2, as What it must ask first | P2 |
| Agent Model, Chattiness, Check Frequency | Agentic Features, inline | Step 2 › Quick questions and check-ins | P2 |
| Email and Message Checks | Agentic Features, behind the switch | Step 1, no switch needed | P2 |
| Notification Digest | Connections › Services | Step 1 | P2 |
| Describe Screenshots | Accessibility | Accessibility, and a link in step 1 | P2 |
| Remote Agents | Agentic Features | Step 3, as Coding agents | P2 |
| Your agents, Agent activity | Agentic Features › Experimental | Step 3 › Experimental | P2 |
| Your computer | Agentic Features › Experimental, behind Connect your own agents | Step 3, first row, needing step 2 only | P2 |
| Gateways (with its bridge and its remote log) | Connections | Step 4 | P3 |
| MCP Servers | Connections | Step 4 | P3 |
| MCP Server, Custom Tools, Suggested Skills | Tools the AI Can Use | Step 4 | P3 |
| Quick Actions, Tools, Always Allowed, Siri & Search | Tools the AI Can Use | Tools & Skills › What it can do | P3 |
| Custom Vaults, Personal Notes, Documents, Study Mode, Reading, Health Vault | Tools the AI Can Use | Tools & Skills › Your library | P3 |
| Skill Packs, Add-ons, Playbooks, Voice Skills, Skill Store | Tools the AI Can Use | Tools & Skills › Skills | P3 |
| Works with your iPhone, About Weather Data | Connections | Everyday | P4 |
| Services (voices, speech recognition, diarization) | Connections › Services & Integrations | Assistant › Voice & Triggers › Voices and speech recognition | P4 |
| Services (web search) | the same screen | Assistant › How It Behaves | P4 |
| Services (camera, photos, recording, live streaming) | the same screen, also linked from Capture | Devices & Privacy › Camera, recording and going live | P4 |
| Hardware & Privacy | Devices & Privacy | Two screens: Microphone and audio; Privacy and history | P4 |
| Recordings, Meeting Records, Memory (second links) | Hardware & Privacy | Removed; each keeps its one home | P4 |
| Insights, Cloud AI Sharing, How Your Requests Are Processed | Devices & Privacy | Privacy and history | P4 |
| Help | A card of its own on the hub | Help & Support | P5 |
| Developer, Prompt Inspector, Network Activity and the rest of Advanced | Advanced & Support › Advanced | See P5 | P5 |

These do not move: AI Models, Roles, Realtime Models, Personas, System Prompt, Smart Routing, Vision
Images, Voice & Triggers, Sounds, Buttons and Gestures, everything in Everyday, My Manuals, Glasses,
Display & HUD and its four screens, Display Backend, Listening When Glasses Connect, Temple Taps,
Apple Watch, Smart Ring, Medical Compliance, Caption Sessions, Accessibility and its screens, Field
Assist and its screens, Assisting, Look & Feel, Languages, Character, Subscription, About.

## Design

### The row is a category (P1)

- A new category, `automation`, after `everyday`. A category is what a company profile opens or
  locks, and a company will want to lock agents apart from the choice of model.
- **Locked by default on a company phone**, like every category nobody has opened. It is hidden in
  Simple Mode, as the page was.
- **A company keeps what it had.** A profile that opens `intelligence`, where the page was, and names
  `automation` in neither list opens `automation` too. A profile that opens only `connections` or
  `tools` does not: on that phone the five rows that moved to step 4 are locked until the profile
  names `automation`. A lock that widens by itself is the wrong mistake to make. The switch stays
  under the company's own key, so a profile that pins it off still takes steps 2 to 4 away.
- **An older build is safe.** It drops a category name it does not know and says so.
- **The profile tools know the id:** the contract list in the licence tool and the profile script.
- `AgenticFeaturesView` keeps its type name; only what it draws changes.

### Search, pins and links

- **No entry id changes.** Pins store ids, so every pin survives. The page's old entry,
  `agentic-features`, is replaced by `category-automation` through the replacements list.
- Entries that moved change category only. Their breadcrumb follows by itself.
- New entries: Email and Message Checks, Notification Digest, What it must ask first, Coding agents,
  Quick questions and check-ins.
- Screens in steps 2 to 4 are found by search only with the switch on, because a result must open.
  The switch's own entry carries their names as keywords, so a search for "scheduled tasks" with
  the switch off finds the switch.
- Nothing linked to Agentic Features from outside Settings before. The category gives it a link for
  the first time, and the dimmed Scheduled Tasks row in Everyday uses it.

### The steps

- A step's rows are disabled, not removed, while its switch is off.
- Step 1 needs no switch. Its rows are never dimmed.
- The Experimental section for this area sits straight after step 3, under its own Experimental
  header, because the features in it are step 3's.
- Shortcuts it can run stays behind the switch. Opening it to everyone changes what the assistant
  may do, which is not a matter of where a row is drawn.

### Words

- New English strings go in as written. Other languages show English until the catalog sync (P6).
- No plan letters, no "beta", "experimental" or "coming soon" in any label. "Experimental" stays as
  a section header only.

## Advanced & Support (P5, proposed, not built)

**Today.** One row joins two opposite readers: a person who needs help and a power user. Help is in
three places: a card on the hub, Get Help on this page, and Discord under About. Developer is three
taps down and holds twenty sections of three different kinds.

**Proposed.**

- **The row becomes Help & Support.** It takes in the hub's Help card, so the hub loses a card.
  Order: Help; Check that it works (the self-test and Run Diagnostics, with links to Check the
  Assistant Is Ready and Fit check); Send a Report; contact; Handing the phone to someone (Simple
  Mode, Lock Settings); Delete AI Turn Records; then one link, Advanced.
- **Advanced is grouped by what you want, and Developer goes away as a name:**
  - *See what it did:* What the assistant was told (Prompt Inspector), Where data went (Network
    Activity), How long answers took (Turn Latency), Event log (Debug Events), Usage (Insights).
  - *Check a part:* GPT-Live, unasked descriptions, the search model, Compare recognisers,
    notification buttons, background refresh, glasses checks (frame cadence, ring packets, the
    HeyCyan check).
  - *Try early:* Experimental Features, the one list of all of them.
  - *For testers:* Meter as a store build, the test relay, the probes, the simulated display, Manual
    Languages, Author Capture-Flow.
- **Three switches leave Developer for the screen they belong to:**
  - Speak as it writes → Assistant › Voice & Triggers › Pause & Interruptions.
  - Check Blind Assistant answers → Accessibility, beside Scene Narration.
  - Field-mode tool profile → Field Assist.
- **Live Vision** → Assistant, beside Vision Images.

## Phases

- ✅ **P1** The category and the hub row. The page opens from the hub. Paths in strings are fixed.
- ✅ **P2** The four steps, the names, the daily checks out from behind the switch, Notification Digest
  into step 1, the missing search entries.
- ✅ **P3** Gateways, MCP and custom tools into step 4. The 18-link section becomes three. The
  Connections row is named Tools & Skills.
- **P4** The Services screen becomes three. Hardware & Privacy becomes two. Second links go. Works
  with your iPhone moves to Everyday.
- **P5** Help & Support and the regrouped Advanced, once the decisions below are taken.
- **P6** The new words in every catalog language, as its own PR.
- **P7** A look on a phone: each step with the switch off and on, Simple Mode, a company profile, a
  pin made before the change, VoiceOver through the new page.

## Settings first, a guide on top (2026-12-31)

The owner, with the four steps on his phone: ease back on the steps, make it guideable, keep the
settings there for those who use them, and remember which change often and which rarely. So the
page is settings again, and the walk up is a guide laid over it.

- **One suggestion on top.** "Try this next", one thing, with a button that does it and "Not now".
  In order: a daily check of email and messages; the switch; pairing a computer. A wearer with the
  switch already on is not sent back to the start. Nothing that needs the switch is suggested where
  it cannot be used (pinned or hidden by a company, Medical Compliance for the computer). "Not now"
  is remembered as a count and nothing else. When nothing is left, the suggestion is gone.
- **The whole path** is a row under the suggestion, always there. Its screen has the four stages,
  numbered, with what each gives, and brings back the suggestions said "not now" to.
- **No numbers on the page, and no text that only explains.** The owner, the same day: this should
  be production ready, so not everything needs a comment. The page has no introduction, the switch
  has its (i) and no line under it, and a section has words under it only while some of its rows are
  dimmed: "Dimmed rows need Let Avenkin work on its own." The line
  under The agent's own notes went too. The ones under Export and Reset stay: they say what those
  buttons send and destroy. The switch's name replaced "step 2" on the
  three other screens that said it.
- **Ordered by how often a row is touched:**

| Section | Rows | Needs the switch |
|---|---|---|
| (no header) | Let Avenkin work on its own | |
| Runs for you | Scheduled Tasks; Email and Message Checks; Read Notifications Aloud (added when its own change merged, 2026-12-31); Notification Digest; Describe Screenshots | Scheduled Tasks only |
| How it behaves | What it must ask first; Quick questions and check-ins; Send a picture with a task | all |
| Connected | Your computer; Coding agents; Your own agent server; Tool servers it can use | Your computer and Coding agents |
| Tools and skills | Tools you made; Skills it suggests; Shortcuts | all but Tools you made |
| Experimental | Connect your own agents, Your agents, Agent activity | all |
| The agent's own notes | The notes; onboarding, export, reset | all |

  The first three are what a wearer turns on, adds to and adjusts. The rest are set up once. The
  split is a first reading of what each row does, not a measurement.
- **"Let other apps use this phone" has no row** (owner, 2026-12-31: not even in a development
  build; hidden there, and out of Release). It was the phone's own tool server, which already
  refused to listen in a Release build and showed "Unavailable" there. Its row and search entry are
  gone in every build, a pin for it opens Automation & Agents, and its screen is compiled into a
  Debug build only, with nothing that opens it. The server and its switch are unchanged: a
  development build can still turn it on by its saved setting.
- **Nothing else about gates changed.** The rows that needed the switch still do, the seven that never did
  still don't, and where a company hides the switch the rows that need it are left out.

What "As built" says below about rows, gates, search and names still holds. What it says about step
headers and their footers does not.

## As built (P1–P3, 2026-12-30)

Where it differs from the text above, or settles something the text left open:

- **Three of step 4's rows are never dimmed.** Your own agent server, Tool servers it can use and
  Tools you made could be opened without the switch where they were, so they can here: moving a row
  takes nothing away. With the switch off, step 4's footer says "Tool servers and tools you made work
  now. The rest needs step 2." Where a company pins the switch off, step 4 is drawn with those three
  rows only. The agent server's own screen still says it needs the switch, as it did.
- **The switch has a search entry of its own,** `work-on-its-own`. The page's entry carries the old
  names, and the switch's entry carries the names of what it unlocks.
- **With the switch off, step 2's footer says "Turn on the switch to use the rest of this step."**
  Steps 3 and 4 say "Turn on step 2 first."
- **The Shortcuts row keeps the title of the screen it opens,** not "Shortcuts it can run".
- **The Experimental section is drawn only with the switch on,** a relay and a build that has it, as
  before. It is not dimmed.
- **Your computer is the first row of step 3 and needs step 2 only** (owner, 2026-12-31). It was
  the third row to appear after Connect your own agents was turned on, in a section most wearers
  never open, while Coding agents led with tokens to paste. The rule that lets a paired computer
  be used no longer reads that switch, which is the relay's: a computer is paired by its own code
  and reached over the wearer's network. It still needs step 2 and is still off in Medical
  Compliance. So a build with no Experimental section has it too, and the privacy text says what a
  paired computer is sent in such a build. A wearer who paired a computer and later turned Connect
  your own agents off has that computer working again. Coding agents opens with a row to the same
  screen, and says to choose Your computer as the backend once it is paired.
- **The fix-up of a missing quick-question model** runs when Quick questions and check-ins is opened,
  not when the page is.
- **The phone-only copy keeps "Connected / Disconnected: every N min"**, because it has no glasses to
  name.
- **The dimmed Scheduled Tasks row in Everyday can be tapped.** It opens Automation & Agents.
- **Tools & Skills draws What it can do, Your library and Skills first,** then the apps and services.
- **Two recorded prompt fixtures** (the local-model qualification and the model-behaviour suite) hold
  the app guide's text. They were changed by hand to match, not recorded again.

## Tests

- `SettingsHubRowTests`: nine rows in order, what each holds, the category ids, the contract list.
- `SettingsHubTests`: the catalog order, the screen inventory with the new chains.
- `SettingsIndexTests`: the id list with the new entries and the one replacement; breadcrumbs;
  nothing hidden leaks; the switch's keywords name what it unlocks.
- `ManagedLockdownTests`: `automation` is locked by default, opens with `intelligence` unless the
  profile names it, and does not open with `connections` or `tools`.
- `AutomationGuideTests`: a new wearer is walked up one thing at a time, one with the switch on is
  not sent back, "not now" is remembered, and nothing is suggested where it cannot be used.
- `AutomationRowsPolicyTests`: the seven rows that never needed the switch are drawn outside its
  condition and the rest only inside it; the page has no numbered header; the guide is on top.
- New: Your computer leads Connected, is not in the relay's rows, is found by search with the switch
  on whatever the relay's switch says, and its rule does not read that switch.
- New: every step is drawn with the switch off; steps 2 and 3 are not drawn when the company pins the
  switch off; step 1's rows, and step 4's three that never needed the switch, never depend on it.
- The licence tool's contract tests and the profile script know the new id.

## Decisions

**Taken by the owner, 2026-12-30:**

1. Nine rows, not eight.
2. The row is named Automation & Agents.
3. Read Notifications Aloud lives in step 1.
4. Describe Screenshots stays in Accessibility, with a second link from step 1.
5. Later steps are dimmed, not hidden.
6. Shortcuts it can run stays behind the switch.

**Built on the recommendation, the owner's to change:** every name in the table above.

**Open, for P5:**

7. Is the row called Help & Support, with Advanced as one link inside it? Recommended: yes.
8. Does Check Blind Assistant answers move to Accessibility, where a wearer can turn it off?
   Recommended: yes, and it stays on by default. It is a safety check, so it is the owner's call.
9. Does Speak as it writes become a setting everyone sees? Recommended: yes. It is on by default.
10. Does the name Developer go, with its contents split into the four groups? Recommended: yes.
11. Does Usage (Insights) move from Privacy to Advanced › See what it did? Recommended: yes.

## Out of scope

- What any feature does. This plan moves rows, names them and changes one gate (the daily checks).
- Whether the quick-question model should work without the switch. It is routed that way in code
  today, and changing it is a behaviour change.
- The Field Assist screen, which is one long screen of its own.
