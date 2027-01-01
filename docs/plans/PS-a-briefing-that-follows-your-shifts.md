# Plan PS — A Briefing That Follows Your Shifts ("four on, four off, nights from Monday")

**Status:** 🚧 P0 merged 2027-01-01 (#1747), and a tap on the evening check-in is now said too (#1749). Both are owed a
run on a phone. P1 built 2027-01-01 with no screen, so nobody has a pattern yet and My Day is as it was. P2–P4 not
started. Six of the seven [decisions](#decisions-for-the-owner-open) are open; P1 is built on four of the recommendations.
**Track:** Everyday assistant. Phone and spoken audio. Field Assist and clinic staff get the same thing.
**Builds on:** Plan [DY](DY-my-day-everyday-briefing.md) (`MyDayDeliveryPolicy`, `MyDayScheduledDeliveryService`),
Plan [LE](LE-evening-check-in.md) (the check-in, and its notification for when the app is closed), Plan
[LM](LM-background-and-notification-foundation.md) (the shared background wake), `EventKitDayStore`.
**Sits beside:** Plan [LG](LG-reminders-on-a-rhythm.md) (keep asking), Plan [JO](JO-watchers.md) (watchers) and Plan
[KT](KT-cards-ready-to-act.md) (cards). All three read My Day's quiet hours, so they follow the shifts too.

The letter PR is skipped because "Plan PR" reads as "pull request".

---

## Why

My Day speaks at one time every day, 8:00 unless changed. Quiet hours are one window every day, 22:00 to 7:00.
Someone who starts at 6:00 this week and at 19:00 next week gets a briefing after they have left, or while
they are asleep, and alerts held back in the middle of their working night.

## What exists (read from main at 1110a2841)

- **One time a slot.** `MyDayDeliverySettings` holds one minute of the day each for the morning, the evening and
  the check-in, and one start and end for quiet hours. No weekday or shift changes them.
- **A day is a calendar date.** Each slot is delivered once per date. A night shift crosses midnight, so one
  waking day is two dates.
- **"Morning" is before noon.** `MyDayComposer` picks the period from the hour, so a briefing at 17:30 before a
  night shift would be an evening one, about tomorrow.
- **The morning briefing needs the app to be running.** `MyDayScheduledDeliveryService` is a timer in the app. It
  is not in the shared background wake and leaves no notification ahead of time, and it gives up two hours after
  the set time. With the app closed by iOS, the briefing doesn't come. The evening check-in already solved
  this for itself, with a week of notifications scheduled ahead (`CheckInNotificationPolicy`).
- **Quiet hours have one door.** Cards, keep-asking, watchers and agents' messages all ask
  `MyDayDeliveryPolicy.isQuiet(at:)`. The check-in's notification asks the version that takes a minute.

## Outcome

- "I work four on, four off. Days are seven to seven, and I'm on nights from Monday." → "Four nights from Monday 4
  January, 7 PM to 7 AM, then four off. Then four days. Is that right?" Nothing is saved before "yes".
- On a working day the briefing comes 90 minutes before the shift. It covers the shift, not the calendar date: a
  night shift's briefing includes what falls after midnight.
- On a day off it comes at the usual time.
- After a night shift, quiet hours cover the sleep that follows it. During the shift, alerts come through.
- "I've swapped Thursday for Saturday." → both days change, and the pattern carries on as before.
- "When am I next off?" and "what am I on next Friday?" are answered from the pattern, not guessed.
- With the app closed, a notification says the briefing is ready. Tapping it opens My Day and says it.

## Design

### The pattern (`ShiftPattern`, pure)

```
ShiftDay      = off | shift(name, startMinute, endMinute)   // end <= start means it ends the next day
ShiftPattern  = cycle([ShiftDay], anchorDate) | calendar(words, calendarID)
ShiftOverride = date -> ShiftDay                            // a swap, leave, an extra shift
```

- A cycle is one to 56 days long, anchored to a date. A plain working week is a seven-day cycle.
- `ShiftPlan.day(on:)` returns the override, or the cycle's day. It counts calendar days, never 24-hour
  blocks, so a daylight-saving change does not move the pattern.
- Times are wall-clock times where the phone is.
- Overrides older than 60 days are dropped.

### The waking day (`WakingDay`, pure)

Every rule below reads this, and nothing else works out times for itself.

| Kind of day | Briefing | Check-in | Quiet hours |
|---|---|---|---|
| No pattern | As now | As now | As now |
| Day off | Usual time | Usual time | Usual window |
| Day shift | 90 min before the start | 30 min before the end | Usual window, cut short where the briefing or shift needs it |
| Night shift | 90 min before the start | 30 min before the end | From one hour after the end, for eight hours; the usual window is not applied during the shift |

- The day key becomes the date the waking day starts on, so one night shift is one briefing.
- The composer is given the period and the span to cover. It no longer reads the hour when there is a pattern.
- Between the last night and the first day off, the sleep window still applies. A usual briefing that would fall in
  it comes when it ends.
- A shift counts as a night when it runs past midnight or starts before 3:00. A night has no evening briefing: the one
  before it covers the whole night.

### Reaching the wearer with the app closed

The morning briefing gets what the check-in has: single notifications for the week ahead, each named by its day,
topped up whenever the app comes to the front, the settings change or the shared wake runs. The text says only
that the briefing is ready. When the app is alive and speaks it, that day's notification is removed.

iOS keeps 64 scheduled notifications for an app. The check-in uses up to 7 and keep-asking up to 24. P0 adds up
to 7, and a test counts them together.

### Saying it

A `shifts` tool: `set`, `swap`, `clear`, `next_off`, `on_date`. The model passes the pattern in fields and the app
reads it back in its own words before saving. It is not offered to Apple's on-device model until Plan
[PO](PO-room-for-more-tools.md) P1 has made room.

**Settings › Everyday › My Day › Shifts** shows the next 14 days as a list. Tapping a day changes that day.

### From the calendar

Many people already have shifts in a calendar, from a rostering app or a shared one. The wearer picks the calendar
and the words that mean a shift. Only timed events count. The event's own times are the shift. An event moved in the
calendar moves the briefing, because it is read again each time and never copied.

### Privacy

The pattern says when someone is away from home. It stays on the phone, in one protected store that
`DataStoreRegistry` lists and erasing data clears. It is never put in a prompt unless the wearer asks about their
shifts. A company profile can close the tool; it cannot read the pattern.

## Phases

**P0 — The briefing arrives with the app closed.** For everyone, shifts or not. The notification window, taken from
the check-in's, with the shared count test. Merged 2027-01-01 (#1747): a week of mornings ahead, moved to the end of
quiet hours when they cover the time, and a tap that says the briefing.

**P1 — The pattern and the waking day.** `ShiftPattern`, `ShiftPlan`, `WakingDay`, the store, and
`MyDayDeliveryPolicy`, the composer and both quiet-hours readers moved onto them. No screen yet. Tests: every row of
the table; a cycle across both daylight-saving changes; a night shift's one key; a swap; no pattern gives exactly
today's behaviour. Built 2027-01-01. The week of notifications and the Waiting on you section follow the shifts too.
Until the phone is first unlocked after a restart the pattern can't be read, so nothing is delivered or rescheduled.

**P2 — Saying it and seeing it.** The tool, the read-back, the 14-day list and one Things to Try card. Before anyone
can set a pattern, a third quiet-hours reader has to follow it: the notification extension, which decides whether a
computer's message makes a sound, is given the usual start and end minutes (`ComputerPushShelf`) and knows no shifts.

**P3 — Shifts from a calendar.**

**P4 — Device pass.** A week on a real rotating pattern: the app closed overnight, the phone locked, the switch from
nights to days, and what the notifications look like on the lock screen.

## Decisions for the owner (open)

P1 is built on the recommendations in 1, 2, 5 and 7. The lead time and whether quiet hours move are values in the
stored plan, so P2 only adds their settings.

1. **How long before a shift?** Recommend 90 minutes, with a setting.
2. **Do quiet hours move by themselves?** Recommend yes, with one switch to keep them fixed.
3. **Alarms.** Recommend that this never sets or moves one. "Wake me for my shift" can come later.
4. **P0 by itself first?** Settled 2027-01-01: yes. Merged as #1747.
5. **Field Assist's check-in** is at 17:00 today. Recommend that a pattern replaces it with the end of the shift.
6. **Does a company give its staff their pattern?** Recommend no in this plan. It is personal, and rosters
   change weekly.
7. **Several jobs or two patterns at once?** Recommend one pattern, plus calendar shifts in P3.

## Out of scope

- Swapping shifts with other people, timesheets and pay.
- Advice about sleep or fatigue.
