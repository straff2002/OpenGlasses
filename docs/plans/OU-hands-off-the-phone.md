# Plan OU — Hands Off the Phone (start, stop, the camera and the live mode, by voice or from the glasses)

**Status:** 🚧 P0 and P1 built 2026-12-28 (PR in review). Nothing run on a phone or glasses. P2 to P4 not
started. Drafted 2026-12-24; decisions taken 2026-12-24, all as recommended.
**Track:** Live conversations, every build. The glasses inputs follow the builds that already have them.
**Comes from:** a blind tester's report, 2026-12-24: can a live conversation and its camera be started
and stopped by voice or from the glasses?
**Related:** [Plan FF](FF-blind-assistant-readiness.md) (one activation owner, the audible lifecycle),
[Plan GJ](GJ-remappable-temple-gestures.md) (temple taps), [Plan OD](OD-capture-button-to-talk.md)
(the capture button), [Plan OF](OF-pocket-controller-and-one-input-map.md) (one input map),
[Plan ON](ON-go-to-sleep-and-wake-up.md) (sleep and wake), [Plan OO](OO-choose-your-own-sounds.md)
(the sounds for each moment), Plan OT (the phone locked), Plan OV (the same phrases in the wearer's
language), Plan OR (the live modes this plan starts by name).

## Outcome

A wearer never has to touch the phone to run a live conversation. By voice they can start one, start
one in a named live mode, change the live mode, turn the camera off and on, ask whether the camera is
on, end the conversation and go back to ordinary voice. The glasses inputs that exist can do the same
for the camera. Every one of these answers with a sound, for every wearer, and a refusal says why.

## What exists (checked 2026-12-24, `main` @ `fa5790dd8`)

Read in code. The table is how it stood before P1; "Start a live conversation" and "Start in a named live
mode" now work by voice in ordinary mode. Re-read on 2026-12-28 at `61890f7f6`, with these corrections:

- There are twelve live modes, not the six with a Siri action: Plan OR added the four watch modes, and
  Interpreter and Golf Caddy have none.
- Phrases for captions, live hints and talk-through were also matched before the model by then, in
  eighteen languages. They belong to a tier that counts only as everything that was said, and the live
  phrases joined it.
- With no live mode selected there is no single "selected live engine". The model list's live model comes
  first, then the older Gemini and OpenAI entries.
- An ending with a sound of its own existed in three cases: sleep's yawn, the glasses' link-lost cue, and
  the spoken lines for a lost connection and a used-up daily allowance. The new cue leaves those alone.

| Action | Voice, ordinary mode | Voice, in a conversation | Temple tap | Capture button, controller | Siri, Action Button |
|---|---|---|---|---|---|
| Start a live conversation | no | n/a | yes, if a live mode is already selected | same | yes |
| Stop it | n/a | yes: goodbye, or "go to sleep" | yes | controller; capture if reassigned | toggle only |
| Start in a named live mode | no | n/a | no | no | yes, six of them |
| Change live mode | n/a | no | no | no | yes, restarts |
| Camera on | no | no | no | no | no |
| Camera off | no | no | no | no | no |
| "Is the camera on?" | no | the model knows only how it started | no | no | no |
| Back to ordinary voice | n/a | no | no | no | yes ("Ask Avenkin") |

**Details that matter.**
- The spoken commands the app matches before the model are stop, goodbye, photo and sleep. None
  starts a live conversation. `LiveActivationSource.wakeWord` exists and nothing uses it.
- **A dead end.** After a live conversation ends by voice, the app stays in the live mode, where the
  wake listener is not running. There is then no spoken way to start again or to leave.
- Temple taps are off by default and only in experimental builds. The capture button is in flagged
  builds only. The ring can start a conversation and cannot end one.
- The camera belongs to the session: it is claimed at the start and released at the end. The phone's
  live camera button starts it and never stops it. Audio-Only Mode applies from the next start.
- A camera start counted as the wearer's own may open Meta AI to ask for permission. Asked for by
  voice, that would open another app on a phone in a pocket.
- **Sounds.** With Blind Assistant selected, a start has a tone and "Ready. I'm listening." No ending
  has a cue, and with Blind Assistant selected VoiceOver's "session ended" is suppressed too. So an
  ending by Siri, the Action Button or the idle timer is silent. Without Blind Assistant, starts and
  ends are announced only to VoiceOver. A failed start sets an on-screen message.
- The "Run action" Shortcut answers "Live session started." without looking at whether it did.

## Design

### 1. One resolver for every trigger

A pure `LiveControl` takes a request (start, start in a mode, change mode, camera on, camera off,
camera status, end, back to ordinary voice), the current state (mode, session, camera readiness,
permission, asleep) and where it came from, and returns an effect and the line to say. Voice, taps,
the controller and Shortcuts all go through it, so they cannot drift apart. Effects run through the
activation owner Plan FF built.

### 2. By voice, in ordinary mode

- **Phrases the app matches itself**, with no model round trip: "start a live conversation", and
  "start" followed by a live mode's name. They join the existing command parser and come from Plan OV's
  table, so they exist in the wearer's language.
- **A tool for everything else**: `live_conversation` (start, with an optional live mode), so "can you
  watch what I'm doing" works without a fixed phrase. It ends the turn and starts the conversation on
  the selected live engine.
- **The wake phrase in a live mode.** With a live mode selected and no conversation running, the wake
  listener runs as it does in ordinary mode, and the wake phrase starts a conversation. This closes the
  dead end. It respects push to talk and sleep exactly as ordinary mode does.

### 3. By voice, in a conversation

One tool, `live_control`, declared to every live engine, with a single action field: camera on,
camera off, camera status, change live mode, end, back to ordinary voice. One tool instead of five
keeps the declaration small on the engines whose instructions and tools share a tight budget.

- **Camera off** stops the stream and keeps the conversation. The session remembers the wearer turned
  it off, so recovery does not bring it back, and the capture light goes out.
- **Camera on** restarts it. If Meta AI has not allowed camera access, it refuses in words and says to
  allow it in the app on the phone. It never opens another app from a voice request.
- **Camera status** answers from the camera's real phase and, when there are no pictures, the reason
  the session already holds.
- **Change live mode** restarts the conversation under the new mode, as the picker does.
- **Back to ordinary voice** ends the conversation and switches mode, and the wake listener starts.

The transcript backstop that today catches a goodbye the model missed is extended to "camera off",
since that one is about privacy and should not depend on the model choosing a tool.

### 4. From the glasses

- One new action in the shared list, **Live camera on or off**, available to temple taps, the capture
  button, the controller and the ring through the one input map. It answers with the existing accept
  and refuse tones and a line when refused.
- The ring's suppression inside a conversation is lifted for hang up only, so what starts a
  conversation can end it.

### 5. From Siri and Shortcuts

- **Stop live conversation**, which only stops. Today there is only a toggle.
- **Turn the live camera on** and **off**.
- Every live Shortcut answers with what actually happened.
- The toggle's title stops naming one engine. Its type name stays, so saved Shortcuts keep working.

### 6. A sound for every wearer

- A new lifecycle notice for an ending: a falling tone and "Conversation ended."
- When a start, an end or a camera change did not come from the screen, the tone and the line play
  whatever live mode is selected, not only with Blind Assistant. They use the wearer's chosen sounds.
- A start that fails by voice, tap or Shortcut is spoken, not only shown.
- The phone's live camera button becomes a toggle.

## Phases

| Phase | What | PR |
|---|---|---|
| P0 | `LiveControl` and its lines, the phrase matching, the ending notice and cue policy; all pure | 🚧 built, in review |
| P1 | Voice in ordinary mode, the wake phrase in a live mode, the ending cue, spoken start failures | 🚧 with P0 |
| P2 | `live_control` in a conversation, camera off that stays off, the camera-off backstop | one |
| P3 | The glasses action, the ring's hang up, the Shortcuts, the camera button as a toggle | one |
| P4 | Device pass: each row of the table by each route, phone in a pocket | docs |

### What P0 and P1 settled

- **A start that fails goes back to ordinary voice** when that is where it was asked for. Left in the live
  mode with no signal, the wake phrase would only fail again.
- **The wake phrase in a live mode starts the mode that is selected.** A persona's own wake phrase does
  not switch to that persona there; personas belong to ordinary turns.
- **The assistant's tool starts nothing itself.** It says the start was asked for, the reply is heard, the
  turn closes and then the conversation starts. If that fails the app says so, not the model. Work that
  runs by itself, such as a scheduled task, is refused: no one is there who asked.
- **One gate keeps the listener and a conversation apart** (`LiveListenerPolicy`), asked before every
  listener start, whoever wants one. A conversation has the microphone from when it is asked for until it
  has ended, a reconnect included.
- **VoiceOver's "session ended" is no longer withheld because Blind Assistant is selected.** It is withheld
  when something else tells that ending.
- **The ending is told by the app, not by the audible lifecycle's queue**, which belongs to a running
  session and is empty once it has ended.
- **Taking the glasses off or pressing Disconnect** ends a conversation without "Conversation ended.", as
  the glasses' own cue already decides what is said about that.

## Tests

- `LiveControl`: every request against every state, including asleep, no live model, no glasses,
  camera permission missing, and the request arriving twice.
- A voice or tap camera start never returns an effect that leaves the app.
- Camera off survives a reconnect and a stream recovery; the next conversation starts with it on.
- The wake phrase in a live mode starts a conversation, and does not when push to talk is on or the
  assistant is asleep.
- Every ending has a cue; no ending has two.
- The tool is declared on every engine, and the prompt names it only where it is declared.
- Every live Shortcut's answer matches the activation outcome.

## Check on a phone

Phone locked in a pocket, glasses on. Start by the wake phrase, ask it to turn the camera off (the
light goes out), ask whether the camera is on, turn it on, change to Reading Assistant, say goodbye,
start again by the wake phrase, go back to ordinary voice. Each step is heard.

## Decisions taken (owner, 2026-12-24, as recommended)

1. **The wake listener runs in a live mode when no conversation is running.** It costs what it costs in
   ordinary mode, and without it a wearer who says goodbye is stranded.
2. **Camera off keeps the conversation going.** Ending the conversation is what exists today.
3. **Every wearer hears a sound for a start or an end that did not come from the screen**, whatever
   live mode is selected.
4. **"Camera off" is also matched from the transcript**, as the one command besides goodbye that does
   not depend on the model choosing a tool.
5. **Ordinary mode gets both fixed phrases and a tool**: phrases for speed and a poor network, the
   tool for natural wording.

## Not in this plan

- The live modes themselves and speaking without being asked (Plan OR).
- Whether a start works on a locked phone (Plan OT measures it).
- The phrases in other languages (Plan OV; this plan's phrases go into its table).
- New glasses inputs. This plan adds one action to the inputs that exist.
