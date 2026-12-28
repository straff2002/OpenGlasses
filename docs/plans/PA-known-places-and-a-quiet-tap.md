# Plan PA — Known Places and a Quiet Tap (narration that doesn't repeat a room, and a tap that stops it)

**Status:** 📝 Drafted 2026-12-28. P1 built the same day, not merged
([#1647](https://github.com/straff2002/OpenGlasses/pull/1647)). Eight decisions open.
**Track:** Accessibility. **Free, never an IAP**, like Plans [A](A-accessibility-tier.md) and
[CV](CV-continuous-scene-narration.md).
**Extends:** Plan CV (continuous scene narration).
**Needs first:** [#1643](https://github.com/straff2002/OpenGlasses/pull/1643), a draft today: a line
counts as spoken only once it has played to its end. This plan calls that "heard".
**Related:** Plan [GJ](GJ-remappable-temple-gestures.md) (temple taps),
Plan [OF](OF-pocket-controller-and-one-input-map.md) (the ring and the controller use the same list
of actions), Plan [OD](OD-capture-button-to-talk.md) (what one tap does while a glasses session
runs), Plan [NA](NA-blind-reply-safety-check.md) (the hazard words), Plan [AV](visual-state-memory.md) and
Plan [GQ](GQ-rolling-video-memory.md) (other memories of what was seen; neither is needed here).

## Why

Published feedback from blind users of similar tools, from two separate sources, names the same main
annoyance: being told again about places they already know. One person stopped wearing a device
because taking it off was the only way to quiet it.

Avenkin does both today. A description is compared only with the last one said, so walking from the
kitchen to the hall and back describes the kitchen in full again. And narration is stopped by voice
or in Settings. No temple tap action does it.

## Outcome

1. **Known places.** Back in a place narration has already described, the wearer hears a short tone,
   then only what is new. People and hazards are always said. "Describe everything" gives the full
   description at any time.
2. **A quiet tap.** "Quiet or resume narration" is an action any tap can have. It answers with a
   tone, not a sentence.
3. **When the app is not sure, it describes in full.** A place wrongly taken as known is a missed
   description for someone who cannot see the room.

## What exists today (checked 2026-12-28, `main` @ `c1908069a`, plus #1643)

- **The loop.** `FrameGate` notices a change of view, `NarrationGate.evaluateGeneration` paces the
  model, `NarrationGate.evaluateSpeech` drops a rephrase of the last heard line, and
  `AmbientSpeechArbiter` allows four lines a minute. Descriptions come from the on-device model.
- **What it remembers.** `NarrationContext` holds 12 descriptions for up to 4 minutes, in memory, to
  answer questions from. It is cleared when narration is turned off. Nothing is stored.
- **Location.** `LocationService` asks for 100 m accuracy and hears of a move only after 100 m.
  Narration doesn't use it.
- **Quieting.** `.stopNarrating` stops new lines and keeps watching. It clears the queue but does not
  cut off the line being said.
- **Medical Compliance.** Narration runs in it, on the phone. Nothing in the loop checks the mode.
- **Taps.** `TempleAction` has 15 built-in choices and no narration one. Temple taps are off until
  the wearer turns them on.

### Found while drafting: the repeat rule can already drop a person or a hazard

`NarrationGate` calls two lines the same scene when they share half their content words. The real
file was compiled and run on a few made-up lines (repeat at 0.5 or more):

| Last line heard | Next line | Score | Today |
|---|---|---|---|
| A kitchen with a table and two chairs. | A kitchen with a table **and a person by the sink**. | 0.50 | Not said |
| A kitchen with a table and two chairs. | A kitchen with a table, **and a chair on the floor in your way**. | 0.75 | Not said |
| A long corridor with doors on both sides. | A long corridor with doors on both sides **and a wet floor**. | 1.00 | Not said |

Known places would make this worse, so the rule for what must always be said comes first (P1). It is
worth shipping even if the rest of this plan is not.

## Recognising a place

A "place" is a set of views and words, not a point on a map. A room gives several views as the head
turns.

### What each signal can and cannot do indoors

| Signal | What it gives | How it goes wrong indoors |
|---|---|---|
| **Location** | Rules a place out: "not within a block of it" | Cannot tell rooms, floors or neighbouring flats apart. Indoor error is often tens of metres and can be more. We ask for 100 m accuracy, so walking around a building produces no update. May be off, or old. |
| **The loop's picture hash** (`PerceptualHash`) | Cheap "did the view just change" | Not a place signal. Sliding the crop by 5 % of the picture's width changed a median of 21 of 64 bits, and by 10 % changed 32. Unrelated pictures differ by 31. |
| **A picture fingerprint** (Vision's image feature print, on the phone) | Tolerates a turned head far better: median distance 0.12 for a 10 % slide and 0.24 for 30 %, against 0.97 for unrelated pictures | Look-alikes: hotel corridors, office floors, identical flats, blank walls. Also darkness, blinds, a crowd. A print from one version of Apple's model can't be compared with another's. |
| **Description words** (`NarrationGate.similarity`) | What the model said was there | The model names different things each time. Two views of one kitchen shared no words (0.0), while two different kitchens and two different corridors each scored 0.6. English only: a Chinese sentence is cut into whole clauses, so two lines about one room score 0.0. |

The picture figures come from 40 of the Mac's own desktop pictures, slid sideways to imitate a turned
head. They are not rooms and not glasses video, some of the 40 may be variants of one picture, and
the closest "unrelated" pair was only 0.19 apart. They are enough to rule the hash out, not to set a
threshold. P3 measures rooms.

### The rule: all must agree, and anything missing means "not known"

A place is known only when **every** line holds:

1. **The picture matches** one of the views kept for that place.
2. **The words agree** with the words kept for it. Two views of a room can share none, so words are
   compared with what was said for that same view.
3. **Location doesn't rule it out.** Between days there must be a recent location
   (`LocationFreshness.here`, 2 minutes) near the place. Within one session no location is needed, but
   one that has clearly moved rules the place out.
4. **The wearer has heard it in full**: once this session, or on two visits at least an hour apart
   for a place remembered between days. A line that was cut off doesn't count.
5. **The view was still.** A line made on the move, when the dwell ceiling ran out, is never matched.
6. **Only one place fits.** If two do, neither is known.

No location, an unreadable store, a different model, another language, a new fingerprint version: all
mean "not known", and the wearer hears the full description, as today.

This leans the opposite way from `NarrationGate`, on purpose. There a false "same" compares with a
line heard seconds ago in a room the wearer is still in. Here it compares with another day.

**Rejected:** Wi-Fi network names (a new entitlement, and one network covers a whole building). A 3D
map of the room (needs the phone's camera and sensors, not the glasses'). Asking the model whether it
has been here before, or what changed: Plan CV already found that a model asked for a change invents
one.

## What is said in a known place

The description is still made in full, and still goes into `NarrationContext`, so a question is
answered from all of it. Only the speech is shortened. The line is split into statements at sentence
ends, semicolons and list commas. Each keeps the model's own words. A line that doesn't split cleanly
is one statement and is said whole.

| Statement | Said? |
|---|---|
| Names a **person** | **Always.** People are never part of a place, and the app never says whether it is the same person. |
| Names a **hazard that can hurt anywhere**: steps, stairs, a kerb, an edge, a drop, a hole, a gap, a platform, traffic, a vehicle, water or ice, building work | **Always**, even if it was there last time. This is what protects a wearer whose place was wrongly matched. |
| Says something is **in the way**: in your way or path, blocking, on the floor, at your feet | **Always**, even for an object the place is known to have. A chair moved into the path is the usual danger at home. |
| Another hazard word (a door, glass, a post), or **open, closed or blocked** | When it differs from what was heard last time. |
| A **sign, name or number** | **Always.** They are never kept, so they are always new. They also tell a wearer which of two like rooms this is. |
| Mostly **things not heard here before** | Yes. |
| The rest | No. |

- **The tone comes first, once per visit**, whether or not anything is new. Silence would be
  indistinguishable from a broken camera, which Plan CV calls the worst failure this feature has. It
  also lets the wearer disagree: a known tone in a building they have never entered is plainly wrong.
- The first three times, a line explains it: "I've described this place before. Say 'describe
  everything' to hear it all."
- **The app never says that something has gone.** The model not mentioning a chair doesn't mean the
  chair isn't there.
- The people, hazard and in-the-way rules also run **before** the repeat rule everywhere, known place
  or not. Each such statement is said once while it stays true, not on every rephrase.

**What this cannot do.** It only chooses among things the model said. If the model misses a box on
the floor, so does this. Narration is not a warning channel (Plan CV) and Settings keeps saying so.
Navigation assist, "what's in front of me" and every other answer ignore known places.

## How a wrong match is limited

1. All the checks above must pass, and a missing one means a full description.
2. People, hazards, things in the way and signs are said in every place.
3. The tone tells the wearer that something was shortened.
4. The first description after starting, resuming, or coming back from a halt is always full.
5. **"Describe everything"** gives it all. Asked within 30 seconds of the tone, it also counts
   against the match: the place must be heard in full again before it is known.
6. "Forget this place" removes it.
7. A remembered place is described in full again after 14 days, so an old picture of it can't last.
8. It stays off until measured (P3): **no wrong match in 300 pairs of different places, at least 100
   of them look-alikes** (floors of one building, corridors, similar kitchens). None in 300 means the
   true rate is probably under 1 % *for places like those*. A missed match only costs repeated words,
   so the other bar is lower: at least half of real returns recognised.

## How the wearer controls it

- **Settings › Accessibility › Scene Narration.** "Shorten places I've heard" (this session), and
  under it "Remember places between days", off until the wearer turns it on. Then "Places remembered:
  12" with **Forget all**.
- **By voice:** "describe everything", "always describe everything", "forget this place", "forget all
  my places". Each needs phrases in every command language (Plan
  [OV](OV-spoken-commands-in-your-language.md)), looked for in the order `AssistiveRouter` already
  uses: asking for quiet always wins.
- **By tap:** quiet, then resume, gives a full description, with nothing said by the wearer.
- **Other languages.** The person, hazard and stop words are English, and the narration prompt names
  no language. Until a language has its own lists and a check of what the model writes in it, its
  wearers get full descriptions and the switches are not shown.

## What is stored

Within one session: memory only, gone when narration is turned off.

With "Remember places between days" on, one record per place:

| Kept | Not kept |
|---|---|
| Up to 8 picture fingerprints, with the version that made them | Any picture, video or sound |
| Content words heard on at least two visits | The sentences |
| The last heard open or closed state | People, names, signs, numbers |
| Location rounded to about 100 m | A track of visits |
| When it was last heard in full and last visited, how many times, the model and language | Anything about who was there |

- A view with a person in it is never kept, so no fingerprint is made from one. The app does not
  recognise people, and Meta's policy forbids it. This depends on the model naming the person, so P3
  counts how often it misses one.
- **Where:** a file in Application Support, unreadable while the phone is locked (narration can't run
  then anyway), left out of backups, not synced, never sent. The support report gets counts only.
- **How long:** 60 days after the last visit, at most 200 places, oldest out first.
- **Deleted by:** Forget all, forget this place, turning the switch off, age, and deleting the app. It
  gets a `DataStoreRegistry` entry (`knownPlaces`, location data, linked to no other person).
- It is not written to `BrainStore` and doesn't settle Plan CV's open question about that.
- **Medical Compliance mode:** nothing is stored. Turning it on deletes what was. The switch explains
  why it is off. Shortening within a session still works, from memory: it holds no more than
  `NarrationContext` already does.
- **A private conversation:** nothing is learned while one is open.
- Turning the switch on asks for location if it was never asked. Declined, the switch stays off and
  says that remembering places needs it. Nothing else here asks for a permission.

## The quiet tap

`TempleAction.narrationQuiet`, "Quiet or resume narration", joins the shared list, so the ring, the
controller and the flagged build's capture button can have it too. It follows what the wearer
**asked for**, not what is happening this second:

| Asked for | Tap does | Sound |
|---|---|---|
| Speaking | Cuts off narration's own line, clears the queue, keeps watching | Falling tones |
| Watching | Speaks again, starting with a full description of what is in view | Rising tones |
| Narration not on | Nothing | The refused tone, then "Scene narration isn't running." |

- **Quieting always works:** while the assistant is listening, thinking or speaking, and in Assistive
  Mode. It never cuts off a reply, only narration's own line. Resuming waits its turn like other
  actions.
- The line it cut off was not heard, so it isn't counted as said (#1643).
- Its tones must not sound like mute and unmute. A wearer who mistakes one for the other thinks the
  microphone is off.
- A resume into a halt or live captions still says why, as today. Only the ordinary case is wordless.
- By voice and in Settings, stopping also cuts off the current line from now on.
- **Resuming on the spot must speak.** Today the view has not changed, so nothing would be described.
  Resuming marks the view as new and clears the last heard line.
- **The ring needs one exception.** Its policy ignores a clench while anything is being spoken, which
  includes narration. Quieting has to get through.

### Which taps can reach the app while narration runs

This decides whether the feature works on Meta's glasses, and it is not settled.

| Tap | While narration holds the glasses camera |
|---|---|
| **One** | **Never reaches Avenkin.** Meta's guide (read 2026-12-28): while a session runs and the lens shows nothing interactive, one tap pauses or resumes the session. |
| **Tap and hold** | Meta's: it ends the session. |
| **Two, three** | Confirmed as next and previous track on one Ray-Ban Meta Gen 2, with no camera session running. **Not checked with one.** Meta's guide says not to depend on any touchpad gesture reaching the app. |
| Any, while music plays | They control the music. After it stops, taps come back when the glasses are next put on (Plan GJ). |
| Ring, controller | Don't use the touchpad, so none of this applies. |

So the action goes on two or three taps, and Settings warns when it is on one tap with Meta glasses.

**One tap already quiets narration, badly.** Read from the code, not seen on glasses: the tap pauses
the camera, the loop takes that as a lost feed, and the wearer hears "Scene narration has stopped.
There's no live camera feed from your glasses." The next tap brings it back. If the glasses check
confirms it, that pause can be read as the wearer asking for quiet, the way `SessionTapPolicy` already
reads one for the capture button: only narration on the session, glasses still on the face, still
paused after half a second. They would hear "Narration paused. Tap once to carry on." the first time
in a session, then only tones. This would be the easiest gesture of all, with nothing to set up. The
risk is a pause that wasn't the wearer's (decision 3).

## Phases (one PR each)

**P0 — Pure core.** No change in the app.
- `NarrationMustSay`: statements, people, hazards, in the way, state, signs.
- `KnownPlaceMatcher`: signals in, "known" or "not known" with the reason out.
- `KnownPlaceBook`: learning, counting against, expiry and limits, as a value.
- `KnownPlaceSpeech`: full, only what's new, tone, or nothing.
- `TempleAction.narrationQuiet` in the resolver, its effect and its tones, not yet offered in a
  picker.
- Tests, time passed in and no camera or model: each check failing alone gives a full description;
  every people and hazard row above is said in a known place; the three lines in *Found while
  drafting* are said; an unheard line teaches nothing; two fitting places give neither; a temporary
  box doesn't become part of a room after one visit; tap × what was asked for × activity; every tone
  sequence is different.

**P1 — People and hazards past the repeat rule. Built 2026-12-28
([#1647](https://github.com/straff2002/OpenGlasses/pull/1647)).** It adds the part of `NarrationMustSay`
it needs: people, hazards and in the way, in English. Statements, open or closed, and signs stay in P0.
Wires `NarrationMustSay` ahead of `NarrationGate`'s
repeat rule. No known places yet. Small, and useful alone.

**P2 — The quiet tap.** The wiring, the pickers, cutting off the current line, resuming with a full
description, the ring's exception. Can go before P1.

**P3 — Within a session, measured first.** A developer recording of walks through rooms, kept off the
repository. A bench picks the picture signal and thresholds and applies the bar above. It also tries a
prompt that asks for short separate statements, which would split better, and checks the model still
follows it. Then the switch, in memory only. If the bar isn't met, the switch doesn't ship.

**P4 — Between days.** The store, its settings, voice phrases, `DataStoreRegistry`, Medical Compliance
and private conversation rules, erasure. Needs its own bench run, over days and in different light.

**P5 — On glasses, with someone who would use it.**
- Do two and three taps arrive while the camera streams? What does one tap do, and what is heard?
- Battery and heat with the fingerprint added (one per description, not one per frame).
- Whether the tones can be told apart outdoors.
- A blind or low-vision wearer in their own home and in a building new to them. Their judgement of
  what was missed decides the defaults.

## Decisions for the owner

1. **Ship P1 first and alone?** It fixes a gap that exists now. **Decided 2026-12-28: yes.**
2. **What marks a known place with nothing new:** a tone (recommended), a few words such as "Kitchen,
   as before", or silence? Silence is quietest, and leaves a wrong match unnoticed.
3. **Read a one-tap pause as "quiet"?** *Recommended: yes, once the glasses check confirms what one
   tap does.* Otherwise only correct what is said.
4. **Stairs at home, every time?** The plan always says them. *Recommended: keep it so*, and ask the
   wearer in P5. The alternative is a per-place "I know about the stairs".
5. **Remember between days:** opt-in (recommended, because it keeps home and work locations), or on
   for everyone with narration?
6. **Must the wearer name a place before it can be known?** Fewer wrong matches, more work. *Not
   recommended to start with*; it is the fallback if P3 misses its bar.
7. **How long:** 60 days unvisited, 200 places, a full description again every 14 days. All three are
   guesses.
8. **Can a tap start narration when it is off?** *Recommended: no.* A stray tap would start the
   camera.
9. **A tap for quiet by default?** *Recommended: no change to talk, hang up, mute.* Turning narration
   on offers to put quiet on two or three taps. Two taps already cut off the line being said, as "hang
   up", but narration carries on with the next one.

## Not in this plan

Warning of hazards the model didn't mention, recognising people, naming rooms by voice, sharing places
between phones, sending narration to a cloud model, and shortening the answers to questions.
