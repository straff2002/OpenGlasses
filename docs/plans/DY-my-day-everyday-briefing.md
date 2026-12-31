# Plan DY — My Day: Everyday Briefing and Preparation

**Status:** ✅ P0–P4 implementation and automated verification complete (2026-08-31);
physical-device routing, permission/lock/audio, oldest-phone latency, and accessibility walkthroughs still owed
**Origin:** The opportunity assessment names Everyday Briefing as the P1 daily-retention loop and
places it before differentiated intelligence such as the private-memory timeline.
**Priority:** P1 everyday product, immediately after the DK privacy close-out.
**Surfaces:** Phone and spoken audio first. No waveguide, HUD, or Neural Band dependency.

---

## Product promise

“Tell me what matters next, when I need to leave, and what I should prepare.”

My Day is one dependable daily view and spoken briefing, not another autonomous agent mode. It
combines information OpenGlasses can read authoritatively, ranks a small number of useful items with
deterministic rules, and offers direct actions such as opening an event, completing a reminder, or
starting directions. An LLM may make the wording natural; it never decides which commitments exist,
changes their times, or invents urgency.

## Verified starting point

Most primitives exist, but they are disconnected:

- `DailyBriefingTool` runs date/time, weather, and news in parallel and returns three labelled text
  blocks. It has no calendar, reminders, travel time, prioritization, preparation, or shared model.
- `CalendarTool` can list/create events, while `ProactiveAlertService` separately queries EventKit
  for 10-minute and imminent alerts. Neither exposes a reusable typed day snapshot.
- `AppleRemindersTool` is already registered and can create/list/complete reminders, despite Plan
  DV still saying the integration is absent. It owns a concrete `EKEventStore`, parses natural date
  strings locally, and completes the first substring match; those behaviors need the DV seam and
  ambiguity rules before My Day relies on it.
- `NotificationDigestService` already ranks and deduplicates OpenGlasses-owned calendar, geofence,
  proactive, and agent items. It is a “what changed?” queue, not a plan for the day.
- `AgentScheduler` can run a morning-briefing prompt, but only in Agent Mode and without a typed,
  authoritative input contract. It must become a trigger for My Day, not remain a second composer.
- Weather and location services exist. There is walking navigation, but no shared point-to-point
  travel-time estimator for leave-by decisions.

The gap is orchestration, prioritization, one configuration surface, and honest degraded states—not
more tools.

## Implemented P0/P1 slice (2026-08-30)

- `MyDayComposer` now produces a bounded typed snapshot from Calendar, Reminders, and Weather with
  stable source identity, deterministic urgency/order/caps, morning/daytime/evening behavior, and a
  deterministic spoken formatter. It does not call an LLM or persist source content.
- `EventKitDayStore` is the single injected EventKit owner for `CalendarTool`,
  `AppleRemindersTool`, `ProactiveAlertService`, and My Day. Unit tests use fake day sources and do
  not touch a real `EKEventStore`.
- Reminder creation now accepts only an optional absolute ISO-8601 `due_at`, rejects invalid/past
  values through a pure policy, and completes by stable ID. Title fallback refuses ambiguous
  matches instead of completing the first substring.
- The `daily_briefing` tool name and Siri intent remain compatible, but both now return the same My
  Day spoken snapshot. P3 moves scheduled delivery to the same service without an Agent Mode or LLM
  dependency.
- A feature-flagged **My Day** card replaces the decorative waveline in the centre of the Voice
  home screen. Its compact at-a-glance state shows what matters next, opens the full review surface,
  and yields room to active conversation; the full surface supports refresh, empty, stale, denied,
  offline/partial-source states, Calendar open, exact reminder completion, semantic text, and
  VoiceOver-labelled actions. The toggle lives under **Works with your iPhone** and defaults off;
  while off, the same home space offers an explicit setup action rather than requesting permissions.
- No display, HUD, waveguide, private-memory, news, digest, or travel-time dependency was added to
  the P0/P1 slice.

### Implemented P2 slice (2026-08-30)

- My Day now estimates MapKit travel time for the next timed event with a usable physical location.
  The origin can be current location or an explicit Home/Work address; walking, driving, and transit
  modes and a 0–60 minute buffer are configured in the existing My Day settings section.
- Leave-by is pure event-start minus route-duration minus buffer math. The route cache is in memory
  for at most five minutes and invalidates when the event, destination, route settings, time, or
  current origin changes materially. Event locations and resolved routes are not persisted.
- The deterministic composer ranks leave-by after an imminent commitment and before overdue work,
  shows the same result on the Voice-home My Day card/full review, and opens Apple Maps directions
  from the origin used for the estimate.
- `ProactiveAlertService` uses the shared travel source, suppresses its generic early warning when a
  route-backed leave-by exists, yields to the existing imminent alert inside two minutes, and sends
  one occurrence-stable item through speech/HUD, local notification, and digest delivery. Stable
  digest ingest is an upsert rather than an appended duplicate; one content-free occurrence ID
  prevents repeat speech/HUD delivery after relaunch.

### Implemented P3 slice (2026-08-30)

- Evening My Day now shows tomorrow's first commitment and one deterministic preparation cue. The
  same bounded snapshot powers the phone card, full review, command/Siri response, and schedule.
- My Day can include at most two live, actionable first-party digest updates. Calendar, Reminder,
  proactive, routine, and arbitrary third-party notifications are excluded; displayed title/body
  text is bounded, and dismissal returns to the digest owner and acknowledges agent-owned rows.
- The existing iPhone integrations screen now owns included-source controls, morning/evening times,
  opt-in scheduled speech, quiet hours, and content-free delivery-history reset alongside P2 travel
  settings. Calendar reads every account exposed through iOS EventKit—including Outlook/Microsoft
  365 accounts synced into iPhone Calendar—but does not directly access the Outlook app or Graph.
- A dedicated My Day scheduler replaces the legacy AgentScheduler morning row, so delivery no
  longer depends on Agent Mode or an LLM. It records one content-free occurrence key per slot/day,
  avoids first-use permission sheets, preserves denied sources as honest partial availability, and
  uses generic notification copy rather than private briefing content.
- Quiet hours defer delivery. Away, busy, offline, and power-reserve states still refresh and expose
  the deterministic phone briefing, while suppressing private speech.

### Implemented P4 slice (2026-08-31)

- My Day now asks for an autoupdating calendar on every refresh and scheduled-delivery evaluation,
  so timezone and daylight-saving changes do not require recreating the service. EventKit access
  checks return immediately for an existing grant or denial and request only while status is
  undetermined, allowing a later Settings regrant to appear on the next refresh.
- The deterministic composer and route-candidate policy keep overlapping and all-day events
  distinct, never route all-day/virtual/blank-location events, and retain the authoritative event
  when routing or weather is unavailable.
- Scheduled delivery explicitly defers while iOS protected data is unavailable and does not consume
  the occurrence marker. On-demand refresh also refuses to touch source adapters while locked and
  returns content-free unlock guidance; a later unlocked refresh loads the sources normally.
- Spoken output has a deterministic 35-second estimated ceiling using both word and character
  budgets. Partial-source warnings are admitted before item detail. Actual timing still depends on
  the installed voice and accessibility speech settings and remains a physical-device check.
- `MyDayMetricsStore` is local-only aggregate learning behind a closed enum API. It counts opt-ins,
  phone/voice/scheduled briefing requests, reminder/event/directions actions, dismissals, one
  seven-day return, latency buckets, and spoken-duration buckets. It has no free-form payload,
  event log, network/export path, or field capable of recording titles, locations, reminder text,
  notification bodies, or generated speech.

### Automated evidence (2026-08-31)

- Focused My Day contract/service suite: 14 passed, 0 failures.
- Focused P2 My Day/travel/digest suite: 41 passed, 0 failures.
- Focused P3 My Day/digest/delivery suite: 51 passed, 0 failures.
- P4-only hardening/privacy suite on iPhone 17 Pro / iOS 27 simulator: 11 passed, 0 skips,
  0 failures. It covers dynamic timezone refresh, DST skipped/repeated civil times, overlapping and
  all-day events, missing/virtual locations, route failure, offline weather, locked protected data,
  denial-to-regrant source transitions, fixed-vocabulary metrics, seven-day return, latency
  bucketing, and the estimated spoken-duration ceiling. EventKit/MapKit/lock tests use injected
  seams; they do not represent physical-device validation.
- Current focused My Day composer/service/travel/delivery/P4 matrix on iPhone 17 / iOS 27 simulator:
  41 passed, 0 skips, 0 failures.
- Full unit suite on iPhone 17 / iOS 27 simulator: 3,785 passed, 4 environment-gated skips,
  0 failures (3,789 total).
- Release iOS Simulator build with Xcode 27: passed.

### Physical-device-only verification still required

No physical-device checks were performed for P4. Before enabling My Day by default, run and record:

- Calendar and Reminders system-sheet denial, Settings regrant, and the next-refresh recovery path;
- a live timezone change and both DST-boundary scenarios against EventKit data;
- all-day, overlapping, and missing-location events from real calendar accounts;
- successful and failed MapKit routes plus offline Weather behavior on the supported network stack;
- locked-phone scheduled delivery, unlock retry, generic notification content, and absence of private
  speech while locked/away;
- snapshot latency and actual spoken duration on the oldest supported iPhone, including installed
  voices and accessibility speech-rate variants; and
- VoiceOver and largest Dynamic Type walkthroughs on the phone surfaces.

## Decisions and invariants

1. **One deterministic composition core.** `MyDayComposer` receives typed source snapshots and
   produces the same ordered `MyDaySnapshot` for phone, speech, Siri, and scheduled delivery.
2. **Authoritative sources only.** V1 uses EventKit calendar/reminders, Weather, MapKit routing, and
   OpenGlasses' own digest. It never claims access to arbitrary iPhone notifications or messages.
3. **No content database.** My Day is an ephemeral read model. Events and reminders remain in
   EventKit; digest items remain in their existing store. At most, content-free delivery state such
   as “morning briefing shown on 2026-08-29” is persisted.
4. **LLM wording is optional.** Selection, urgency, time math, leave-by, caps, and fallback copy are
   pure. Offline and power-reserve modes still produce the complete deterministic briefing.
5. **Actions return to the owner.** Complete reminder calls the reminder adapter; directions calls
   the navigation owner; event edits open or call EventKit. My Day never mutates a copied row.
6. **Permission denial is partial availability.** A denied calendar does not erase weather; the UI
   labels the unavailable section and offers the relevant Settings route.
7. **Quiet by default.** On-demand briefing ships first. Scheduled speech is opt-in, presence-aware,
   respects quiet hours, and never speaks private details while the wearer is away.
8. **Phone/audio first.** The phone is the configuration and review surface; audio is the eyes-free
   path. Existing digest HUD rendering may display the same bounded lines later, but no My Day phase
   depends on a display.
9. **Memory is not a prerequisite.** DX may later add one explicit “something you asked me to
   remember” preparation item through its access policy. My Day ships without reading private memory.

## Common read model

```swift
struct MyDaySnapshot: Equatable, Sendable {
    let generatedAt: Date
    let period: MyDayPeriod              // morning, daytime, evening
    let headline: String
    let items: [MyDayItem]               // bounded, deterministically ordered
    let sourceStates: [MyDaySourceState]
    let nextRefreshAt: Date?
}

struct MyDayItem: Identifiable, Equatable, Sendable {
    let id: MyDayItemID                  // source + source-owned stable ID
    let kind: MyDayKind                  // event, leaveBy, reminder, weather, update, preparation
    let title: String
    let detail: String?
    let dueAt: Date?
    let urgency: MyDayUrgency
    let source: MyDaySourceRef
    let actions: Set<MyDayAction>        // open, complete, directions, dismiss
}
```

Stable source identity prevents a calendar event and similarly named reminder from being silently
deduplicated. The snapshot contains bounded display/speech text, never raw EventKit notes, attendee
lists, full notification bodies, or hidden prompt payloads.

## Changing the calendar by voice (2026-12-31)

This plan owns the calendar tool, so its changes are recorded here. `calendar` could list and create; it now also
moves, changes, deletes and undoes. Built and tested headless with a fake store; a pass against real accounts,
one of them shared, is owed.

- **Finding the event** (`CalendarChangeRules`, pure): by id, or by words of its title with case and accents
  folded, from the start of today to 90 days ahead, narrowed by the day it is on now if given. No match says so;
  several are listed, five at most, and nothing is changed.
- **Repeating events.** EventKit gives every occurrence the same identifier, so the id handed out also holds the
  occurrence's start, and the store fetches that occurrence by date and matches both. A change is to that one
  unless `scope` is `future`, and the reply says which.
- **Moving** keeps the length, the time when only a day is given and the day when only a time is given. An
  all-day event takes a day only. Nothing is moved into the past.
- **Refused, with the reason:** a read-only calendar, and an event someone else organised.
- **Other people.** Changing or deleting an event that has guests asks first through the app's confirmation, and
  says the guests may be told. Deleting a repeating event and every later one asks too. **Always allow** is offered
  on each kind of question (changing, deleting, deleting later ones), as the owner's 2026-12-29 rule has it; it does
  not count on a turn that read outside text. The question is taken away after 50 seconds, inside the call's own
  60, so a late yes never changes anything.
- **Undo:** the last change made by voice, for 30 minutes, in memory only. An event changed since then is left
  alone. A deleted event comes back without its guests, and one deleted occurrence comes back on its own.
- **Clashes:** after creating or moving, one overlapping event is named, with how many more.

## Sources and ownership

| Source adapter | Authoritative owner | V1 contribution | Mutation |
|---|---|---|---|
| `CalendarDaySource` | EventKit events | Today + tomorrow preview; next timed commitment | Open/edit through Calendar owner; changes by voice through `CalendarTool` |
| `RemindersDaySource` | EventKit reminders | Overdue, due today, and up to two priority todos | Complete exact stable reminder ID |
| `WeatherDaySource` | Existing Weather service | Current conditions and only decision-relevant forecast | Read-only |
| `TravelTimeDaySource` | MapKit + current location | Route duration and leave-by for the next locatable event | Start directions |
| `DigestDaySource` | `NotificationDigestService` | At most two still-actionable first-party updates | Dismiss/acknowledge through digest |

`CalendarTool`, `AppleRemindersTool`, `ProactiveAlertService`, and My Day must share injected
EventKit-facing adapters rather than constructing competing stores and parsing the same records four
ways. Plan DV is corrected as part of that extraction: the model supplies an absolute ISO date;
completion by text asks on ambiguity; My Day completion uses the stable reminder ID directly.

## Deterministic priority policy

`MyDayComposer` chooses at most six primary items:

1. An in-progress or imminent commitment.
2. A leave-by warning when travel time plus configurable buffer reaches the threshold.
3. Overdue reminders, then reminders due before the next event.
4. A weather condition that changes a plan: precipitation, hazardous temperature, or high wind.
5. The next later commitment.
6. Up to two actionable first-party digest updates when capacity remains.

Ties use due time and then stable ID. Routine weather, news, and informational updates never displace
an imminent event or overdue task. News is an optional “More” section, off by default; it is not part
of the retention loop promised by My Day.

### Period behavior

- **Morning:** today overview, first commitment, first leave-by, overdue/today reminders, relevant
  weather.
- **Daytime:** what is next, whether to leave, and the most actionable outstanding task.
- **Evening:** unfinished due-today reminders, first commitment tomorrow, and one preparation cue.

## Phone and spoken experience

Add a **My Day** destination to the everyday home surface:

- A plain-language headline: “Two commitments; leave for the dentist at 2:20.”
- A short ordered list with source-owned actions.
- Visible partial-source states such as “Calendar access is off.”
- Pull to refresh and a timestamp; no silent stale snapshot.
- Settings for included sources, morning/evening schedule, speech, quiet hours, travel mode/buffer,
  home/work defaults, news opt-in, and reset of content-free delivery history.

The spoken form targets roughly 20–35 seconds and stops after the primary items. “Anything else?”
reads the optional section. A deterministic formatter is always available; optional rewriting must
preserve item count, source facts, times, and action labels or be rejected wholesale.

## Phases

### P0 — Contracts and source seams ✅

1. Add `MyDaySnapshot`, item/source/action types, `MyDayComposer`, deterministic spoken formatter,
   fake adapters, and exhaustive priority/cap/partial-availability tests.
2. Extract injected EventKit calendar and reminder read seams shared by tools, proactive alerts, and
   My Day. No unit test touches the real shared `EKEventStore`.
3. Reconcile Plan DV with shipped `AppleRemindersTool`: absolute-date input, past-date rejection,
   stable IDs, exact completion, ambiguity, and honest permission state.
4. Add `Config.myDayEnabled`, default off during construction. The flag hides surfaces/triggers and
   never deletes source data.

### P1 — On-demand My Day MVP ✅

1. Compose calendar, reminders, and weather into the phone view and spoken command.
2. Replace `DailyBriefingTool`'s independent text assembly with the shared snapshot/composer; keep a
   compatibility tool name so prompts, Siri exposure, and user phrases do not break.
3. Route the existing AgentScheduler morning task to My Day; it no longer asks an agent to discover
   and rank the day from a free-form prompt.
4. Ship deterministic empty, loading, denied, partial, offline, and stale states with VoiceOver and
   large Dynamic Type coverage.

### P2 — Travel time and leave-by ✅

1. Add MapKit travel-time estimation for the next event with a usable location, using current
   location or an explicit home/work origin and the configured transport mode.
2. Compute leave-by as event start minus route duration minus user buffer. Cache only route metadata
   briefly; invalidate on material location/time/route change.
3. Feed leave-by into `ProactiveAlertService` and the digest as one stable item so the same warning is
   not spoken, notified, and displayed three times.

### P3 — Evening preparation, digest, and controls ✅

1. Add evening/tomorrow composition and one deterministic preparation cue.
2. Add at most two still-actionable digest items; never mirror arbitrary notifications.
3. Add the complete phone settings surface and opt-in scheduled delivery with presence, quiet-hour,
   offline, and power gates.

### P4 — Release and learning 🟠 implementation/automation complete; device matrix pending

1. Automated seams cover permission denial/regrant, timezone and daylight-saving changes, all-day
   and overlapping events, no-location events, route failure, offline weather, and locked-phone
   policy. The corresponding physical-device matrix above remains required.
2. Snapshot latency and estimated speech duration are recorded in content-free buckets; the oldest
   supported phone measurement and actual voice timing remain required.
3. Local-only aggregate metrics track opt-in, briefings requested, actions taken, dismissals, and
   seven-day return without recording titles, locations, reminder text, notification bodies, or
   generated speech. ✅

## Rollout and exit criteria

Roll P1 out behind `myDayEnabled`; scheduled speech remains separately opt-in. A rollback hides My
Day and disables its triggers without changing Calendar, Reminders, Weather, Digest, or their data.

Complete when one shared deterministic snapshot powers phone, voice, Siri, and scheduled delivery;
calendar/reminder/weather partial failure is honest; the next commitment and leave-by agree across
surfaces; reminder completion targets a stable ID; no display hardware is required; and the full
unit, accessibility, Release, and oldest-device matrix is green.
