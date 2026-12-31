# Plan PT — A Longer Briefing (five to ten minutes to listen to on the way, made when you ask)

**Status:** 📝 Drafted 2027-01-01. Nothing built. P0 is a listening trial that decides whether the rest is worth
building. The seven [decisions](#decisions-for-the-owner-open) are open.
**Track:** Everyday assistant. Phone and headphones; nothing depends on glasses.
**Builds on:** Plan [DY](DY-my-day-everyday-briefing.md) (`MyDayService`, `MyDayComposer`), Plan
[JO](JO-watchers.md) (watched topics), Plan [LE](LE-evening-check-in.md) (what is waiting), Plan
[KT](KT-cards-ready-to-act.md) (`DraftWriter`'s two-string model call and `DraftValidator`), Plan
[HZ](HZ-direct-mode-sentence-streamed-speech.md) (`synthesizeStreamedSentence`), Plan [PH](PH-one-recordings-library.md) (playback).
**Sits beside:** Plan [PS](PS-a-briefing-that-follows-your-shifts.md) (when a briefing comes; this is how long it is).

---

## Why

My Day stops at 35 seconds on purpose. That suits someone walking out of the door. It doesn't suit a 20-minute drive
or a dog walk, where people want something to listen to that is about their own day.

## What it is

"Make me a longer briefing." → "Give me a minute." Then one voice, five minutes by default, in parts that can be
skipped:

1. **Your day.** Events, when to leave, what to bring, the weather for the times you are out.
2. **What's waiting.** Reminders, replies and goal steps, from the evening check-in's list.
3. **What you follow.** Headlines on the topics you asked Avenkin to watch, each with who published it.
4. **One thing in more depth.** A topic you pick, looked up on the web, with its sources on the phone.

"Skip", "say that again" and "tell me more about that" work while it plays. A question pauses it and it then
carries on from the start of the sentence.

**Not in it:** a second host, invented guests, small talk, or a new personality each day. Made-up conversation costs
more to produce, takes longer to say the same thing, and puts words in the mouths of people who don't exist.

## What the numbers say

`MyDaySpeechPolicy` counts 2.4 words and 15 characters a second. At that rate:

| Length | Words | Characters to the voice |
|---|---|---|
| My Day today, 35 seconds | 84 | 525 |
| 5 minutes | 720 | 4,500 |
| 10 minutes | 1,440 | 9,000 |

- **A cloud voice charges for characters.** A daily 10-minute episode is about 270,000 characters a month, on the
  wearer's own key. So the on-device voice is the default, and a cloud voice is a choice that shows the count.
- **Headlines don't fill ten minutes.** `get_news` returns five headlines and no story. Parts 1 to 3 are likely to run
  two to four minutes on an ordinary day. Only part 4 can fill the rest honestly.
- **So the length is a limit, not a target.** A quiet day gives a short episode. Nothing is padded.

## Design

- **`EpisodeOutline` (pure).** Builds the parts from typed facts: the My Day snapshot, open loops, watcher findings.
  Each fact keeps an id. Empty parts are left out.
- **`EpisodeWriter`.** One stateless model call a part, with no tools and no history. It may join and order the facts it
  is given. It adds none.
- **`EpisodeValidator` (pure).** Every time, date, number and name in the script must be in that part's facts. A part
  that fails is said from the app's own plain sentences instead.
- **Outside text stays marked.** Headlines and web pages are data. They are never followed as instructions, and are
  said with who published them.
- **The voice** prepares a few sentences ahead while playing, as spoken replies do now, so playback starts before the
  whole episode is ready.
- **Playing it.** Lock-screen play, pause and skip. It gives way to calls, alarms and safety warnings, and it does not
  play through the phone's own speaker unless Speaker Mode is on.
- **Keeping it.** The last three, then deleted. In `DataStoreRegistry`, cleared with everything else.
- **Medical Compliance:** off. A company profile can close it.

### Made when asked, not overnight

iOS doesn't promise the app time to write and voice ten minutes of audio before a set hour. A daily episode "ready at
seven" would fail on some mornings. The app makes it when asked, or when the wearer taps My Day's notification.
An evening option that prepares tomorrow's while the phone charges can be tried after P2.

## Phases

**P0 — Listen before building.** Seven scripts for seven real days, written by hand from what the app had on those
days, said by the on-device voice at five minutes. The owner listens on real journeys. Go on only if at least four of
the seven were heard to the end and wanted the next day. Also measured on the phone: how long the on-device voice takes
to prepare five minutes, the battery it uses, and whether it can go on with the phone locked.

**P1 — Your day and what's waiting.** Outline, writer, validator, playback and skipping. No web and no news.

**P2 — What you follow, and one thing in more depth.** Watched topics, then the web part with its sources listed.

**P3 — Device pass.** A drive, a locked phone, a call in the middle, a question in the middle, and VoiceOver.

## Decisions for the owner (open)

1. **Do the trial first?** Recommend yes. The evidence that people want this is thin.
2. **Default length.** Recommend five minutes as the limit, with ten as a choice.
3. **One voice?** Recommend yes, the wearer's own chosen voice where it runs on the phone.
4. **A cloud voice?** Recommend allowed, off by default, with the character count shown.
5. **News.** The feed's own terms are for personal feed readers, the same open question as in Plan JO. Recommend settling
   it once for both before P2.
6. **Free or paid?** Recommend that it counts as ordinary use under the daily allowance, not an add-on.
7. **What to call it.** Recommend "Longer briefing". "Podcast" would clash with playing podcasts by voice.

## Out of scope

- Publishing or sharing an episode, or a feed for other apps.
- Copying a real person's voice or presenting style.
- Music beds and jingles.
