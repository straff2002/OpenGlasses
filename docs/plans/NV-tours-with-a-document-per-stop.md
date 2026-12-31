# Plan NV — Tours with a Document per Stop (a trip planned at home, one document per day or site, followed hands-free on the walk)

**Status:** 🚧 Drafted 2026-12-06. Groundwork + P0 merged (PRs 1365, 1366); P1 (setup screens, Home card, send) and P2 voice tool + date-based stop built in this PR, phone walk-through owed; P2 share-sheet "Add to tour…" not built; P3 and P4 not built. **All six decisions taken 2026-12-06 as recommended.** The groundwork shipped first, in the same PR as
this plan: Settings › Documents sits under Tools & Actions beside Personal Notes, not under
Advanced, and it imports PDFs as well as text, through the helper the chat's attach button uses
(`DocumentFileText`).
**Track:** consumer. Phone first; the glasses are the reason it is hands-free, not a requirement.
**Builds on:**
- Plan [AN](projects-scoped-contexts.md): a project is a persona with its own documents
  (`DocumentStore` namespace = persona id), conversations and prompt. `DocumentRAGTool` searches
  only the active project, and `ProjectContextService` grounds both prompt builders and the live
  sessions (`RealtimeSessionManager`) in it. `ProjectBundle` exports a project, persona and
  documents, as one file and imports it on another phone.
- Plan [O](O-document-rag.md): the on-device document store, its chunking and its search.
- The Live AI modes (`LiveAIMode`): the Museum Guide is a prompt prefix and nothing more. It has no
  documents and no idea of a place or a day.
- `GeofenceTool` (Tier 2): region monitoring, for the optional location step (P3).
- Plan [MJ](MJ-personal-guides.md): step-by-step guides. A tour is not one, and this plan adds no
  step format (§ Not a guide).

---

## Why

Someone plans a trip at home, often with a chat assistant: a day at the Vatican, a day at the
Colosseum and the Forum, a list of churches with what to look for in each. On the walk they want to
ask about what is in front of them and have the answer use that plan, without taking the phone out.

Today they can get most of the way there. They can put each day's plan into Documents and ask, and
the assistant searches it. Three things break down:

1. **Every search covers every document.** "What's the story behind this?" outside the Pantheon can
   come back with a passage from the Vatican day. The more thorough the planning, the worse this
   gets.
2. **Nothing says where they are in the trip.** The assistant can't tell day one from day four, so
   "what's next?" has no answer.
3. **Setting it up is a chore.** Documents were buried under Advanced until this plan's first PR.
   There is still no way to group files as one trip, and no way to hand a trip planned on one phone
   to the person who will walk it.

## What a tour is

A tour is a project (Plan AN) with an ordered list of **stops**. A stop is a day or a site: a title,
an optional date, an optional place, and the documents that belong to it. One stop is **current**.

- Searches look in the current stop's documents first, then in the rest of the tour, and never in
  documents outside the project. A passage from another stop is labelled with its stop, so the
  assistant can say "that's on your Thursday plan".
- The prompt carries one line naming the tour and the current stop, so "what's next?" and "what
  else is on today?" have an answer.
- Everything stays on the phone, as with every project document. Only the passages a question needs
  go to the model, which is what happens today.

### Not a guide

Plan MJ's guides are steps to follow in order, with "next" meaning "do the next thing". A tour's
stops are places to ask about. "Next stop" moves the current stop, but nothing is checked off, no
step is required, and a stop can be skipped or visited twice. Keep the two apart: no shared runner
and no shared format. Only the spoken words ("next", "back", "where am I") match, so people don't
have to learn two vocabularies.

## Phases

**P0 — Stops and scoped search (headless).**
- `TourPlan` (Codable): ordered `TourStop`s (`id`, `title`, `date: Date?`, `place: TourPlace?`,
  `documentIds`), and `currentStopId`. It is stored as an optional `tour` on `Persona`, decoded
  legacy-safe, so `ProjectBundle` carries it with no new bundle version.
- Pure `TourScope`: given a plan and the project's documents, it returns the search order (current
  stop's documents, then the rest of the tour) and the label for each document. A document can
  belong to two stops. A document deleted from the store drops out of the plan the next time it
  loads.
- `DocumentRAGTool` `query` searches the current stop's documents first. If nothing passes the
  existing evidence gate, it widens to the whole project and labels each passage with its stop.
- `ProjectScope.knowledgeHint` gains the tour line ("Tour: Rome. Current stop: Day 2, Colosseum and
  Forum. 5 stops.") when the active project has a tour.
- Tests on invented trips: scoping order, widening and labels, a shared document, a deleted
  document, the legacy decode, and a bundle round trip that keeps the stops.

**Acceptance:** with stop B current, a question whose answer is only in stop A's document comes back
from A with A's label, and a question answered by both B and A ranks B first. With no tour,
behaviour is exactly Plan AN's.

**P1 — Setting up a tour on the phone.**
- **New tour** in the Projects list. It makes a project with the Tour Guide prompt (below), then
  opens its stops.
- The stops editor on `ProjectDetailView`: add, rename, reorder and delete stops; set a date; attach
  documents to a stop (import PDF or text through `DocumentFileText`, paste text, or pick from the
  project's documents); and make a stop current.
- A Tour Guide prompt preset that generalises the Museum Guide: art, architecture and history,
  short spoken answers, the current stop's documents first, and the camera for "what am I looking
  at". The Museum Guide Live AI mode stays as it is.
- On Home, a slim card while a tour project is active: tour name, current stop, and back/next
  buttons. It follows the status card layout and adds no second band.
- **Send this tour**: the existing project export, named for what it does, so the person who planned
  the trip can hand it over and the person who walks it imports it with one tap.

**Acceptance:** a tour with three stops, each with a PDF, is set up from an empty phone without
opening Advanced, exported, and imported on a second phone with its stops and current stop intact.

**P2 — Hands-free.**
- A `tour` tool: `where` (tour and current stop), `next`, `back`, `go_to` (a stop by title or
  date, matched like a contact name), and `list`. Each answers in one spoken line.
- On a stop's date, that stop becomes current when the project is opened, unless the person moved
  it by hand that day.
- The share extension gains **Add to tour…**: a PDF or text shared from another app goes into a
  chosen stop of a chosen tour.

**Acceptance:** "next stop", "go to the Pantheon" and "where am I in the tour?" each move or read the
current stop correctly in Direct mode and in a live session, with no phone touch.

**P3 — Near a stop (optional).** A stop with a place gets a geofence while its tour is active.
Arriving there *offers* the switch in one spoken line ("You're near the Pantheon. Switch to it?")
and never switches silently, because a crowded centre has many stops close together. Off by
default; it uses the location permission the app already asks for.

**P4 — A walk on a real phone and glasses.** One planned tour, walked outside: the scoped answers,
the voice moves, the Home card, battery and data use over two hours, and a live session's camera
answers with the stop's documents in view. Recorded as a phone check with a support report.

## Decisions for the owner

**All six taken 2026-12-06 as recommended** (owner: "Take all six NV decisions as recommended").

1. **Build tours on projects, not as a new kind of thing.** Recommended: projects already scope
   documents, conversations and the prompt, and they already export. A separate "tour" type would
   copy all of that.
2. **Where setup lives.** Recommended: **New tour** in the Projects list, the stops on the project
   screen, and a "Make this a tour" button on an existing project. Not under Everyday, which Simple
   Mode hides.
3. **Date-based current stop (P2).** Recommended: on, with a hand-set stop winning for the rest of
   that day.
4. **Location (P3).** Recommended: offer, never switch; off by default; build only after P4 shows
   that it's needed.
5. **Price.** Recommended: part of the app, with no paywall or entitlement check. It's a project
   feature, and projects aren't gated.
6. **Sharing.** Recommended: sharing a tour is the existing project export and nothing more: no
   gallery, no upload, no link hosted by us. What a person puts in their own tour, and who they send
   it to, is theirs, as with any project bundle today.

## Not in this plan

- Reading the planner's chat history from another assistant. No assistant offers that to other
  apps. The planner exports the plan as a document instead, which P1 and P2 import.
- Maps, walking routes between stops, or opening hours. The app's walking routes already answer
  "how do I get there". A tour doesn't plan the route.
- Identifying people. A tour describes places and works, never the people around the wearer (Meta's
  Acceptable Use Policy; the face recognition removal of 2026-11-13).

## Locked tours (decided 2026-12-06)

A tour a guide, an operator or an office issues is theirs. Rules, in force in the build:

- **Signed means locked.** A tour that arrives with a verified signature (`SignedTourVerification`,
  its own signing domain, so a profile or licence can never stand in for one) can be used and read
  while in term, never edited and never sent on. No stop or document can be changed, added or
  removed; no export, from any screen (`ProjectExporter.exportFile` refuses it, as a backstop);
  its documents are not listed in Settings › Documents; the document tool refuses to add or forget
  in its namespace. Only where the person is in it (the current stop) can change
  (`TourPlan.sameContent`). A plain file can never claim to be signed: import strips provenance.
- **Expiry.** The issuer sets a term (a day, a week, a month, or none). It counts from **the day the
  tour reached the phone**, whichever day that was. Within term the tour reads normally; past it, it
  cannot be used, searched or read, and can only be removed. The phone remembers the latest time it
  has seen, so setting the clock back does not revive an expired tour. Re-issuing (same tour id,
  higher revision) replaces the copy and restarts the term; an older or equal revision changes
  nothing.
- **Sharing is the issuer's route.** A phone does not pass a signed tour on. An office-created route
  of jobs would reach a technician through the office, not between phones.
- **Nothing ships signed yet.** `SignedTourVerification.productionKeys` is empty until an issuer key
  is registered, so no tour can arrive signed on a shipped build; the carrier (the QR download, or
  an office push) and the issuer's signing tool are Plan
  [OG](OG-sharing-a-tour.md). Tests sign with an ephemeral key.
- **Removing and turning off.** Removing a tour (swipe a row in Personas, or Remove on a signed
  tour's screen) takes its documents with it and clears it as the active persona. Stopping use:
  "Stop using this tour" on the Field Assist tab's Tours section and on the Home card's menu; the
  tour stays saved.
- **Where tours are reached.** The Personas row of a tour opens its own screen (stops, documents);
  its persona settings are a swipe or press on the row. The Field Assist tab has a Tours section
  that works in the technician view; "start the Rome tour" works by voice.
- **Own tours.** Documents can be edited in place or replaced by a file; the stops that held the old
  one hold the new, and nothing changes if the save fails. Documents in no stop are listed first as
  "for the whole trip".

Open: a day route of jobs for Field Assist (stops as jobs, per-job document packs, how an open job
grounds its answers), and grouping stops under a city.

