# Plan OF — A Pocket Controller, and One Map of What Every Button Does

**Status:** 🚧 P0 merged 2026-12-22 and P1 2026-12-23. The Buttons and Gestures screen was checked in
the simulator on 2026-12-23, which found two faults, fixed in a follow-up (*After the simulator
check*). Owed: the catalog strings and P2, the pass with real controllers. No real controller has
been tried yet. See *P0 as built* and *P1 as built*.
Drafted 2026-12-18; all six decisions taken as recommended by the owner the same day (see *Decisions
taken*).
**Track:** Input and accessibility. Every build, including the phone-only store build: the controller
lane uses Apple's public GameController framework and nothing from Meta's SDK.
**Comes from:** the owner, 2026-12-18, after a survey of other smart-glasses platforms. Several of
them treat small Bluetooth controllers (a thumb-sized gamepad, a ring, a watch) as first-class input,
and they let the wearer remap every gesture through one layer.
**Related:** [Plan GJ](GJ-remappable-temple-gestures.md) (temple taps: the action list, resolver,
earcons and dispatcher this plan reuses), [Plan CH](CH-media-button-trigger.md) (the Now Playing claim that
carries temple taps), [Plan MZ](MZ-smart-ring.md) §8 (ring clench → action, the shape this plan generalises),
[Plan OD](OD-capture-button-to-talk.md) (capture button, flagged), [Plan MU](MU-the-lens-read-at-work.md)
§7 (band swipes on the page view, flagged), [Plan KP](KP-answers-you-can-act-on.md) (answer card pages),
[Plan FF](FF-blind-assistant-readiness.md) (lifecycle earcons), [Plan CS](CS-standalone-watch-client.md)
(the watch).

## Outcome

1. **A controller does what a temple tap does.** The wearer pairs a small Bluetooth controller in
   iOS Settings. That can be a gamepad iOS recognises, or a pad in keyboard mode. Avenkin sees it, names
   it, and gives each button an action from the list temple taps already use: start talking, talk about
   what I see, hang up, mute, next or previous page, save Instant Replay, a Quick Action, and the rest.
   It works with gloves on and with no glasses. A bench- or dash-mounted phone works too.
2. **While something has pages, the arrows turn them.** An answer card, the page view and the
   teleprompter take left and right (and up and down where they scroll) while they are open. When they
   close, the buttons go back to their everyday actions.
3. **One screen says what every input does.** **Buttons and Gestures** lists every input the app
   hears: temple taps, the ring's clench, controller buttons, and on flagged builds the capture button
   and band swipes. Each row shows its action and its rules. One map sits behind them, rather than four
   separate stores with four sets of rules.

**What it cannot do, said plainly in the app:** iOS hands game-controller and keyboard input only to
the app on screen. The SDK header says `GCController.shouldMonitorBackgroundEvents` "is ignored" on
iOS. So a controller works while Avenkin is open, and does nothing with the phone locked or in a
pocket. A plain Bluetooth media remote is different. Its play, pause, next and previous keys reach
Avenkin in the background the same way temple taps do, through the Now Playing claim. The app cannot
tell them from the glasses' taps (decision 3).

## What exists (checked 2026-12-18 on origin/main ce96ed6ba)

- **The action list is shared already.** `TempleAction` (16 cases, including `quickAction(id)`) is
  the vocabulary. `TempleActionResolver` decides what an action means now: start, interrupt a reply,
  or ignore while thinking. `TempleGestureDispatcher.carryOut` performs it with `TempleEarcon`.
- **Each source has its own map, store and rules.**
  - Temple taps: `TempleGestureMap` / `TempleGestureMapStore`, one key per tap count, with AVRCP
    commands decoded through `TempleCalibration`. The settings are in `TempleTapSettingsView` under
    Voice & Triggers.
  - Ring: `RingTriggerSetting` plus `RingTriggerEngine`, a single or double clench. Camera actions
    need a double. It uses `TriggerGate`'s 2 s debounce and suppression while the assistant is
    listening, speaking or in a live session, and `RingBackgroundListenGate` refuses a microphone turn
    from the background with a notification. The settings are in `RingSettingsView` under Devices &
    Privacy.
  - Capture button: `CaptureButtonGesture` and `CaptureButtonTalkService`, flagged builds only.
  - Band: `LensBandNav`, left and right on the page view only, flagged builds only.
  - Phone: `AlternativeTrigger`. Only shake is implemented, and volume is never offered.
- **No controller code.** Nothing imports `GameController`.
- **Paging is addressable.** `TempleAction.answerNextPage` / `answerPreviousPage` exist (KP),
  `LensBandPageAction` drives the page view, and `TeleprompterCommand` drives the teleprompter.

## Design

### 1. One binding type over the existing stores

- `InputSource`: `templeTaps`, `ring`, `controller`, `captureButton`, `band`.
- `InputGesture`: a source-qualified gesture, persisted as a stable string.
  - Temple taps: `tap1`, `tap2`, `tap3`.
  - Ring: `clench`, `doubleClench`.
  - Controller: `press(<element>)` and `hold(<element>)`.
  - Capture button: `short`, `double`.
  - Band: `left`, `right`.
- `InputBindingMap` answers `(source, gesture, context) → TempleAction`. It is pure.
- **No data migration.** The temple tap and ring keys stay where they are. The map reads and writes
  through them, and only the controller gets new keys. An unknown persisted value reads as `.nothing`,
  as `TempleAction` already does.

### 2. Shared rules, one engine

`RingTriggerEngine` becomes `InputTriggerEngine` with a per-source policy, and the ring keeps its exact
behaviour. Its tests move unchanged and must stay green. The policy covers three things:

- **A deliberate gesture for the camera.** Photo, recording and talk-about-what-I-see need a double
  clench on the ring and a hold on a controller (decision 1). So does a Quick Action that takes a
  picture or records.
- **`TriggerGate`'s debounce and suppression.**
- **The background microphone gate.** On a controller it can never fire, because there is no
  background input. It stays in the engine for the media-remote path.

### 3. Context: what has the arrows right now

`InputContext` is `.anywhere` or `.paging(.answerCard / .lensPage / .teleprompter)`. A surface that is
open claims its context. Bindings scoped to that context win, and everything else falls through to
`.anywhere`. When the surface closes it releases the claim, and the newest claim wins. These are the
defaults while paging:

- Left and right turn the page.
- Up and down scroll where the surface scrolls.
- The everyday "talk" button keeps talking.

The same claim later lets the flagged band swipes route through this map instead of `LensBandNav`
alone. That move is not part of this plan.

### 4. The controller source

- **`ControllerInputSource`** watches `GCControllerDidConnect` / `GCKeyboardDidConnect` and their
  disconnects. It reads buttons, the d-pad and keyboard keys through `GCDevicePhysicalInput`
  value-changed handlers and emits raw `ControllerPress(element, phase, at)`. Analog sticks and
  triggers are ignored in this plan.
- **`ControllerGestureDecoder`** (pure) turns presses into `press` (released under 0.5 s) or `hold`
  (0.5 s or longer, fired at the threshold rather than on release). It drops a release with no press,
  key repeats, and a second press of the same element within 150 ms.
- **Keyboard-mode pads** arrive as `GCKeyboard` keys: arrows, space, return, page up and down, and
  letters. While any text field in the app is first responder, every key goes to the field and none
  is read as a binding. A pad in keyboard mode must never trigger an action while the wearer is
  typing a note.
- **Elements, not devices.** Bindings are keyed by the element's role (`buttonA`, `buttonB`,
  `dpadLeft`, `leftShoulder`, `menu`, key code), so the defaults fit any pad. The device's product
  name and category are shown and reported, and its identifier is never stored.
- **Everyday defaults** (decision 5):

  | Input | Action |
  |---|---|
  | A / space / return | Start talking |
  | B | Hang up |
  | Hold A | Talk about what I see |
  | X | Mute or unmute the mic |
  | Y | Save Instant Replay |
  | Left / right | Previous / next page while paging, nothing otherwise |
  | Menu | Today's cards |

- **A media key from a pad** that also sends media keys arrives on both paths. Inside 300 ms the
  controller path wins and the media path drops it, so one press never fires twice.

### 5. On screen only, and the screen stays honest

- **The card says so.** The connected-controller card says "Works while Avenkin is open on screen."
  The Buttons and Gestures screen says it again above the controller rows.
- **Keep the screen on.** This toggle is off by default (decision 2). While a controller is connected
  and Avenkin is in front, the screen stays on (`isIdleTimerDisabled`). The toggle lets go when the
  controller disconnects or the app leaves the front.
- **The first press after the app comes back to the front is acted on.** Nothing is buffered across
  the background.

### 6. Media remotes in the pocket

No new code. The temple tap screen and the help text say that a Bluetooth media remote's play, pause,
next and previous keys count as one, two and three taps (decision 3). The support report already
carries the temple tap decisions.

### 7. Buttons and Gestures

- **The screen.** One list, grouped by source. Each row shows its gesture, its action picker (the
  existing picker with Quick Actions) and its rule, for example "Needs a hold: takes a picture".
- **Glasses rows.** Temple taps, and on flagged builds the capture button and band, appear in a
  Glasses group, and only when a glasses family is chosen ([Plan OC](OC-glasses-family-choice.md)). Glasses-only settings stay out of
  general settings.
- **Where it sits.** It is a row in Voice & Triggers beside Temple Taps (decision 4). Ring and
  controller pairing stay in Devices & Privacy.
- **Test mode.** "Press a button to see what it does" speaks or shows the gesture's name and its
  action without carrying it out, as temple taps' test mode does.
- **Support report.** Lines for each connected controller (category, product name, element count),
  the bindings in persisted form, and the last ten engine decisions (fired, or the reason it was
  ignored).

## Phases (P0 and P1 are a PR each)

- **P0, the headless core:**
  - `InputSource`, `InputGesture`, `InputBindingMap`, `InputContext` with its claim stack, and
    `ControllerGestureDecoder`.
  - `InputTriggerEngine` with the ring's policy moved in unchanged.
  - About 20 new tests: decoder timing and repeats, unknown values read as nothing, context
    precedence and release, camera actions needing a hold, the 300 ms media de-duplication, the text
    field guard, and the ring's existing tests passing untouched.
- **P1, wiring and screens:**
  - `ControllerInputSource`, and claims from the answer card, page view and teleprompter.
  - The Buttons and Gestures screen, test mode, the keep-on toggle, the support report lines, and
    VoiceOver labels and hints on every new control.
  - Catalog strings in their own commit.
  - The full suite, a Release build and the phone-only CI job green.
- **P2, the device pass (owed after merge):**
  - Pair three kinds of controller: one iOS lists as a gamepad, a pad in keyboard mode, and a cheap
    media remote.
  - Confirm input arrives only in the foreground, and that nothing arrives locked or backgrounded.
  - Measure press-to-earcon latency.
  - Check what a pad that sleeps does with the press that wakes it.
  - Check the screen-on battery cost over an hour.
  - Check whether iOS Switch Control, when the wearer has it on, takes the pad's buttons before the
    app sees them.
  - Check that Return in a text field never starts Avenkin listening, on a real keyboard.

## P0 as built (2026-12-22)

In `Services/Triggers/`: `InputTriggerEngine.swift`, `ControllerGesture.swift` and
`InputBindingMap.swift`, with a test class each. `RingTriggerEngine` is now the shared engine behind
the ring's clench classifier, and `RingTriggerTests` is unchanged. Where the design left a choice, or
the code needed a different one:

- **`InputSource` is `InputBindingSource`.** Meta's Inputs module has an `InputSource`, which the
  flagged build uses by that name; an app type would have shadowed it there.
- **A controller isn't suppressed during a conversation, and has no 2 s debounce.** Under the ring's
  rules Hang up and Mute would be ignored exactly when they are wanted, and pages could turn only once
  every two seconds. The decoder's 150 ms rule drops repeats, and `TempleActionResolver` decides what a
  press means mid-conversation, as it does for a temple tap.
- **A hold with no action of its own does what the press does.** So a camera action given to a button
  is taken by holding that button, and a button held a moment too long still works. A hold the wearer
  sets to Nothing stays nothing.
- **An unassigned key is silent.** A keyboard-mode pad has many keys with no action, and a refusal
  tone for each would be noise.
- **Paging is its own answer, not a `TempleAction`.** The map returns either an action or a page
  command for the open surface. "Next page of an answer" means the answer card alone, and nothing in
  the action list scrolls. Page up and page down turn pages as the arrows do. An open surface wins over
  an action the wearer gave an arrow.
- **The controller's choices are one settings entry** holding only what the wearer chose, so a
  changed default reaches everyone who never chose. Entries this build can't read are kept.
- **A media key that arrives before its press** has already acted, so the press is dropped instead.
  P1 must give both paths the same clock, and ask only for buttons that do something there (`binds`).
- **The background microphone gate stays in `RingTriggerRunner`,** unchanged. A controller has no
  background input, and media remotes arrive as temple taps.

## P1 as built (2026-12-22)

In `Services/Triggers/`: `ControllerInputSource.swift` (the only file that imports GameController),
`ControllerInputService.swift`, `InputGestureCopy.swift` and `TextEntryMonitor.swift`. The app side is
`App/AppState+ControllerInput.swift`, the screen `App/Views/ButtonsAndGesturesView.swift`. Where it
differs from the design, or the design left a choice:

- **All keyboards are one.** iOS joins every connected keyboard into one, and can't tell a pad in
  keyboard mode from a keyboard. The screen says "Keyboard, or a controller in keyboard mode". With
  the defaults, Space or Return on any connected keyboard starts Avenkin listening when no text field
  is open. The wearer can set either to Nothing.
- **A key with no action is never kept or logged.** Otherwise the ledger would hold what was typed.
  Test mode keeps the keys it hears in memory, so the screen can offer a row for each.
- **A keyboard's name is not shown or reported.** It is often its owner's name.
- **Just after a text field closes still counts as typing,** for 0.4 s, because the Return that closed
  it can arrive after the field has gone.
- **The page view turns through the band's own path.** Left and right share its one-send-at-a-time
  gate, but aren't counted as swipes in the report. Up and down move a zoomed page as the spoken words
  do. An answer card takes left and right only.
- **The teleprompter plays no tone,** since the wearer is reading aloud to people.
- **Four features now share one hold on the screen** (`ScreenAwakeHolds`). Captions, model downloads
  and job recordings each wrote iOS's flag themselves, and one ending could undo another. A test fails
  on any other writer.
- **Ring and glasses rows are the same settings** as on their own screens, and disabled there when
  their own switch is off. The band's are listed, not chosen.
- **`GCSupportsControllerUserInteraction` is not set.** Apple's page describes a store badge and
  remapping in iOS Settings, and nothing there says input needs it. P2 confirms that.

## After the simulator check (2026-12-23)

- **A Quick Action that takes a picture or records needs the deliberate gesture too.** The rule looked
  only at the built-in actions, so one like Describe or Record ran on a short press or a single
  clench, while the screen said a press never takes a picture. `QuickAction.takesPictureOrRecords`
  decides: Take Photo, Photo + Prompt, Record Meeting, and the job tiles whose tool takes the photo.
  What a wearer's own text prompt or Shortcut leads to can't be known, so those run on a press.
- **The rules say "takes a picture or records",** since a meeting recording uses no camera.
- **The capture button and band rows are listed only for Meta glasses.** They showed for any family.
- **Not seen in the simulator:** the screen with no controller connected, the keyboard row and what
  Test Buttons shows after a press. P2 covers them.

## Decisions taken (owner, 2026-12-18, as recommended)

1. **The camera on a controller needs a hold.** A single press is too easy in a pocket or with
   gloves.
2. **Keep the screen on is a toggle, off by default.**
3. **Media remotes are named in the help text** as acting like temple taps.
4. **Buttons and Gestures sits in Voice & Triggers,** beside Temple Taps. Since then
   [Plan OI](OI-experimental-sections-and-the-meta-review-build.md) has moved Temple Taps to Glasses › Experimental, so its rows
   appear on this screen only in a build with our experiments, and only where Advanced would be shown.
5. **The default bindings are the ones in §4.**
6. **The phone-only store build includes it.** It needs no glasses and uses a public framework.

## Risks

- **Foreground only.** This is the main limit, and the copy carries it. If wearers expect pocket use,
  the media-remote path is the answer, with its limits.
- **Keyboard-mode keys reaching text fields.** The first-responder guard covers this and has its own
  test.
- **Switch Control and other accessibility features** may consume controller input first. Found in P2,
  and if so it is documented rather than fought.
- **Pads that sleep after a few idle minutes** may lose the waking press. Found in P2. If so, the card
  says the first press wakes the pad.
- **Double fires** from pads that send both gamepad and media events. The 300 ms rule covers it, and
  P2 checks it on hardware.

## Out of scope

- Reflashing controller firmware, or any vendor app or SDK.
- Multi-press combos and sequences beyond press and hold.
- Analog sticks, triggers, the mouse, and air-mouse pointing.
- Controller haptics and lights.
- The watch as a gesture source (Plan CS keeps its own buttons).
- Moving the flagged band and capture button off their own handling. They are listed on the screen,
  and their behaviour is unchanged.
- Head gestures. Meta's stable SDK exposes no motion data.
