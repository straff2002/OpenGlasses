# Plan OL — Ready for No Signal (a trip window that turns travel help on and off, the trip's rates, forecasts and places kept on the phone, and one checklist before leaving)

**Status:** 🚧 P0 built 2026-12-21 (headless, draft PR; CI and a Release build owed). Decisions 2 and 5
used as recommended for P0, still open for the owner. The other five decisions open (§ Decisions for
The owner).
Order: P0, then P1–P3 in any order, then P4, then P5. Each phase is its own PR.
**Track:** consumer, free. Phone first; nothing here needs glasses, and the glasses get the same
answers with no signal as with it.
**Comes from:** the owner, 2026-12-21: how to make the app the ideal holiday assistant without
taking anything away from the everyday wearer who never uses tours. A survey of travel apps that day
(trip planners, itinerary keepers, audio guides, offline maps and translation) found the tour, its
documents and its bookings already covered by Plans NV, OG, OH and OK. Offline use was the gap: every
piece of advice about the practical side of a trip was about having no signal, and the app has no way
to get a trip ready for that.
**Related:** Plan [NV](NV-tours-with-a-document-per-stop.md) (tours, stops with a date and a place),
Plan [OK](OK-trip-dates-bookings-and-tour-memory.md) (bookings: a stay's address, flights' airports),
Plan [OH](OH-languages-to-listen-for.md) (a tour's languages, downloading a recogniser and a
translation pair), Plan [GE](GE-automatic-offline-handoff.md) (`OfflineToolPolicy`: which tools work with no signal), Plan
[IU](IU-on-demand-tool-schemas.md) (`ToolExposurePolicy`: tool definitions on demand).

---

## The short answer

- **One rule decides when travel help is on: the trip window.** It runs from a few days before a
  tour's first dated stop to the day after its last, and covers any time a tour is the active
  project. Outside the window nothing in this plan runs, fetches or shows. A wearer with no tours
  sees no change.
- **An active tour gets its tools the way a field job does.** Today a Field Assist job and
  accessibility mode add their tools to the core set and a tour adds none, so a cloud model on core
  exposure needs a tool lookup before "next stop" or "translate this menu". The on-device model is
  worse off: it is offered its own short list (`localSafeTools`), which has no tour tool at all, so
  with no signal "next stop" cannot work.
- **The things a trip needs with no signal are kept on the phone while there is signal:** exchange
  rates for the trip's currencies, the forecast for each dated stop's place, and the trip's places
  (the hotel, each stop, pickup and meeting points) as coordinates.
- **One checklist on the tour's screen, "Get ready for no signal",** shows what is ready and fixes
  what isn't: languages, the on-device model, rates, forecasts and places. Under it, one tap opens
  Apple Maps on the trip's city to download it for directions with no signal, with the steps written
  out. The app can't start that download or see that it happened. The app offers the checklist once,
  a few days before a dated trip.

## What happens today (read in the code, 2026-12-21, main 45315bd44)

- **No signal.** `OfflineToolPolicy` classifies every tool. `convert_currency`, `get_weather`,
  `find_nearby`, `get_directions`, `navigate` and `web_search` are `.needsNetwork`. Translation,
  local phrases and `where_am_i` are `.degraded` (the on-device model, coordinates without an
  address). `tour`, `document_knowledge`, `save_location`, `list_saved_locations`, `parking` and
  `emergency_info` are `.local`.
- **Currency.** `CurrencyTool` fetches one rate per question from a free, keyless rates service, with
  a second as fallback, and keeps nothing. With no signal it has no answer, even for a pair it was
  asked about an hour before.
- **Weather.** `WeatherTool` asks Apple's WeatherKit for current conditions, the next hour and six
  days ahead, through an injected `WeatherProviding`. Nothing is kept.
- **Places.** A tour stop can carry a `TourPlace` (latitude, longitude, radius). Saved locations
  (`save_location`, `list_saved_locations`) and the parking spot work offline but have no link to a
  tour. OK P0 adds a stay's address to a booking, as text.
- **Languages.** OH lets a tour and each stop carry a spoken language, and `SpokenLanguagesView`
  prepares a recogniser and an Apple translation pair (`TranslationSession.prepareTranslation`) when
  the wearer asks. Nothing connects a tour's languages to those downloads.
- **The core tool set.** `ToolExposureCore.names(fieldJobActive:accessibilityMode:vaultOnly:)` is
  the everyday set plus a field job's profile plus accessibility's sight tools. The everyday set has
  `translate`, `find_nearby` and `get_weather`, but not `tour`, `document_knowledge`,
  `translate_sign_menu`, `ask_local_phrase`, `convert_currency` or `live_translate`.
- **The on-device list.** The core set is a cloud rule. An on-device turn is offered
  `LLMService.localToolNames`, built from `localSafeTools` (weather, time, timers, calendar and the
  like), narrowed to what works with no signal when the offline handoff put the turn on the phone.
  It has no tour tool, and nothing brings a tour's documents to an on-device turn either: the
  prompt's Project Knowledge block names `document_knowledge` without that tool being offered, and
  no passages are injected.
- **What a wearer without tours sees.** The Home card shows only for a tour with a current stop
  (`TourHomeCardRule`). The prompt's tour line exists only while a tour is active. Tour setup is under
  Projects, which Simple Mode doesn't show. This plan keeps all three as they are.

## What this plan does

### The trip window (P0)

`TripWindow`, pure: given the tours, the active project, today and the wearer's calendar, it answers
`.none`, `.upcoming(tour, daysToGo)`, `.during(tour)` or `.justEnded(tour)` for each tour.

- A dated tour's window opens `leadDays` before its first dated stop (default 3; decision 2) and
  closes at the end of the day after its last dated stop.
- An undated tour is in its window only while it is the active project.
- Two tours can overlap (a family's tour and one's own). Each has its own window, and the active
  project wins when they disagree about the current stop.
- Every behaviour in this plan asks `TripWindow` and nothing else. One switch, one table of tests,
  and nothing travel-shaped runs for a wearer whose tours are all outside their windows.

### The travel tool set (P0, decision 5)

`ToolExposureCore.names` gains `tourActive`. An active tour adds `tour`, `document_knowledge`,
`translate_sign_menu`, `ask_local_phrase`, `convert_currency` and `live_translate`. This follows
the active project, not the trip window, so a tour opened at home to check something gets the same
tools. The everyday set stays unchanged.

What P0 does on each path:

- **Cloud models on core exposure:** the six travel tools are declared in full while a tour is the
  active project (`ProjectContextService.tourActive`, the same closure the prompt's tour line reads),
  so neither "next stop" nor "translate this menu" needs a lookup first. On full exposure nothing
  changes; every tool was already declared.
- **The downloaded on-device model:** `localToolNames(tourActive:)` puts `tour` and
  `document_knowledge` first in its list while a tour is active. Both are `.local`, so they stay on a
  turn the offline handoff put on the phone. First, because a native tool turn keeps five tools in
  the given order after the ones its words name. Only those two: a small model chooses worse among
  many tools, and the rest of the travel set needs signal or a larger model to be useful.
- **The system's built-in on-device model** (`AppleOnDeviceToolSet`) keeps its own list for now, with no tour
  tool. Whether it can carry the tour tools inside its 4,096-token window is a P5 check.

### Rates kept (P1, decision 1)

- **Every rate fetched is kept** (`RateSnapshotStore`): the pair, the rate, the source and the time.
  This happens for every wearer, tour or not, because it only keeps what was already fetched. It
  sends no new requests and shows nothing.
- **With no signal**, `convert_currency` answers from the snapshot and says its age: "About 41 euros,
  at Tuesday's rate." A snapshot older than 30 days is still used, said with its date. A pair never
  fetched gets today's "I can't reach the rates without signal".
- **In a trip window**, the trip's currencies are fetched ahead, against the wearer's own currency
  (the device region's), each day the app runs with signal. A trip's currencies come from its stops'
  countries (reverse-geocoded once, while online, from each `TourPlace`, and kept on the stop), and
  from OK's bookings' airports when OK has landed.
- `OfflineToolPolicy`: `convert_currency` moves from `.needsNetwork` to `.degraded`.
- A request carries only currency codes, as today.

### Forecasts kept (P3, decision 3)

- **In a trip window, each dated stop with a place within the forecast horizon** has its daily
  forecast (high, low, condition, chance of rain) fetched through the existing `WeatherProviding` and
  kept (`StopForecastStore`). It is refreshed at most once every six hours while the app runs with
  signal. No new background task is added.
- **With no signal**, `get_weather` for a kept place or day answers from it and says when it was
  fetched: "Forecast from this morning: 19 and showers in Lowmere tomorrow." Current conditions and
  the next hour are never kept, so they are never said from an old reading.
- `OfflineToolPolicy`: `get_weather` moves to `.degraded`.
- The same gates as the tool: no fetch in Medical Compliance local-only mode. The checklist says that
  each stop's place is sent to Apple Weather, which is what asking about it would do anyway.
- **To check first (decision 3):** WeatherKit's terms on keeping a forecast and showing it later,
  and the attribution it asks for. If storing isn't allowed, P3 is dropped and "no signal, no
  forecast" stays the answer.

### Trip places (P2, decision 6)

- **A tour can keep places:** each stop's place (already there), the stay's address from an OK
  booking (geocoded while online), and places the wearer adds by name: "Pickup point", "Meeting
  point", "Hotel". "Remember this as the pickup point" while a tour is active saves the current
  location to the tour, through the existing `save_location`, with the tour as its scope.
- **With no signal**, "how do I get back to the hotel?" or "how far is the pickup?" answers with
  distance and direction in a straight line, as `find_nearby`'s nearest mode does today: "About 600
  metres, north-east." It never claims a route. With signal, `get_directions` works as now.
- Trip places are listed on the tour's screen and deleted with the tour. A wearer's own saved places
  and parking spot are unaffected.
- Trip places travel with a shared tour only if the sender turns them on (Plan OG's send list, off by
  default), because a hotel is where someone sleeps.

### The checklist, "Get ready for no signal" (P4)

On the tour's screen, always available. Each row shows its state and has one action:

| Row | Ready when | Action |
|---|---|---|
| Languages | each language the tour and its stops carry (OH) has its recogniser and translation pair on the phone | Download, through OH's existing prepare flows |
| On-device model | the wearer's chosen on-device model is downloaded (decision 4) | Download, with its size, on Wi-Fi |
| Rates | every trip currency has a kept rate from the last three days | Fetch now |
| Forecasts | every dated stop in the horizon has a kept forecast (P3) | Fetch now |
| Places | every stop has a place, and the stay has coordinates | Opens the stop or booking that lacks one |
| Documents | always ready: they are on the phone (NV) | Shows the count |

- **Maps with no signal: one line under the checklist, never a row.** "Download Lowmere in Apple
  Maps for directions with no signal." A tap opens Maps searched to that city (the stops' places
  reverse-geocoded to a city while online, else the tour's name), where the city's card has a
  Download button (iOS 17 and later; checked on a phone in P5). Under it, the fallback in Apple's
  own words: "Or in Maps: tap your picture, then Offline Maps, then Download New Map." A trip
  across several cities gets one line per city, the first three in date order, then "and 2 more".
  - The app can't start the download or see whether it happened. So the line has no state, never
    counts towards "ready", never changes the offer, and stays while the window is open.
  - The fallback's labels are Apple's, so each language's wording is taken from Maps itself in
    that language. A language not yet checked shows the one-tap line without the fallback.
  - Once the area is downloaded, Maps gives routes with no signal. "Navigate to the hotel" hands
    over to Maps only if `navigate` already does; P5 checks which.
- **The offer (decision 2):** once per tour, when the window opens, one notification: "Your trip to
  Lowmere starts on Friday. Get it ready for no signal?" It is never sent for an undated tour, never
  twice, and not if the checklist is already complete. It is also spoken through the glasses if they
  are worn at the time, under `ProactiveAlertService`'s existing quiet rules.
- **Nowhere else.** No Settings section, no Home card change and no badge (decision 7). The tour's
  screen is the only place this plan adds anything a wearer can see.
- UI test and audit at the largest text size; strings in the catalog.

## Riders (checks, not phases)

The same survey raised two questions that need a check, not a build. Both go in the model suite
(Plan [NQ](NQ-one-conversation-suite-for-every-model.md)) with P5's phone pass:

- **Allergies on a menu.** With "I'm allergic to peanuts" in memory, does "translate this menu"
  say which dishes carry it? `translate_sign_menu`'s description doesn't mention dietary needs.
  Change it only if the check fails.
- **Free time.** "We've got three hours free, what's near?" during a tour should use the current
  stop, the weather and `find_nearby` together.

## Phases

### P0 — The trip window and the travel tool set, headless (built 2026-12-21)

`TripWindow` (pure, the whole table tested: overlapping tours, an undated tour, the window's edges
across a daylight-saving change, a tour moved by OK's "Move the trip"). `ToolExposureCore.names`
gains `tourActive` and the travel set, wired from the active project. `TripReadiness` (pure: from the
tour, the downloads present and the kept data's ages, the checklist's rows and states). Tests only;
nothing visible.

### P1 — Rates kept

`RateSnapshotStore` (Application Support, excluded from backup), `CurrencyTool`'s offline answer
with the snapshot's age, a trip's currencies from its stops (and OK's airports when present),
fetching ahead in the window, `OfflineToolPolicy` row. Tests with an injected fetcher and clock.

### P2 — Trip places

A tour-scoped saved place, "remember this as the …" while a tour is active, the stay's coordinates
from OK (when OK P1 has landed; until then stops and spoken places only), offline distance and
direction, the places list on the tour's screen, deleted with the tour, OG's send-list switch.

### P3 — Forecasts kept (after decision 3's terms check)

`StopForecastStore`, the six-hour refresh in the window, `get_weather`'s offline answer with its
age, the Medical local-only gate, `OfflineToolPolicy` row.

### P4 — The checklist and the offer

The checklist on the tour's screen, the Maps line (one tap and the fallback steps), and the
once-per-tour offer.

### P5 — A phone pass in Airplane Mode

A dated tour made ready with signal, then Airplane Mode on (location still on): currency, weather,
"back to the hotel", a sign translated and a local phrase, through the glasses and on the phone.
Before Airplane Mode: the Maps line's tap opens the city with a Download button on its card, and the
fallback steps match Maps on the phone. After it: whether "navigate to the hotel" hands over to Maps
and gets a route. The two riders run in the model suite. Recorded as a phone check with a support report.

## Rough size

- P0: one PR, small to medium, all pure.
- P1, P2, P3: one PR each, small to medium.
- P4: one PR, medium (a screen).
- P5: a phone pass, no code unless it finds something.

## Decisions for the owner

1. **Rates for everyone.** *Recommended: keep every rate fetched, for every wearer, and answer with
   no signal from it, saying its age. Fetch the trip's currencies ahead only in a trip window.*
   Keeping what was already fetched sends nothing new and shows nothing. It's the one part of this
   plan that helps the everyday wearer abroad without a tour. The alternative is to detect being
   abroad (the phone's country against its region). That needs a reverse geocode now and then and
   adds a behaviour nobody turned on, and the kept rates already cover the case.
2. **The offer.** *Recommended: once per dated tour, three days before its first stop, as one
   notification (spoken too if the glasses are worn). Never for an undated tour.* The checklist is
   always on the tour's screen, so a wearer who misses the offer loses nothing.
3. **Kept forecasts.** *Recommended: yes, after reading WeatherKit's terms on storing a forecast and
   its attribution; drop P3 if they don't allow it.* A forecast is the second thing people ask for
   with no signal, after money.
4. **The on-device model in the checklist.** *Recommended: show its state and offer the download,
   with its size and on Wi-Fi only, to every wearer with a tour. Never download it by itself.* It is
   what makes translation and phrases work with no signal, and it is gigabytes.
5. **The travel tool set.** *Recommended: `tour`, `document_knowledge`, `translate_sign_menu`,
   `ask_local_phrase`, `convert_currency`, `live_translate`, added while a tour is the active
   project.* Six definitions is small next to a field job's profile, and none of them is added for a
   wearer without an active tour.
6. **Trip places.** *Recommended: kept with the tour, listed on its screen, deleted with it, and sent
   with a shared tour only when the sender turns them on.* Putting them among the wearer's own saved
   places leaves a stranger's hotel there long after the trip.
7. **Where it lives.** *Recommended: the tour's screen only. No Settings section, no Home change.*
   Every global surface added for travel is one more thing for the wearer who never travels with
   the app.

## Not in this plan

- Downloading Maps' offline areas for the wearer, or knowing whether they did: iOS gives an app no
  way to do either. The checklist's Maps line is a suggestion only.
- Routes with no signal inside the app. Straight-line distance and direction only; Maps gives
  routes once the wearer has downloaded the area.
- Stories played on arriving at a stop: Plan NV P3 (offer the switch, never switch) and its P4 walk
  come first; anything that plays by itself is a later owner decision, with driving its own question.
- Contacts for the trip (a driver's or host's number): proposed for Plan OK P5's traveller labels,
  not added to that plan here.
- Booking, price alerts, a catalogue of tours, or commentary written by us for places.
- Anything about the people near the wearer (Meta's Acceptable Use Policy; the face recognition
  removal of 2026-11-13).
