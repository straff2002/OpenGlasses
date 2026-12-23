# Plan OO — Choose Your Own Sounds (a set, or your own sound, for each moment of a conversation)

**Status:** 🚧 P0, P1 and recording a sound (P2) built 2026-12-23. A different set for each mode is not built.
Checked on a Mac outside the app: the core, the recorder's logic and the service's sound code run their tests
there, and the screens were type-checked against stand-ins. Not yet compiled as the app, and nothing has been
heard on a phone or glasses. See "Built" below.
**Origin:** a tester's feedback, passed on by the owner 2026-12-23: let people set their own wake-up,
listening, processing and answer sounds.
**Track:** consumer. Phone first; the glasses only play the result.
**Related:** Plan [ON](ON-go-to-sleep-and-wake-up.md) (the sleep sound), Plan
[OJ](OJ-your-own-character.md) (the wearer's own pictures, whose store this follows), Plan
[FF](FF-blind-assistant-readiness.md) (the sounds a blind wearer learns), Plan
[LA](LA-quiet-after-actions.md) (the done tone).

## Outcome

- Voice & Triggers › **Sounds** in Settings lists each moment with its sound, a play button and a
  choice.
- A few built-in sets change all of them at once.
- Any moment can use a sound from Files, or one recorded there and then.
- The sounds that warn of a problem never change.

## What is there today (`main` @ `05975a4f8`)

| Moment | Sound | Can be changed? |
|---|---|---|
| Listening starts (wake phrase or a press) | Rising pair, 740 → 1109 Hz, 0.18 s (`ListeningCuePolicy.start`) | No |
| Your words are taken | Falling pair, 698 → 554 Hz, 0.18 s (`ListeningCuePolicy.end`) | No |
| Working on it | Soft pad, 1.2 s, replayed every 2 s (`ThinkingSoundVoicing`) | On or off |
| The answer starts | None | — |
| Conversation over | Falling pair, 440 → 330 Hz | No |

- Waking and listening are one moment: the tone plays once the conversation mic is live, and means "talk now".
- Every sound is made in code. The app ships no audio files.
- **Recording starts as the listening sound starts**, not after it. A long sound would play over the wearer's
  first words and be picked up by the phone's own microphone.
- **On a hands-free Bluetooth link only about 300–3400 Hz gets through.** The pad has a second voicing for it,
  after the first was heard as a buzz on glasses. An imported sound will meet the same link.
- `playAcknowledgmentTone()` is also the shutter sound for "take a picture" and the chime before an agent's
  message. Those two must not turn into the wearer's wake sound.

## Design

1. **Five moments, one type.** `ConversationSound`: `listening`, `heard`, `working`, `answer`, `ended`, plus
   `asleep` when Plan ON lands. Each resolves to a built-in sound, the wearer's own, or none.
2. **The default is today's sounds, exactly.** Answer stays silent unless chosen. Nobody hears a change until
   they make one.
3. **Warning sounds are fixed:** link lost, connection back, failed, photo taken, glasses connected, done, and
   the temple-tap sounds. A wearer who navigates by sound has learned them, and one of them imitated by
   accident would mislead. The screen says which are fixed and plays them. The photo and agent-message uses of
   the listening tone get their own calls first, sounding as they do now.
4. **Length limits, by what each moment can bear.**

   | Moment | Longest | Why |
   |---|---|---|
   | Listening | 0.6 s | The wearer is about to speak, and the mic is open |
   | Heard | 1 s | The working sound follows |
   | Working | 8 s, repeated | Stops the instant the answer is ready |
   | Answer | 1 s | The reply waits for it |
   | Ended, asleep | 3 s | Nothing follows |

   A longer file is not refused: the wearer picks which part to keep.
5. **Made even on import.** A chosen file is decoded once, cut, mixed to mono, given a short fade at each end
   and set to the level of the built-in sound for that moment, then stored in the app's own format. The
   original isn't kept. A file that can't be read says so.
6. **Checked for the glasses.** On import, the share of the sound inside 300–3400 Hz is measured. Too little,
   and the row says "Mostly low notes: you may not hear this on glasses." Over a hands-free link the built-in
   sound is played for that moment instead, so a cue is never lost.
7. **Told apart.** If listening and heard are given the same sound, the screen says they will sound the same.
   It's allowed.
8. **Never in the way.** A missing or damaged file falls back to the built-in sound. The answer sound plays
   only before a spoken reply, once, never before an alert, and not when Quiet After Actions replaced the
   reply with its own tone.
9. **Kept on this phone.** `SoundStore` follows `CharacterStore`: a small index and one file per sound, in
   `DataStoreRegistry`, deleted with everything else, in no log, report or model request. A recording may hold
   a voice, so it is treated as one.
10. **One place plays them.** The conversation's calls in `TextToSpeechService` go through a
    `ConversationSoundPlayer` that asks the resolver; the players still go through `TonePlayerKeeper`. The
    working sound keeps its own player, because it repeats.

### Built-in sets

Standard (today's), **Soft** (lower, slower attack), **Bright** (higher, shorter) and **Wood** (struck notes).
All made in code, all inside the call band, each keeping the rule that listening rises and heard falls. The
names say how they sound.

## Built (2026-12-23)

`Services/Audio/ConversationSounds/` holds the core; `SoundsSettingsView` and `MomentSoundView` are the screens.

- **One call.** `TextToSpeechService.playConversationSound(_:)` plays a moment. With nothing chosen it calls the
  function that always played it, so the standard sounds are the same samples. `startThinkingSound()` asks for
  the working sound.
- **Fixed sounds.** The photo and an agent's message have `playShutterTone()` and `playAgentMessageChime()`. A test
  reads the source and fails if a fixed sound looks at the wearer's choices.
- **Longer sounds are waited for.** The end-of-conversation hand-back, "Resuming…" and the repeat of the working
  sound stretch to fit. A conversation begun during a long ended sound keeps its microphone. With the standard
  sounds each wait is the one it was.
- **The store.** `SoundStore`, registered as `conversationSounds`; one own sound a moment, no file names kept, in
  the phone's backup like the character. Reset All Sounds deletes it all.

Where it differs from the design above, or settles something the design left open:

- Answer stays silent when a set is chosen, not only by default. It sounds only when it is chosen itself.
- Choosing a set keeps a moment's own sound and keeps a moment that is off. A moment given another set's sound
  follows the new set.
- On a hands-free link, and when a file is missing, the sound that plays instead is the chosen set's, which may
  not be the standard one.
- "Too little" inside 300–3400 Hz is less than a fifth of the sound's energy. It is measured after the cut.
- Working has no Off of its own: the Thinking Sound switch is that.
- An own working sound is played as quietly as the standard pad, which is very quiet.
- A file is read for its first two minutes.

Owed:

- CI, a Release build, the phone and glasses checks below, and the catalog sync for the new wording.
- A different set for each mode (P2's other half).
- With the listening or heard sound off, VoiceOver says nothing in its place. It never has, because the sound
  was always there.
- A long ended sound holds back the wake phrase until it finishes: up to 3 s, where it was 0.3 s.
- In Push-to-Talk the ended sound can still be playing when a quick reply begins.

## Phases

- **P0, headless.** `ConversationSound`, the resolver, the sets, the import maths (cut, level, fade, band
  share) on samples, `SoundStore`, and the photo and agent chimes split off.
- **P1, the screen.** Sounds in Voice & Triggers with sets, play buttons, on or off per moment and the answer
  sound; the Thinking Sound switch moves here, with its setting kept. Import from Files, with the cut chosen
  on a waveform. All with VoiceOver, larger text and spoken names for the sets.
- **P2.** Recording a sound in the app, and a different set for each mode, if wanted.

## Tests

- Resolver: every moment by default, by set, own, off, missing file, hands-free link with a low sound.
- Sets: each sound inside the length limits and the call band; listening rises and heard falls; none shares a
  contour and pitch with a warning sound.
- Import maths on made-up samples: silence, a loud file, a quiet one, stereo, 8 kHz and 48 kHz, too long.
- A guard that a warning sound never reads the resolver, and that the photo and agent chimes don't.
- `DataStoreRegistry` and erase tests for the new store.

## Check on a phone and glasses

- Each set on the phone's speaker, on glasses at call quality and at full quality.
- The listening sound at 0.6 s, phone on a table: the first word of a question is still heard, and the sound
  itself doesn't turn up in the transcript.
- The answer sound's delay before the first word of a streamed reply.

## Decisions taken (owner, 2026-12-23, all as recommended)

1. **Sets first, or your own sounds in the same release?** Recommended: both in P1. The feedback asked for own
   sounds, and the sets alone don't answer it.
2. **An answer sound, off by default?** Recommended: yes. It adds up to a second before every reply.
3. **Which sounds are fixed?** Recommended: the list in design 3.
4. **Does a photo keep today's sound whatever the wearer picks?** Recommended: yes. People nearby may be
   relying on it.
5. **An ordinary section, or under Experimental?** Recommended: ordinary. Nothing changes until it is used.

## Not in this plan

- Sharing or downloading sound sets. Imported sounds may belong to someone else.
- Changing the assistant's voice, which Settings already does.
