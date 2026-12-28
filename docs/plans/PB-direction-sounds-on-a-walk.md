# Plan PB — Direction Sounds on a Walk (a short sound shows which way the route goes, between the spoken turns)

**Status:** 🚧 P0 + P1 built 2026-12-28 (one PR). Off by default. A real walk is owed before the
default is discussed.
**Extends:** Plan [CA](CA-walking-navigation.md) (walking navigation), whose status lists a heading
cue as deferred.
**Related:** Plan [J](J-low-vision-navigation.md) (hazards; separate, and this plan does not touch
it), Plan [IY](IY-landmark-directions.md) (what stands on the corner), Plan
[FB](FB-scan-assist.md) (its sounds are reminders and are never steered to one ear).

## Trigger

Between two spoken turns a wearer who cannot see the street hears nothing for minutes. If they drift
onto the wrong path, the first they hear of it is "Rerouting", at least 30 m later.

## What it does

While a route is running, a short sound every few seconds shows which way the path goes:

| Direction | Sound | Side |
|---|---|---|
| Straight on (within 30°) | one note | both |
| Left | two falling notes | left |
| Right | two rising notes | right |
| Behind (beyond 135°) | three low notes | both |

Every 5 s on the right way, every 3 s off it, at once (1.5 s apart at least) when it changes.

## Design

- **It follows the walk, not the face.** The app has no reading of which way the head is turned: the
  glasses' motion readings are an experimental API that may not be in a store build, and the
  phone's compass says how the pocket is turned. GPS course is the way the wearer is moving, which
  is what they need corrected. The settings text says so.
- **It aims along the path,** 20 m ahead of the wearer on the current leg, not at the next turn.
  Aiming at the turn would lead across a road or through a building on a bend.
- **Side and pattern both carry the direction.** With the glasses' microphone in use Bluetooth
  carries one channel, so left and right sound the same; the pattern still tells them apart. The
  side is made by loudness alone, so nothing cancels when a route adds the channels together.
- **It says nothing rather than guess:** standing still, no fix for 6 s, a fix worse than 25 m, a
  course worse than 40°, or within 10 m of the turn, where the spoken cue has already said it.
- **It never competes:** quiet while anything is being said, while the wearer is being listened to,
  while an answer is being worked out, and during a live conversation.
- **It makes no claim about safety.** The settings text says it knows nothing about traffic,
  crossings or anything in the way.

## Phases

| Phase | What | Status |
|---|---|---|
| P0 | `DirectionSound`, `DirectionSoundGuide`, `DirectionSoundPacer`, `DirectionSoundWave`, the geometry | ✅ Built, headless |
| P1 | `DirectionSoundService`, fed by `WalkingRouteService`; "Direction Sounds" in Navigation settings | ✅ Built, headless |
| P2 | A real walk, below | Owed |
| P3 | "Hear the sounds" in settings, so the four can be learned before a walk | Not built. The two settings strings were translated into all 21 languages on 2026-12-28, read by no native speaker |

### P2 · The walk

1. A route with a bend and two turns, glasses on, microphone off, then on: are left and right still
   told apart?
2. Tall buildings: how often it goes quiet, and whether it is ever confidently wrong.
3. Leave the path on purpose: how long until the sound says so, against "Rerouting".
4. With the phone locked in a pocket: whether fixes and sounds keep coming.
5. Twenty minutes of it: is 5 s too often?

## Not in scope

- Full 3D sound. Without head direction it would point the wrong way each time the head turned.
- Crossings, obstacles and anything the camera sees.
- Cycling and driving.
