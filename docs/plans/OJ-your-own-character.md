# Plan OJ — Your Own Character (a Memoji or sticker for each mood)

**Status:** 🚧 P0 and P1 written 2026-12-20: `CharacterMood`, `CharacterMotion`, `CharacterStickerImage` and
`CharacterStore`, the Character screen and the session card. Not yet seen on a phone. The glasses display's
part of P2 written 2026-12-28 (`CharacterOnLens`), not yet seen on glasses. The rest of P2 (Lock Screen,
Dynamic Island, watch) and P3 not started. All three decisions taken as recommended by the owner 2026-12-20 (see *Decisions taken*).
It is an experimental feature (owner, 2026-12-20): Look & Feel › Experimental, with a switch that starts
on since 2026-12-27 (owner; nothing shows until a sticker is added), read through Plan [OI](OI-experimental-sections-and-the-meta-review-build.md)'s policy.
**Track:** Personalisation. Every build, including the phone-only store build: it uses Apple's
public text and photo APIs and nothing from Meta's SDK.
**Comes from:** the owner, 2026-12-20. Drawn characters were tried and turned down as not detailed
enough. The owner asked for the wearer's own Memoji, one for each mood, with more added as needed
and a choice of how it moves.
**Related:** [Plan FE](FE-agent-voice-reliability-and-feedback.md) (the voice visuals and the assistant's chosen name),
[Plan LC](LC-the-lens-made-ready.md) (`HUDPicture` on the lens), [Plan CS](CS-standalone-watch-client.md)
(the watch).

## Outcome

1. **The wearer picks a sticker for each mood.** In **Settings → Look & Feel → Experimental → Character** they tap a
   mood, such as Listening, then tap one of their Memoji stickers in the emoji keyboard, or choose a
   picture from Photos. Genmoji, pet cut-outs and any other sticker work the same way.
2. **One sticker is enough to start.** A mood with no sticker of its own uses the Ready one, and its
   movement shows the difference.
3. **They add more as needed, in two ways.** A mood can hold several stickers, and the app varies
   them. Further moods, such as Good morning or Something went wrong, can be added from a list.
4. **They choose how it moves.** Still, Gentle or Lively for the whole character, and a different
   movement for any one mood if they want it.
5. **It shows what the app is doing, and nothing else.** A mood is a fact about the app. It never
   claims to know how the wearer feels.

Off until the wearer adds a sticker. With none, every screen looks as it does today.

## What we know (tested on the owner's iPhone, 2026-12-20)

A throwaway app recorded what arrives:

| Route | What arrived | Use |
|---|---|---|
| Sticker from the emoji keyboard, in a text view with `supportsAdaptiveImageGlyph = true` | `NSAdaptiveImageGlyph`: one 320 × 320 HEIC, see-through background, about 13 KB | Main route |
| Picture from Photos | 421 × 421 PNG, see-through background | Second route |
| The wearer's contact card | 420 × 420 PNG with its background | Not used |
| The same keyboard tap with adaptive glyphs off | Nothing recorded; not known whether it was tried | Not used |
| A saved Memoji video | Not tried | P3 |

- **Only one sticker was tried.** It was described as "Emoji", so the app can't read a pose from it
  and the wearer assigns each one.
- **320 pixels is sharp to about 107 pt** on a 3× phone. Larger than that it looks soft.
- **Apple's animated Memoji can't be used.** The public SDK has no Memoji API; the Mac login
  animation comes from a private framework (AvatarKit).
- **The simulator offers no Memoji**, so the sticker tap itself is always a phone check.

## What exists (checked 2026-12-20 on origin/main 7cad1c2f6)

- `VoiceVisualState` (`VoiceWaveline.swift`) has idle, listening, thinking and speaking, with a pure
  `from(…)` that fuses the signals. Speaking wins over thinking, then listening.
- `ToolConfirmationCoordinator.pending` is set while something waits for the wearer's yes.
- The session card (`StatusIndicator`) already has a 52 pt round status
  tile showing the logo or a symbol, inside a ring that shows the glasses' battery.
- The Live Activity picks one symbol per state (`GlassesActivityWidget.statusIcon(for:)`). The app
  and the widget share the `group.com.openglasses.app` group.
- The watch shows listening and processing from `WatchConnectivityService`. The phone sends it state
  through `updateApplicationContext`, which is size-limited, and sends it no files today.
- The lens draws pictures as `HUDPicture`. Dark pixels are clear on it.
- Nothing in the app reads `NSAdaptiveImageGlyph` yet.

## Design

### 1. Moods

Six are always listed:

| Mood | When it shows |
|---|---|
| Ready | Waiting for the wearer |
| Listening | The mic is open for a turn |
| Thinking | Working on a reply |
| Speaking | A reply is playing |
| Needs your OK | A confirmation is waiting |
| Offline | It can't answer: no connection and no on-phone model |

These can be added from a list. Each one uses something the app already knows:

| Extra mood | When it shows | Falls back to |
|---|---|---|
| Good morning | The first ten minutes of the day's use, before noon | Ready |
| Something went wrong | The app is showing a problem | Ready |
| Resting | Paused while the glasses are off | Ready |
| On the way | Walking directions are running | Ready |
| Muted | The mic is muted | Ready |

`CharacterMoodResolver` is pure: signals in, one mood out. The order is Needs your OK, Speaking,
Thinking, Listening, Something went wrong, Offline, Muted, Resting, On the way, Good morning, Ready. An
extra mood the wearer never added is passed over. A mood with no sticker follows its fallback, so the resolver never returns a picture
that isn't there. **All done** and **Working on it** were drafted and left out: the app has no one signal
that means either, and a guess would be wrong in front of the wearer.

### 2. Several stickers in a mood

The sticker is chosen when a mood begins and stays until that mood ends, so it never changes
mid-sentence. The next time, it is one the mood didn't show last. Up to eight per mood.

### 3. Movement

| Choice | What it does |
|---|---|
| Still | No movement; the sticker changes with the mood |
| Gentle (default) | Slow breathing, a small lean to listen, a light bob while speaking |
| Lively | Larger movement, and a hop for Needs your OK |

- **For one mood:** "Same as the character" (default), or Breathe, Lean, Bob, Hop, Sway or Still.
- **Try it:** the screen plays the chosen mood large enough to judge, and the wearer can step through
  every mood.
- **Reduce Motion** always means Still, and the screen says so.
- `CharacterMotion` is a pure function from (movement, strength, time, voice level) to scale, angle
  and offset, so it is tested without a screen. Speaking follows the playback level that already
  drives the wave.
- Movement runs only while the character is on screen, and stops in Low Power Mode.

### 4. Where it shows

| Place | What it shows |
|---|---|
| Phone, session card | The character in the status tile, moving. The battery ring and the status words stay |
| Lock Screen and Dynamic Island | The sticker for the state, still, in place of the symbol |
| Watch | The sticker for the state, still |
| Glasses display | Off by default. A small still above "Listening" or "Thinking" |

- **It is never the only signal.** The words and the mic button stay, and VoiceOver reads the status,
  not the sticker.
- **It isn't a button.** The mic stays the one thing to press.
- **Hidden on a job:** Field Assist and clinic use keep today's symbols.
- **Live Activity:** the app writes small copies (120 px) into the shared group, and the state carries
  a short key, never the picture.
- **Watch:** copies go by `WCSession.transferFile`, only when the set changes. Until they arrive the
  watch shows its symbols.
- **Lens:** Plan LC's measurements apply; dark hair and outlines drop out, so a light edge is needed.
  Unchecked on real glasses.
  - **As built (2026-12-28).** `CharacterOnLens` picks the sticker by the session card's rules and
    `CharacterLensStill` draws it 144 px tall at the left of a black (clear) strip, with a 4 px light edge. A
    photo is round. It is chosen once as each card goes up and kept for every redraw of that card.
  - **The switch** is **Show on Glasses Display** on the Character screen, off by default, and listed only
    while the glasses display is on. It needs the character switched on too.
  - **The cost:** a frame with a picture waits a second before the next (`HUDSendPacer.pictureGap`, 0.4 s
    for text), so the live words follow about once a second. After a slow or failed picture the sticker
    stays off for 30 s, as the turn arrow does.
  - **Owed on glasses:** whether the edge reads against a real background, the size, and whether the
    slower words bother the wearer.

### 5. Keeping the pictures

- `CharacterStore` keeps each picture as a PNG, with one small index of moods, order and
  movement. Pictures are decoded once, capped at 1024 px, and written again without their metadata.
- A sticker can be a likeness of the wearer. It is registered in `DataStoreRegistry` with a delete-all,
  and **Remove character** deletes every copy, including those in the shared group and on the watch.
- Pictures never go to a model, a log, a support report or any service. The support report may say
  how many moods have a sticker.

### 6. Wording and Apple's terms

The app calls the feature **Character** and offers "a sticker". It may say "such as your Memoji" in
help text. Avenkin ships no Memoji, and none appear in our screenshots, website or advertising.
Apple's iOS 27 licence allows Memoji in a person's own use of the software and rules out commercial
use, so the line is that the wearer brings their own to their own phone.

## Phases

- **P0 — headless core.** `CharacterMood`, `CharacterMoodResolver`, sticker rotation,
  `CharacterMotion` and `CharacterStore` with its registry entry.
- **P1 — the phone.** The Character screen (moods, several stickers, add a mood, movement, try it)
  and the session card. Owed: a phone pass with at least six different Memoji.
- **P2 — other screens.** Lock Screen, Dynamic Island and watch, then the glasses display.
- **P3 — clips, only if a test looks good.** The wearer records a short Memoji clip in Messages, saves
  it to Photos and picks it for a mood. The app removes the background and loops it. First measure
  the cut-out's quality, time and storage on a phone.

P0 and P1 can be one PR. P2 and P3 are one each.

## Tests

- Every mood resolves, in the order above; every missing sticker ends at a real picture, or at
  today's symbol when there are none.
- A sticker never changes inside one mood and never repeats back to back when there are two or more.
- Reduce Motion gives Still for every choice; every movement stays finite and inside its tile.
- A bad, huge or animated file is refused without losing the sticker already there.
- Remove character leaves no file in the app or the shared group.
- On the lens: a black sticker still has a light edge, any shape stays inside the strip, the sticker stays
  the same for a whole card, and the fullest Listening card fits.
- With no stickers, the session card and the Live Activity match today's.
- The Character screen passes the accessibility audit at the largest text sizes.

## Decisions taken (owner, 2026-12-20)

1. **One character for the whole app**, not one per persona. A character per persona can follow, using
   the same store.
2. **Session card only; not large on the main screen.** A 320-pixel sticker is soft when large, and the
   conversation needs the space.
3. **Moods the wearer names themselves, such as Gym, come later.** The app needs something to tell it
   when to show one; a Shortcuts action, "Show mood", would do it.
