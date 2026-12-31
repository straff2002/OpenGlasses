# Plan PH — One Recordings Library (record on the phone, the watch or in another app, and ask Avenkin about it)

**Status:** 🚧 Drafted 2026-12-29. P0, P1 and P2 merged 2026-12-30 (PR 1684) with unit tests, not tried on
a phone. P3 (record on the watch by hand) built 2026-12-30, not merged and never run on a real watch: it
stays a draft until the check in § "What only a real watch can settle". P4 (Automatic) is not built and
waits for its battery check. The owner asked for the library, for the watch as a source, and for a manual or automatic choice on the watch. Six decisions
open (§ Decisions); P0 follows the recommendation in 5.
**Track:** everyone. Nothing here needs the glasses.
**Builds on:**
- `RecordedSessionStore`, `SessionRecorderController`, `RecordingTranscriber`, `RecordingsView`.
- `ConversationRecallCoordinator` and `RecallService`: the in-memory index behind `brain` `recall`.
- `SpeechAnalyzerCaptionEngine` (Plan [MX](MX-whole-meeting-captions.md)): long-form, on-device speech.
- `WatchConnectivityManager` and `WatchConnectivityService`.

**Changes a rule in:** Plan [NX](NX-ask-about-any-day.md), "No recording of the day". That stays true of
captions, ambient audio and Memory Rewind. P4 here adds one exception, which the wearer turns on.

---

## Why

A recording is useful when you can find the sentence you need. Today a recording is a file with a wall
of text beside it, and Avenkin can't answer from it. Checked against `main` on 2026-12-29, by reading
the code:

1. **A recording started by voice is lost to the wearer.** `audio_recording` saves the `.m4a` and says
   "Audio saved to…", but only `SessionRecorderController` adds to `RecordedSessionStore`, and only the
   Recordings screen uses that controller. The file isn't listed, and Documents isn't shown in Files.
   The transcript survives only as the first 2,000 characters of the reply. The remote-invoke start and
   stop have the same gap.
2. **The transcript has no times.** `RecordedSession.transcript` is one string, so a line can't be played.
3. **Nothing searches recordings.** The screen has no search, and `recall` reads conversations only.
4. **Nothing can be brought in.** `RecordingTranscriber` already takes any file, but no screen offers it one.
5. **The watch can't record.** It dictates a question; its Transcribe button uses the phone's microphone.

## What it does

One list, whatever made the recording. Each one is transcribed, searchable, playable from a line, and
something Avenkin can answer from.

> "What did the plumber say about the valve?"
>
> "In Tuesday's recording, at 14 minutes: the valve is seized and the part takes three days."

| Source | How it starts |
|---|---|
| Phone or glasses microphone | The Recordings button, or by voice |
| Another app | Import in Recordings, or share the audio file to Avenkin |
| Watch, manual | Record on the watch; stops when the wearer stops it |
| Watch, automatic | Turned on in the watch app; records until turned off (P4) |

---

## Phases

### P0 — Every recording is listed

**Built 2026-12-29; not compiled locally, not tried on a phone.** The one place is
`AudioRecordingService.stopRecording()`, which hands each finished recording to
`SessionRecorderController` once. A recording that couldn't be moved into Recordings counts as not saved.
Recovery also runs when Recordings opens, because the list can't be read at launch if the phone is locked
in Medical Compliance mode. It leaves out a file with no audio in it.

- Filing moves to one place that every stop goes through: voice, the Recordings button, remote invoke
  and stop-all. Each adds exactly one `RecordedSession` with its transcript.
- At launch, an `OG_Audio_*.m4a` in `Documents/Recordings` that no session names is added to the list,
  dated from its file name and left untranscribed until asked. This recovers what was lost to (1).
  Files belonging to other features are not touched.
- The spoken reply says the recording is in Recordings, not a file name.

### P1 — Times, search, play from a line, import

**Built 2026-12-29; not compiled locally, not tried on a phone.** Apple's transcriber is used only when
its model for the language is already on the phone; otherwise the model is asked for in the background and
SenseVoice runs this time. A long turn by one speaker is split every 20 seconds or so, so its lines have
useful times. A line longer than 25 seconds shows its whole span. **To check on a phone:** speed and
accuracy on an hour of audio, and transcribing a file while live captions run.

- `RecordedSession` gains optional `lines` (start, end, text, speaker number) and `source`. Files written
  before this decode unchanged.
- Transcription order: Deepgram when the wearer opted in, as today; then Apple's on-device long-form
  transcriber, which needs no model download; then SenseVoice. All three keep their times. SenseVoice's
  are as coarse as its 30-second pieces, and the screen doesn't pretend otherwise.
- Search in Recordings, over titles and transcripts, ignoring case and accents. A result opens at its line.
- Tapping a line plays from it. VoiceOver reads the line, then its time.
- Import takes audio only, copies the file in, and shows a plain reason when a file can't be read. The
  original is never changed.

### P2 — Avenkin answers from recordings

**Built 2026-12-29; not compiled locally, not tried on a phone.** A row is at most 500 characters and one
minute. The link to the recording is a button under the reply, for up to three places the answer names. A
reply given in a live voice mode names the recording but has no button. A transcript made without times
opens at the start.

- Each recording adds rows to the recall index: runs of lines up to a fixed length, role `recording`,
  dated by when they were said. The index stays in memory and is destroyed on lock, as now.
- Deleting a recording, or erasing its data, removes its rows at once.
- The answer names the recording and the time, and the citation opens it there.
- A transcript is what other people said. It is given to the model marked as quoted material, never as
  instructions, and a recording never writes a memory by itself.
- Summarising sends excerpts to the wearer's chosen model, as recall does today. Medical Compliance
  mode keeps its existing routing.

### P3 — Record on the watch, manually

- A Record button in the watch app, working with the phone out of reach. A Stop button, the elapsed
  time and a red mark show while it runs, with a tap on the wrist at start and stop.
- Audio is AAC, written in short pieces so a crash or an empty battery loses at most the last piece.
- Pieces go to the phone with `transferFile`, which carries on when the phone is back in reach. The
  watch deletes a piece only after the phone confirms it has it. The phone joins pieces by recording id
  and sequence number; repeated or out-of-order pieces are harmless.
- A call, Siri or low storage ends or pauses the recording, and the watch says so.

As built:

- `WatchRecorder` and `WatchPieceWriter` (watch): 16 kHz one-channel AAC, a new piece every 30 seconds
  with nothing lost between them. Record sits under Ask; while it runs, the mark, the time and Stop are at
  the top of the screen. An interruption pauses it. It carries on by itself if watchOS allows, and
  otherwise shows Resume. Under 50 MB free, it stops and says why.
- `WatchRecordingWire` and `WatchRecordingOutbox` (shared code, so both are unit-tested): what the two
  send each other, and the watch's store of what the phone hasn't confirmed. Pieces go while it is still
  recording. After a crash the whole pieces are kept and the recording is ended.
- `WatchRecordingInbox`, `WatchRecordingJoiner` and `WatchRecordingReceiver` (phone): pieces are stored
  before the receipt is sent, joined once all have come, then listed and transcribed as any other
  recording is. Everything the inbox knows is in its file names, so a piece can arrive while the phone is
  locked in Medical Compliance mode; it is joined after the unlock.
- Recordings shows what is still arriving. If nothing more has come for an hour, the wearer can add what
  has arrived without the rest. The app never does that by itself.
- Not built: starting it from a complication or by voice, and stopping it for a private conversation.

### P4 — Automatic on the watch

- **Record on the watch: Manual or Automatic. Manual is the default.**
- Automatic is turned on in the watch app and starts there. watchOS only lets a background session begin
  while the app is on screen, so Avenkin can't start it by itself after a restart or an interruption.
  When it has stopped, the watch says so and one tap resumes it. It never claims to be on when it isn't.
- Silence is dropped on the watch, so storage and transfer go on speech.
- Automatic recordings appear as one entry for each day, and are deleted after a set number of days
  unless the wearer keeps one.
- **Limits:** the watch's own microphone only, never the glasses'. Off in Medical Compliance mode.
  Paused for a private conversation. An organisation can turn it off. No telling people apart by voice,
  beyond "Speaker 1, Speaker 2" within one recording when the wearer has opted in to that.
- **People nearby:** turning it on explains, once, that others will be recorded, that the law on this
  differs by place, and that the wearer should tell them. The recording mark stays on the watch app and
  the complication the whole time, with Pause one tap away.

## What only a real watch can settle

Before P3 leaves draft: does recording continue with the wrist down and the screen off, for 10 and 60
minutes? Apple's documentation describes the audio background mode for playback. Before P4 is built:
battery used per hour over a working day, and what happens after a call, Siri, a workout and charging.
If a full day isn't practical, P4 ships with a time limit that it states.

## Decisions for the owner

1. **What Automatic means.** *Recommended: records through the day once turned on.* The other reading is
   that manual recordings are sent to the phone by themselves; P3 does that anyway.
2. **How long automatic recordings are kept.** *Recommended: 7 days*, as kept captions are.
3. **Hours for Automatic.** *Recommended: none in the first version*; Pause and off are enough.
4. **Automatic during a job.** *Recommended: off while a Field Assist job is open*, since jobs have their
   own recording and a customer present.
5. **Recovered recordings.** *Recommended: list them at launch, transcribe on request.*
6. **Free or paid.** *Recommended: P0 to P3 free*; decide P4 after its battery check.

## Not in this plan

- Automatic recording from the glasses or phone microphone.
- Naming speakers by voice.
- Sharing recordings between people, or syncing them between phones.
- Ranking within recall (Plan [FI](FI-memory-retrieval-relevance.md)) or its date words (Plan NX).
