# Plan PC — Car Reminders ("when I get out of the car, remind me to take the parcel in")

**Status:** 🚧 P0 + P1 built 2026-12-28 (one PR). A real drive is owed, with CarPlay and with plain
Bluetooth. String-catalog sync owed.
**Related:** Plan [GH](GH-parking-memory.md) (its CarPlay signal), Plan [OW](OW-a-catalogue-of-shortcuts.md)
(ready-made Shortcuts), Plan [LE](LE-evening-check-in.md).

## Trigger

A reminder at a time or a place does not cover the moment people forget things: getting out of the car.
Apple's Reminders app can do it, but its public API offers apps only arriving and leaving, so the
assistant could not set one.

## What it does

- "When I get out of the car, remind me to…", "next time I'm in the car…", "every time I leave the car…".
- Said once by default, or every time when asked for. Spoken, shown on the lens, and always left as a
  notification, because with the app not open nothing may be able to speak. Never spoken through the
  phone's own speaker unless Speaker Mode is on (2026-12-29, owner). Several due together are said and
  shown as one line, since a second would cut off the first (2026-12-30).
- Asked, listed and removed by voice (`car_reminder`).

## How the app hears about the car

One event with a direction, from either of two places:

1. **A Shortcuts automation** for CarPlay, or for the car's Bluetooth, that runs "Tell Avenkin About the
   Car". iOS runs it whether or not Avenkin is open, and it covers cars without CarPlay. The wearer sets
   it up once for each direction.
2. **Avenkin's own CarPlay screen** connecting or disconnecting. It needs no setup, but Plan GH still has
   not confirmed that it connects unless Avenkin is opened on the car's display.

Until the phone has heard about a direction once, a new reminder for it comes with how to set that up. The
assistant does not promise one it may never hear about.

## Design

- **A drop is not the end of a drive.** Getting out waits 8 seconds, and is forgotten if the car comes back.
- **Two reports are one moment.** A once-only reminder is removed as it is said. A repeating one keeps
  10 minutes between runs, which never holds back a different reminder.
- **The words stay on the phone,** in the app's preferences, 20 at most.

## Phases

- **P0** `CarReminderBook`: what is due, pure. Built.
- **P1** `CarReminderService`, the `car_reminder` tool and `CarEventIntent`. Built.
- **P2** A ready-made Shortcut holding both triggers, so there is nothing to build by hand. Needs a look at
  how Shortcuts stores a CarPlay trigger, and a phone to add it on.

## Owed on a phone

- The automation running with the phone locked and Avenkin not open, for CarPlay and for Bluetooth.
- Whether the reminder is spoken in that case, or only notified.
- A connection that drops mid-drive.
