# Plan ON — Go to Sleep, Wake Up (the wake phrase alone stops starting conversations until you say "wake up")

**Status:** 🚧 P0, P1 and P2 built 2026-12-23 on one branch. Decisions taken the same day as recommended,
except the yawn (decision 3). Run so far, on a Mac and outside the app: the policy, phrase, parser, matcher,
sound-file and source-guard tests. Owed: CI (nothing here has been compiled as the app yet), a Release build,
the phone checks below, and the string catalogs' sync.
**Origin:** a tester's feedback, passed on by the owner 2026-12-23: at home, the app should be told to go
to sleep, yawn, and then need "wake up" after the wake phrase before it answers again.
**Track:** consumer. Phone first; works with or without glasses.
**Related:** Plan [GU](GU-wake-word-audio-and-power.md) (where the idle listener waits), Plan
[FE](FE-agent-voice-reliability-and-feedback.md) P3 (stop and barge-in), Plan [OO](OO-choose-your-own-sounds.md) (the wearer's own sounds, the
sleep sound included).

## Outcome

- "Go to sleep" ends the conversation, plays a yawn, and the app is asleep.
- Asleep, the wake phrase by itself does nothing: no sound, no mic hand-off, no conversation.
- The wake phrase followed by "wake up" wakes the app and starts listening. So does anything pressed.
- The phone always shows when the app is asleep, and one tap wakes it.

## What is there today (`main` @ `05975a4f8`)

- `"go to sleep"` is one of `VoiceCommandParser`'s goodbye phrases. The app says "Goodbye!", plays the
  falling pair and re-arms the wake word, so the next wake phrase starts a conversation, whoever says it.
- **The phrase is matched too loosely.** A goodbye only has to end the utterance, outside a short list of
  question openings. Run through today's parser, "my son won't go to sleep", "why won't he go to sleep" and
  "what time should I go to sleep" all count as goodbyes, so they end the conversation unanswered. Harmless enough as a goodbye; not once it silences the app. P0 fixes it.
- The one way to stop the wake phrase is the master switch, Listen for Wake Phrase (Settings, Lock Screen,
  Control Center, the widget, Siri). It closes the microphone, so no spoken phrase of ours can undo it.
- `WakeWordService` acts on the first partial result that holds a wake phrase, and `WakePhraseMatcher.Match`
  does not say where in the transcript the phrase was.
- "Sleep" already means something else here: `GlassesSleepPolicy` and **Sleep When Quiet, Even While Worn**
  are about releasing the glasses' microphone.

## Design

1. **Asleep is not off.** Hearing "wake up" needs the microphone, so the idle listener runs exactly as it
   does awake, on the same mic, at the same battery cost. Sleep prevents accidental starts. It is not a
   privacy switch, and the app says so wherever it explains sleep, pointing to Listen for Wake Phrase for
   that. Nothing heard while asleep is kept, sent or logged beyond what the idle listener does today.
2. **One pure policy, `AssistantSleepPolicy`.** State is `awake` or `asleep(since:)`. It takes the
   transcript's tokens and the wake phrase's position and answers `startConversation`, `wake` or `ignore`.
   The name keeps clear of `GlassesSleepPolicy`.
3. **"Wake up" must come straight after the wake phrase**, in the same breath or after a short pause (the
   recogniser's transcript keeps growing, so the policy looks again at each partial). "Hey Avenkin, wake me
   up at seven" and "wake up" said to somebody else are ignored. `WakePhraseMatcher.Match` gains the matched
   token range, for all three kinds of match.
4. **Any mode's wake phrase wakes the app**, and the conversation opens in that mode, as it does awake.
5. **Waking goes straight to listening.** The listening sound is the confirmation; no second step.
6. **Going to sleep is strict.** The utterance must be the command: "go to sleep", optionally with the
   assistant's name, "now", "please" or "okay" around it. Anything longer goes to the model.
7. **It says how to wake it.** The first three times: the yawn, then "Say 'Hey Avenkin, wake up' when you
   need me", with the wearer's own wake phrase. After that, the yawn alone. With VoiceOver on, always both.
8. **Pressing something always wakes it:** the mic button, Action Button, a temple tap, a controller, the
   watch, the widget, CarPlay, Siri's Ask. All come through `handleWakeWordDetected(manual: true)` or a live
   session start; a test lists the entry points so a new one can't skip it. Shake is the exception, since it
   happens by accident: asleep, it is ignored. It passes `manual: true` today like the rest, so it needs
   telling apart first.
9. **It lasts.** The state survives a relaunch, or a restart overnight would wake the app by itself. Switching
   Listen for Wake Phrase off and on again starts awake.
10. **What carries on:** alarms, timers, reminders, directions, captions, recordings and anything else the
    wearer started. Sleep is about starting a conversation, not about silence. "Stop" still stops a reply
    that is being spoken.
11. **Where it does not apply.** In Push-to-Talk Mode there is no wake phrase to ignore, so "go to sleep" just
    ends the conversation. In a live session it ends the session, then sleeps.
    The model may end the session itself (`end_live_session`), so sleep is read from the wearer's own words,
    not from the model's call. During Blind Assistant it asks nothing extra, but design 7's
    line is always spoken.

### What the wearer sees

- The home screen's status line reads **Asleep**, with "Say 'Hey Avenkin, wake up' or tap the mic."
- The Live Activity and the watch show the same word. The widget's listening switch stays on, because the
  microphone is.
- Under Listen for Wake Phrase in Voice & Triggers, one line on what "go to sleep" does, and a Wake Up button
  while asleep.
- `AppHelpLibrary` gets an entry, so "how do I stop you listening at home?" gives both answers: sleep, and
  the switch that closes the microphone.

### Languages

The goodbye phrases are English only. Sleep and wake phrases come from one table, keyed by the recogniser's
language: English and Chinese (both scripts) in P1, since shipped modes already have Chinese wake phrases, the
other interface languages in P2. Where the table has no phrase, going to sleep is offered on the phone only
and any wake phrase wakes the app, so nobody can be locked out by a phrase the recogniser can't hear. Chinese
transcripts can hold both phrases in one token, so the position is measured in characters there.

### As built, where it differs from the design

- **In a live mode, asleep, only a press wakes it.** Nothing listens for the wake phrase while a live mode is
  selected, so the status line and the spoken line say to tap the mic there. Asleep, a live session the app
  starts by itself (Blind Assistant on opening, the signal returning) doesn't start.
- **Going to sleep from the button or Siri doesn't speak design 7's line**, with VoiceOver or without. The
  listener is already open then and would hear its own wake phrase. The screen shows the words; VoiceOver
  reads "Asleep. Tap the mic to wake it." instead, on the card too.
- **"Wake up" also counts in English in every language.** In a language with no phrase, the button still puts
  it to sleep and the wake phrase alone wakes it.
- **An announcement that would open the microphone for an answer** is still spoken asleep, but the microphone
  isn't opened.
- **"Start Listening" wakes it too**, from Siri, the widget or a control: asked to listen, it listens.

## Phases

- **P0, headless.** `AssistantSleepPolicy`, the matched range on `WakePhraseMatcher.Match`, `sleep` as its own
  `VoiceCommandParser` command with the strict rule, and the loose "go to sleep" goodbye removed. Until P1 the
  command still just ends the conversation, so P0 changes nothing except the false goodbyes.
- **P1, wired.** The wake listener, the stored state, every manual entry point, the status line, Live
  Activity, watch, settings line and help entry. The yawn (decision 3).
- **P2.** Phrases for the other interface languages; "Go to Sleep" and "Wake Up" as Siri and Shortcuts
  actions, so a wearer can have the app sleep when they get home.

## Tests

- Policy: asleep with the phrase alone, phrase then "wake up" in one partial and across several, "wake me
  up", "wake up" before or without the phrase, a fuzzy and an embedded match, two modes' phrases.
- Parser: "go to sleep", "okay go to sleep now", "Avenkin, go to sleep" are commands; "my son won't go to
  sleep", "why won't he go to sleep", "what time should I go to sleep" and "tell me a story to go to sleep"
  are not.
- State: relaunch, the master switch off and on, Push-to-Talk Mode, a live session.
- A source guard over the manual entry points.

## Check on a phone

- Asleep for an evening beside a television: count the starts, and compare with the evening before awake.
- "Hey Avenkin… wake up" with a one-second pause, on the phone's mic across a room and on the glasses' mic.
- The phone locked, asleep for over an hour, then woken by voice.

## Decisions taken (owner, 2026-12-23, as recommended except 3)

1. **Does "go to sleep" always mean this, or only once switched on?** Recommended: always. It is what the
   words say, and design 7 tells people who used it as a goodbye. "Goodbye" and "that's all" stay as they are.
2. **The wake phrase alone, asleep: silence, or a small sound?** Recommended: silence. A sound each time the
   television says something close is the annoyance being fixed.
3. **The yawn.** The app makes every other sound in code; a yawn can't be made that way and sound right. The
   owner chose a recording (2026-12-23) in place of recording one: "Yawn (Male)" by DrFortyseven, freesound.org
   sound 240139, Creative Commons 0 (public domain), trimmed to one yawn and levelled
   (`Resources/Sounds/sleep-yawn.wav`). A slow falling tone made in code plays if the file can't be read.
4. **Do alerts still speak while asleep?** Recommended: yes (design 10), with the quiet already available from
   each alert's own setting.
5. **Shake while asleep.** Recommended: ignored (design 8).

## Not in this plan

- Sleeping by itself at a time or place. P2's Shortcuts actions do that without a schedule of our own.
- Telling the wearer's voice from others'. Meta's policy does not allow identifying people by voice.
