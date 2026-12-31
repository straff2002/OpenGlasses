# Plan OK — Trip Dates, Bookings and Tour Memory (date a whole trip at once, read flights and stays from what the wearer adds, remind them in time, and keep what they say for the trip with the trip)

**Status:** 🚧 P0 merged 2026-12-21 (PR 1498, f49f72c3d): `TourBooking` on `TourPlan` (not sent with a tour yet), "Trip starts on" and "Move the trip" as pure edits, the Wallet pass, email markup and plain-text readers, a bundled public-domain airport table (4,080 airports, 21 without a zone rather than a guessed one) and `BookingPlacement`. P1 merged 2026-12-22 (PR 1504, f47471588): "Trip starts on" and "Move the trip" on the tour's screen, a Bookings section (found in the tour's documents, added from a boarding pass, a booking email or a page, or typed in; every one reviewed before it is kept), a booking's screen with the system's flight card on its number, passes and emails opened from Wallet, Mail, Files and the share sheet onto a chosen tour, and today's or the next booking in the prompt line (never a reference or a seat), with a flight's status searched on the web when the wearer asks. Not in P1: the airline's status page (decision 1, option 3) needs a checked table of airlines' pages; catalog sync for its strings. Its UI test passed locally at the largest text size 2026-12-22. P2 merged 2026-12-22 (PR 1512, bd4662b2a): check-in, airport and stay reminders as notifications, spoken through glasses being worn or a headset, their times in "Trip reminders…" on the tour, leave-by for a tour's flight, and Add to Calendar for one booking or all of them (§ Reminders and the calendar, As built). Owed from P2: a phone check (a real notification, its tap, a real calendar) and catalog sync for its strings. P3 merged 2026-12-22 (PR 1514, 5737b08b8): what is said on a trip kept with the tour, and asked about once when it is over (see *As built* under Tour memory); a real trip on the glasses and catalog sync owed. P4 merged 2026-12-23 (PR 1519, d045f33c8): the wearer's model asked about one document no reader found a booking in, after saying what is sent, with every value checked against the document's words (see *As built* under Bookings); a real confirmation with a real model, its on-screen test's first run and catalog sync owed. A tour with bookings and no documents, or no stops, says its bookings in the prompt since the fix after P4 (P1 said them only beside documents). P5 built 2026-12-23: a booking says who it is for, goes with the tour on its own switch without its reference or seat, and is updated when the tour comes again (see *As built* under Several travellers); a two-phone check and catalog sync owed, and no local app build. All seven decisions taken by the owner 2026-12-21, as recommended (§ Decisions for the owner).
Order: P0, P1, P2, then P3; P4 and P5 after, each its own PR.
**Track:** consumer, free. Phone first; nothing here needs glasses, and the glasses get spoken
reminders and answers as they do today.
**Comes from:** the owner, 2026-12-21, after importing a trip (Plan NZ): can the dates be set at any
time, and when flight information and the like are added, can the app use it to coordinate the trip
and remember things for that tour?
**Related:** Plan [NV](NV-tours-with-a-document-per-stop.md) (tours: stops, a date each, documents),
Plan [NZ](NZ-bring-what-your-old-assistant-knows.md) (tours made from an old conversation, undated),
Plan [OG](OG-sharing-a-tour.md) (sending a tour to a family, and sending it again), Plan
[NX](NX-ask-about-any-day.md) (dated questions), Plan [LN](LN-memory-manners.md) (the memory write
gate), My Day (`MyDayService`, `TravelTimeDaySource`, `EventKitDayStore`) and
`ProactiveAlertService`.

---

## The short answer

- **Dates can be set at any time today, one stop at a time.** A trip from an old conversation
  arrives as "Day 0 … Day 5" with no dates, so six stops are dated by hand. P1 adds "Trip starts on"
  (every day dated in order) and "Move the trip" (every date shifted together).
- **A flight confirmation added to a tour today is a document to search.** "What time's my flight?"
  is answered from its text when the tour is active. Nothing reads the booking: no flight on the
  right day, no reminder, nothing in the calendar. P0–P2 read bookings from what the wearer adds,
  put them on the trip's days, and remind them in time.
- **The app can keep memory for one persona, and a tour is one,** but nothing a wearer says during a
  trip goes there. P3 keeps "our room is 412" with the tour and asks what to do with it when the
  trip is over.
- **A family sharing a tour** (Plan OG) gets its bookings with it in P5, the sender choosing what
  travels.

## What happens today (read in the code, 2026-12-21, main 0b8ac3c26)

- **Dates.** A stop's sheet has "Planned for a day" and a date picker (`TourStopSheet`,
  `TourPlan.setDate`). Each morning the tour moves to the stop planned for today unless the wearer
  moved it by hand that day (`TourPlan.handMovedOn`). There is no tour-wide date. A signed tour
  (`TourLock`) cannot be edited, by design.
- **Documents.** A tour's documents are the project's (`DocumentStore`, namespace = the project).
  A question searches the whole project, the current stop's passages first (`TourScope.rank`). The
  prompt carries one line: the tour, its current stop, and the plan's age when it came from an old
  conversation (`TourScope.promptLine`). Documents come in as PDF, plain text, CSV or pasted text,
  from the tour, the share extension (`OpenGlassesShareExtension`) or the Files picker.
- **Memory.** `SemanticMemoryStore` keeps facts in a namespace: `global` or a persona's id. A tour
  is a persona (Plan AN), so per-tour facts have a home, and nothing writes there for a tour.
- **Reminders and calendar.** `ProactiveAlertService` speaks 10 minutes and 1 minute before a
  calendar event. My Day has a leave-by row (`TravelTimeDaySource`) for events with a place.
  `EventKitDayStore` can save a calendar event and a reminder. None of it knows about a tour.
- **Bookings.** Nothing in the app reads a booking. There is no Wallet pass reading and no airport
  table. Email is not read (the owner's decision on email routes, 2026-10-31, stands): a booking
  email reaches the app only when the wearer shares or pastes it.

## What this plan does

### Trip dates (P1)

- **Trip starts on.** One date on the tour's screen. Stops whose titles carry a day marker
  (`ExportSurvey.Heading`: "Day 0", "Day 3", "Night 2") are dated by their number, the lowest number
  on the start date ("Day 0" is the arrival day when there is one). Stops without one are dated in
  order after the stop before them. The wearer sees the dates before they are applied, and a stop
  they dated by hand is listed and kept unless they tick it.
- **Move the trip.** Every dated stop moves by the same number of days. Bookings do not move with
  it (a flight's date is the airline's), and the review says which bookings no longer fall on a
  stop's day.
- **From a booking.** When the first booking read (P0) is a flight landing on a day and the tour is
  undated, the review offers to start the trip that day.
- `TourPlan.setDate` stays the only writer of a stop's date; the new edits are pure functions on
  `TourPlan` (`dated(startingOn:calendar:)`, `shifted(byDays:)`), tested without a screen.

### Bookings (P0 core, P1 screen)

A booking is a small record on the tour (`TourBooking`, kept in `TourPlan.bookings`), never a
memory fact:

| Kind | What is kept |
|---|---|
| Flight | airline and flight number, departure and arrival airport (code), local times with each airport's time zone, terminal and seat when given, booking reference |
| Stay | name, address, check-in and check-out day and time when given, booking reference |
| Ground transport | operator, from, to, local time (trains, ferries, car hire pick-up and return) |
| Ticket | what, where, local time (a tour, a show, a museum slot) |

Each booking points at the document it was read from, so "show me the booking" opens it, and sits on
the stop whose day it falls on (by local date at its departure or check-in place).

**Where bookings come from, deterministic first** (P0, pure, no model, nothing sent):
1. **A Wallet pass** (`.pkpass`, shared to the app or opened from Files): a zip whose `pass.json`
   has typed fields. A boarding pass gives the flight, airports, times, gate, seat and boarding
   group. Read with the existing `ZipArchiveReader`; the pass is not added to Wallet by us.
2. **Structured data in a booking email.** Airline, hotel and travel emails often carry a
   machine-readable reservation (schema.org `FlightReservation`, `LodgingReservation`,
   `TrainReservation`, `EventReservation`) in their HTML. A shared `.eml` or HTML file, or an email
   pasted with its source, is read for it.
3. **Plain text and PDFs** (the document text the tour already has): `NSDataDetector`'s transit
   information (airline + flight number) and dates, airport codes checked against a bundled airport
   table, and times next to them. A flight is kept only when its number, both airports and a
   departure date are all found; anything less is not guessed.
4. **The model** (P4, decision 2): for a document the first three read nothing from, "Work it out
   with <provider>" once, after a disclosure, as Plan NZ P3 does. Only values whose words are in the
   text sent are kept.

Every booking found is shown for review before it is kept: what was read, from which document, and
on which day it lands. Bookings can also be typed in by hand. A booking whose time zone is not known
(an airport not in the table, a stay with no address) is kept with its local time and no zone, and
said that way.

#### As built (P4)

- **Where it is.** The review of what was read lists the documents nothing was read from, for the
  tour's own documents and for an email or page added to it. Each opens a screen that says the
  provider and how many characters are sent, with one button. A file opened from Mail or Files that
  no reader could read now goes on to the review too, when a model may be asked. A Wallet pass is
  never offered: it has no text.
- **What is sent** is the document's text, up to 40,000 characters (8,000 for a model on the phone),
  wrapped as untrusted data, in one call with no tools. A longer document is cut there and the screen
  says so.
- **What is kept** of the answer (`BookingModelReader`): a name, an address, a reference, a seat or a
  flight number only when the document writes it, in whole words; an airport by its code, its own
  name or its city; a date or a time given twice, as a value and as the document's words, and only
  when those words write that value. A weekday that doesn't fit the date refuses it. A flight still
  needs its number, both airports and a day.
- **Left open, so not ticked.** "05/12/2026" can be two days; "14 January" has no year (taken only as
  the first after a whole date the document writes, or the one near today when its weekday fits); a
  city can have several airports. Such a booking is in the review unticked, with "Check the date" or
  "Check the airport".
- **Not told apart.** The check proves the words are in the document, not that they belong together:
  a model could put one booking's time on another. The review is where that is caught.
- **Refused** in Medical Compliance mode, with no model, and at the spend cap, with the reason in
  place of the list. If the provider changed after the screen named it, nothing is sent.
- **The bookings' footer** no longer says they stay on the phone, which was not so: today's or the next
  booking has gone with the wearer's questions since P1, without its reference or seat. It says that.

**The airport table** (decision 7): IATA code, name, city, country and time zone for airports with
scheduled service, bundled (a few hundred kilobytes), public domain. It gives a flight's times
their zones, says "domestic" or "international" for the airport-arrival reminder, and lets "my
flight to Lowmere" find the booking.

**In answers and the prompt.** The tour's prompt line gains today's bookings, without references or
seats: "Today: flight NZ 123, 14:05 from AKL (terminal I), lands 16:20 local." A booking's reference,
seat and traveller label are said only when the wearer asks about that booking (decision 6).
"What's next?" names the next booking with the next stop.

### Reminders and the calendar (P2)

- **Check-in.** A reminder before a flight's departure, at the time the wearer sets (default 24 h,
  decision 4). Said as a reminder ("Check in for NZ 123, leaving tomorrow at 14:05"), never as a rule
  about the airline.
- **Leave for the airport.** A flight is a timed event at its departure airport, so My Day's leave-by
  works on it as on any event, aiming to arrive before departure by the wearer's margin (defaults
  2 h international, 1 h domestic, from the airport table; decision 4).
- **Stays.** A morning line on check-in and check-out days ("Check out of the Harbour Hotel by 10").
- **Where they come from:** local notifications on the phone, spoken through the glasses by
  `ProactiveAlertService` when they are worn. Nothing leaves the phone.
- **Add to Calendar.** One button per booking, or for all of a tour's bookings: events in the
  wearer's calendar, asking for calendar access at that tap, never before. Off unless pressed
  (decision 3). An event added carries the tour's name and the booking's times, and is updated when
  the booking is changed in the tour.

**As built (P2, 2026-12-22).** What the rules above left open:

- **Nights.** A flight reminder due between 22:00 and 07:00, on the clock where the flight leaves, is
  moved: check-in to 07:00, or to 20:00 the evening before when 07:00 would leave under 3 h; the
  airport reminder to 20:00 the evening before.
- **The airport reminder** comes 2 h before the time to be there. An airport missing from the table
  counts as international, the longer margin.
- **Connections.** A flight leaving the airport the last one landed at, within 8 h, gets no airport
  reminder, and no check-in of its own when both are on one booking reference.
- **Clocks.** A flight's time is on its own airport's clock wherever the phone is, and "24 h before"
  is 24 real hours across a clock change. A time whose zone isn't known follows the phone's clock.
- **A flight with a day and no time** gets one check-in line, the morning before.
- **Permission** to notify is asked for when the first booking is kept, not at launch. The next 20
  reminders wait on the phone at once, and are made again when a booking, a setting or the time zone
  changes.
- **Spoken** only through glasses being worn or a headset, never from the phone's own speaker; the
  notification is there either way.
- **Leave-by** for a tour's flight needs My Day on, and no calendar access. A flight also added to the
  calendar is worked on once.
- **Calendar events** never have the booking reference or a seat, as a calendar may be shared. Stays
  and car hire are all-day events. An event the wearer deleted is not put back, and deleting a
  booking asks whether its event goes too.

### Tour memory (P3)

- **Where a fact goes.** While a tour is the active project, `remember` gains a scope: the trip, or
  everything. A fact about the trip ("our room is 412", "the car is on level 3, bay 40", "meet at the
  fountain at 6") goes to the tour's namespace; a fact about the wearer (an allergy, how they like
  answers) stays global. The wearer can say which ("remember for the trip"); without it, the
  assistant chooses, and says where it kept it (decision 5).
- **Same gate.** Every tour fact goes through `MemoryWriteGate` like any other, with its own
  `MemoryOrigin` of `.spoken` and the tour as its namespace.
- **Seen and removed.** The Memory screen lists a tour's facts under the tour, and the tour's screen
  shows them too. Deleting the tour deletes its facts.
- **When the trip is over.** The day after the last stop's date, one notice: keep the trip's facts
  with the tour, or forget them. Nothing is forgotten without that answer (decision 5).

#### As built (P3)

- **Which one.** During a trip the assistant writes `[REMEMBER]` for the trip and `[REMEMBER_GLOBAL]`
  for everything, and every prompt that teaches the tags says so while a tour is in use. Four things
  come before the tag (`TripMemoryScope`): what the wearer said ("for the trip", "not just for this
  trip"); the wearer's own health, always kept for everything, so an allergy is never let go with a
  trip; a fact already kept for everything, which is corrected where it is; and an add-on's or an
  import's fact, which is never the trip's. "Forget that" reaches whichever place has it.
- **Saying where.** The app adds the line ("That's kept for this trip."), from where the fact went,
  when the wearer asked for it to be kept and did not say which. A fact picked up in passing is kept
  without a line, as before.
- **On this phone only.** A trip's fact is not sent to a connected gateway. The gateway hands its
  memory back in every conversation and can't be made to let one fact go, so neither "only for the
  trip" nor "forget" would hold.
- **Origin** is `.toldMe` or `.inferred`, as for any fact; there is no `.spoken`.
- **A trip with nothing kept** still puts a line in the memory block, because the tags are taught
  there and the first thing worth keeping is said before anything has been.
- **The end** is the day after the last dated stop, or after a booking that ends later, so the flight
  home is still the trip. The question is an alert as the app comes to the front, raised once.
  "Decide later" leaves it on the tour's screen. Moving the trip to later dates asks again at the new
  end. A trip with nothing kept is never asked about.
- **Removing a tour** now takes its facts too; before this they stayed behind with no tour to show
  them under. The removal dialogs say so.
- **Fixed on the way:** `[FORGET: room] [REMEMBER: room = 415]`, how the prompt asks for a
  correction, saved the new value and then deleted it. Forgets now run first, on a trip or not.

### Several travellers (P5, with Plan OG)

- **A booking may name who it is for**, as a label the wearer types ("Mum", "Kids"). Passenger names
  read from a booking are not kept as labels (decision 6): they are other people's details, and a
  label is enough to answer "when does Mum land?".
- **Sent with the tour.** OG's send list already asks before booking references and passport details
  travel. Bookings join that list, each with its own switch; references start off.
- **Sent again.** When OG P2 updates a copy already received, its bookings update too, and a changed
  time is said once ("Mum's flight now lands at 16:50").

#### As built (P5)

- **Who it is for** is typed on the booking's screen and shown on its row, its reminders and its
  calendar event. No reader sets it, and no passenger name is kept. People on the same flight share
  one reminder. The same flight for two people is two bookings: a second boarding pass with another
  seat is kept once the first has a name on it.
- **The prompt line** names the person beside the booking, and adds the next booking of up to four
  other named people and any flight landing today, so "when does Mum land?" has an answer. That
  puts the label in the prompt, which decision 6 left to when it is asked about: without it the
  model could not tell whose flight it is. The line asks for it to be said only then, or to tell two
  people's bookings apart. References and seats stay out.
- **In the file** a booking has its own fields (`TourFile.Booking`), and there is none for a seat, a
  gate, a boarding group or a calendar event. A tour with bookings is file version 3, which an
  earlier build refuses as newer; one without keeps the version it had. Each booking has a switch on
  the send screen, on to start with, and its reference a second one, off to start with. The screen
  says that a document sent beside it can still have the reference in its text.
- **A booking with no name** counts as the receiver's own on their phone, which is right for a family
  on one flight. The send screen says so.
- **Coming in,** every field is checked and a file that breaks a rule is refused whole. A label or a
  name that reads as an instruction is replaced, as a stop's title is.
- **Sent again,** `TourBookingMerge` follows Plan OG P2's rules, with one difference: a booking
  changed on both phones keeps mine and lists what theirs says, since two copies of one flight would
  both be reminded of. A phone's own seat, gate, boarding group, reference and calendar event stay.
  An event in the calendar moves or goes with its booking. The same booking typed on two phones
  becomes one. What is remembered of a version is a digest, never a reference.
- **A changed time** is said once, in the update's review ("ZQ 481 now lands Tue 12 May, 16:50."),
  which the receiver reads before pressing Update. It is not also spoken.
- A project file still carries no bookings.

**Tests:** the file round trip, each switch, what is refused, each merge case, labels, reminders and
the prompt line. The merge, file and wording tests also ran on a Mac outside the app. **Phone check:**
two phones, a flight sent, changed and sent again, with its calendar event.

## Live flight status (decision 1)

Looked at 2026-12-21 (providers' pages and third-party comparisons; every term to be read in full
before a choice). The owner's preference: a free service the wearer needn't sign up for, since each
phone makes its own lookups from its own connection.

- **No free service without a key gives flight status.** Schedules, delays, gates and terminals
  come from airlines and airports, and every service found that sells them needs a key, and a
  sign-up for it. Their free plans are small (about 20 to 1,000 lookups a month, or a small monthly
  credit) and for personal or non-commercial use, so the app cannot ship with one built in.
- **Free feeds without a key give where aircraft are, not their status.** Open feeds of aircraft
  positions answer "is it in the air, and where", from which "it has landed" can be inferred, but
  carry no schedule, delay or gate. Some are withdrawing keyless access, and each one's terms for
  use inside an app have to be read first.

So, in order:

1. **As booked** (P1). Times are said as booked, with "check your airline for changes" in reminders.
2. **iOS's own flight card** (P1, recommended). A flight number shown with the system's data
   detection (`UIDataDetectorTypes.flightNumber`) opens Apple's flight card when tapped: times,
   delay, terminal, gate and a map, from Apple, free, with no key and no account, on the wearer's own
   phone. It is on the screen only, not spoken. Checked on a phone before it is relied on: the card's
   presence depends on the iOS version and region.
3. **The airline's own status page** (P1). "Check this flight" opens the airline's flight status page
   in the browser, the wearer's own visit.
4. **"Has it landed?" by voice from an open position feed** (later, if decision 1 wants it): no key,
   from the phone, for the day's flights only; says "in the air, about 40 minutes from Lowmere" or
   "landed", never a delay or a gate. Only from a feed whose terms allow use in an app.
5. **The wearer's own key** for a personal-use status plan they sign up for themselves, like the web
   search key, if voice answers about delays and gates are wanted before 6.
6. **A paid plan through our own server**, for everyone: needs hosting, deferred by the owner while
   the app is TestFlight only (2026-12-19).

**Asked by voice, searched on the web** (P1, added 2026-12-21 by the owner). The assistant already
has `web_search`: the wearer's own Perplexity, Tavily or Brave key, else the free keyless tier. With
today's or the next flight in the prompt line, "is my flight on time?" names the flight, and the
line tells the assistant to search its number for today, say which source said so, and say when
today's flight can't be confirmed. Only when asked, never in the background, so it serves answers
and not P2's reminders. The free tier often finds the airline's general page or another day's flight,
so "couldn't confirm" is a common answer there; a Perplexity key does better.

## Imported text is data

Booking text, Wallet passes and email HTML are data, never instructions: read by the parsers into
typed fields, shown for review, and wrapped by `PromptInjectionPolicy` when passed to a model (P4).
A pass or an email that carries an instruction in a field is kept as that field's text and nothing
else.

## Phases

### P0 — Bookings and dates, headless (no UI, no model)

`TourBooking` and `TourPlan.bookings` (Codable, older tours decode with none);
`TourPlan.dated(startingOn:)` and `shifted(byDays:)`; `WalletPassReader`, `BookingMarkupReader`
(schema.org reservations in HTML), `BookingTextReader` (flights from text: transit information,
airport codes, dates and times); the bundled `AirportTable`; a pure `BookingPlacement` (which stop a
booking falls on, by local date). Tests with invented passes, emails and confirmations only:
overnight flights, a date line crossed, an airport not in the table, a pass with a field that reads
like an instruction, a confirmation in another language's date format.

### P1 — The screens

The tour's screen gains "Trip starts on", "Move the trip" and a Bookings section: add from a
document already in the tour, from a Wallet pass or a shared email, or by hand; the review of what
was found; each booking on its day. The share extension and Files accept `.pkpass` and `.eml` for a
tour. The prompt line's bookings. UI test and audit at the largest text size; strings in the catalog.

### P2 — Reminders and the calendar

Notifications and spoken reminders for check-in, leave-by and stays; settings for the margins; Add to
Calendar. Tests on the pure timing (`BookingReminderSchedule`) across zones and daylight-saving
changes.

### P3 — Tour memory

The `remember` scope, the tour's namespace, the Memory screen's grouping, the end-of-trip notice.

### P4 — The model for bookings structure cannot read (optional, decision 2)

One disclosed call per document, quoted-value check, never in Medical Compliance mode or at the
spend cap.

### P5 — Several travellers and sending (with Plan OG P2)

Traveller labels, bookings in the tour file with their switches, changes said once on update.

## Rough size

- P0: one PR, medium to large: three readers, a table and the placement, all pure.
- P1: one PR, medium.
- P2: one PR, medium; the timing is the part to test closely.
- P3: one PR, small to medium.
- P4, P5: one PR each, small to medium.

## Decisions for the owner

All seven taken 2026-12-21, each as recommended.

1. **Live flight status.** **Taken 2026-12-21: as recommended.** *Recommended: options 1–3 of § Live flight status in P1 (as booked; iOS's
   own flight card on the screen, free and keyless; the airline's status page), and decide on 4
   (landed or not, by voice, from an open position feed) after P2.* No free service without a key
   gives delays or gates, and a key built into a paid app would break the free plans' terms.
2. **The model for bookings the parsers cannot read (P4).** **Taken 2026-12-21: as recommended.** *Recommended: yes, after P1, one
   disclosed call per document, as NZ P3 does.* Without it, a confirmation in an unusual layout
   needs typing in by hand.
3. **Calendar.** **Taken 2026-12-21: as recommended.** *Recommended: only when the wearer presses Add to Calendar.* Adding every booking
   by itself fills a calendar the wearer may share with work.
4. **Reminder defaults.** **Taken 2026-12-21: as recommended.** *Recommended: check-in 24 h before departure; at the airport 2 h before an
   international flight and 1 h before a domestic one; all three changeable.* They are reminders,
   not rules, and say so.
5. **Tour memory.** **Taken 2026-12-21: as recommended.** *Recommended: the assistant chooses the trip or everything and says which; the
   wearer can say "for the trip"; after the trip, one notice to keep or forget, nothing forgotten
   without an answer.* The stricter choice, only "for the trip" goes to the tour, misses most trip
   facts; the looser one, everything said during a trip goes to the tour, hides an allergy in a tour
   that is later deleted.
6. **Booking references and other people's names.** **Taken 2026-12-21: as recommended.** *Recommended: references kept with the booking,
   said only when asked about it, never in the prompt line, starting off in OG's send list;
   passenger names not kept, a typed label instead.* A reference in every prompt is sent to the
   cloud model on every turn of the trip.
7. **The airport table.** **Taken 2026-12-21: as recommended.** *Recommended: bundle a public-domain table of airports with scheduled
   service, a few hundred kilobytes.* Without it, flight times have no time zones and "domestic or
   international" is a guess.

## Not in this plan

- Reading the wearer's email or messages for bookings. A booking reaches the app when the wearer
  shares or pastes it (email routes stay "not yet").
- Booking, changing or paying for anything; visas and entry rules; seat maps.
- Adding passes to Wallet, or reading Wallet's own passes (iOS gives an app only its own).
- Live flight status beyond decision 1's options.
- Maps and routes between stops (Plan NV leaves them to the app's walking routes).
