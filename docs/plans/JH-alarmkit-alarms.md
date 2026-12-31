# Plan JH — A Real Alarm (AlarmKit)

**Status:** ✅ Built 2026-10-19 (with the round-4 tester fixes) — `set_alarm` schedules an AlarmKit
alarm first and falls back to its old local notification only when the alarm permission is refused;
every string the model reads says which it got and that neither is in the Clock app.
**Extended 2026-12-31** — cancel one alarm, repeat on chosen days, and read every alarm back before
saying it is set ("Cancel one, repeat, check" below).
**Owed (device):** the permission prompt on first use; an alarm ringing through silent mode with the
phone locked; the Stop button; `list` after a relaunch (labels come from `AlarmLabelStore`); the
fallback wording with the permission refused; the App Review usage string; a repeating alarm
ringing on its second day with the app closed; cancelling one of two; an alarm that is read back
right after it is set.
**Related:** `set_timer` (still a notification), `reminder` (Apple Reminders, with an alert at the
time), Plan [CJ](CJ-survey-hardening-sweep.md) item 2 (relative times).

## Why

A tester asked for an alarm at seven, was told it was set, asked whether he would see it in the
Clock app, was told yes, found nothing there, and asked the assistant not to claim an alarm it had
not set. The tool had done exactly what it does — scheduled a time-sensitive local notification —
and nothing it said to the model distinguished that from an alarm. A notification does not ring on
a silenced phone and no Apple app lists it.

Apple offers no API for an alarm in the Clock app. What it offers, from iOS 26, is AlarmKit: an
alarm the app owns that the system rings like a Clock alarm — full-screen on the lock screen,
through silent mode and Focus, with a Stop button the system draws. The app's minimum is iOS 26.

## What was built

- **`AlarmScheduler`** (seam): `authorize()`, `schedule(_:)`, `pending()`, `cancel(id:)`. Two
  implementations — `AlarmKitScheduler` (iOS 26.1 — the alert-only presentation initialiser is new there; 26.0 falls back to the notification — `AlarmManager.shared`, a fixed-date schedule, an
  alert-only presentation so no widget extension is required) and `NotificationAlarmScheduler`
  (the old path, moved out of the tool). `AlarmSchedulers.realAlarm` is nil where AlarmKit is not
  available, which sends the tool straight to the notification.
- **`AlarmBackendChoice.decide(authorization:)`** (pure): authorized → AlarmKit; denied → the
  notification with `permissionDenied`; unavailable → the notification with `unavailable`. An
  AlarmKit refusal after authorization (`maximumLimitReached`, an error) → `schedulingFailed`.
- **`AlarmTool`** takes both backends (tests inject fakes and a fixed "now"); `resolveDate` is
  pure. `Wording`: a real alarm is described as ringing "like a Clock alarm, even on silent, with a
  Stop button"; the fallback says it is a notification, that it will not sound on silent, and why;
  both end with "It is NOT an alarm in the iPhone's Clock app and never appears there", which the
  tool's description carries too, with "never say it is in the Clock app" and the Clock app / Siri
  route for a wearer who wants one there.
- **`AlarmLabelStore`**: AlarmKit's `Alarm` carries no title, so labels are kept by id in
  `UserDefaults` for `list`, pruned to the alarms still scheduled.
- **`NSAlarmKitUsageDescription`** in `Info.plist` (AlarmKit refuses to schedule without it);
  `AlarmToolTests` guards it.

## Cancel one, repeat, check (2026-12-31)

**The fault.** `cancel` was handled as `cancel_all`: "cancel my 7 am alarm" cleared every alarm the
app had, and answered "Cancelled 3 alarms." Found by reading the code. The tool also said an alarm
was set as soon as the system took the request, without looking at whether it was there.

- **Cancel one.** `AlarmSelection` (pure) picks the alarm from a time, a label, a day or the days it
  repeats on. One match is cancelled. Several are read out and asked about; none is said, with what
  is set. The same alarm set twice goes whole. `cancel_all` still clears them all. The reply names
  what went and how many are left, after looking again; one the system would not cancel is said to
  still ring.
- **One day of a repeating alarm** cannot be skipped (AlarmKit has no exception dates), so "cancel
  tomorrow's" on one that repeats is asked about and never takes the whole alarm with it.
- **Repeat.** `AlarmRepeat` (pure) reads "every day", "weekdays", "weekends", names and ranges of
  days. Anything else ("every other day", "monthly") sets nothing and asks. On AlarmKit it is the
  system's own weekly schedule, so it rings without the app. The notification fallback is one
  repeating notification a day, or one for each weekday, read back as one alarm.
- **Check it is set.** After scheduling, the alarms are read back, up to three times, and the new
  one has to be there for the time and days asked for. Missing: it is taken back and the
  notification is used; if that is missing too, the reply is that no alarm is set. Unreadable: the
  reply says it was accepted and could not be checked. Alarms that cannot be read are never "No
  alarms set".
- **Dates.** "2 January" asked for on 31 December was set for the January just gone; it is now the
  next one. A date that cannot be read, or that has passed, is said instead of being taken as today.

## Not built

- Asking again until the wearer says it is done (owner, 2026-12-31: not yet).

- A countdown presentation (the Live Activity on the lock screen before the alarm) — it requires
  the widget extension to render `AlarmAttributes` and is a separate piece of work.
- Moving `set_timer` to AlarmKit's timer form.
