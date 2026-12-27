# Plan OQ — GPT-Live Connection (OpenAI's live conversations, with the glasses camera as video)

**Status:** 🚧 P0 to P3 built and merged 2026-12-24 (PR 1554), on the recommended answer to each of
the ten decisions below; the owner asked for every piece to be in the build a tester gets. All of it
sits behind "OpenAI GPT-Live models" under Experimental, on by default since 2026-12-27 (owner, before any
run; decision 7 is replaced) and absent from the store build. CI compiled it and passed the unit tests. Nothing has been run: not against OpenAI with a
real key, not on glasses, not as a local build. The tester's steps are in
[gpt-live-validation.md](../gpt-live-validation.md). The four watch presets are kept in this
connection's own code for now and are treated as Blind Assistant (its prompt contract, its reply
check and its spoken cues); they fold into Plan [OR](OR-watch-modes-and-unasked-speech.md)'s watch
modes once that lands. Its 56 strings are in the catalog in 15 languages (2026-12-25). Owed: every
check under "Owed checks" and a Release build.
**Origin:** a blind TestFlight tester on Ray-Ban Meta asked whether `gpt-live-1.2` is supported; the
owner asked for the plan and the build, 2026-12-24.
**Related:** Plan [FF](FF-blind-assistant-readiness.md) (blind wearers; the covering plan), Plan
[KA](KA-model-kinds-across-providers.md) (which model can do which job), Plan
[CP](CP-outbound-frame-privacy.md) (the blur relay), Plan [BD](BD-realtime-session-resilience.md)
(reconnecting), Plan [HY](HY-live-session-hygiene.md) and Plan [NH](NH-daily-allowance-and-standard-subscription.md) (how long
a live session may run), Plan [OI](OI-experimental-sections-and-the-meta-review-build.md) (the switch).

## Outcome

A wearer with an OpenAI API key chooses `gpt-live-1.2` for the Live role. The conversation is full
duplex: the model listens while it speaks. The glasses camera goes to it as a video track, in place
of today's one still a second, and a preset can tell it what to watch for and when to speak without
being asked. The tester's five hands-free modes become live presets (see **The five modes**).

Today the model list shows `gpt-live-…` as "Needs a connection the app doesn't have yet". That stays
true until P1 has passed with a real key.

## What is there today (`main` @ `fa5790dd8`, build 897)

- Live engines: OpenAI Realtime (`gpt-realtime…` over the realtime socket), Gemini Live, Qwen and
  Doubao. All share `RealtimeSessionManager`: the phone captures microphone PCM, sends it on a
  socket, plays PCM back, and pushes about one JPEG a second (`FrameThrottler`). The model speaks
  when asked.
- `ModelTransport.canUse` gives OpenAI the Live role only for ids containing `realtime`. Tests pin
  `gpt-live-1` as `.needsConnection`; the realtime socket refused it with the owner's key on
  2026-10-30 (`invalid_model`).
- Live presets are `LiveAIMode` (Standard, Museum Guide, Blind Assistant, Reading Assistant and
  others). The blind rules are composed by `BlindAssistanceContract.composeLiveInstruction`.
- WebRTC is already linked for Field Assist's expert stream (`WebRTCPeerTransport`). No new SDK.
- A ChatGPT sign-in cannot reach live voice. This needs an OpenAI API key model.

## What OpenAI's documentation says (read in full 2026-12-24)

The model page, the WebRTC, session, delegation, prompting, WebSocket, cost and server-control
guides, and the API reference for `POST /live/sessions`. Where this corrects what we believed
before, it says so.

- **Models.** The reference lists `gpt-live-1.2` and `gpt-live-1.1`. Only 1.2 takes video.
  `gpt-live-1` appears in the prompting guide with a different delegation wording; it is not in the
  reference's list. Endpoint: `v1/live/sessions`. `v1/realtime` does not serve these models.
- **Starting a session.** The client makes an SDP offer (microphone audio, a send-only video
  transceiver, a data channel labelled `oai-events`), waits for ICE gathering, and posts
  `{session, transport: {type: "webrtc", sdp}}` to `POST /v1/live/sessions` with a project API key
  that has GPT-Live access. `201` returns `session.id` and the SDP answer. The request itself starts
  the session: `session.start` is never sent on the data channel. The client waits for
  `session.started` before sending commands.
- **Transport. Corrected:** the WebSocket form carries audio and JSON events only. Video goes over
  WebRTC and nowhere else. So WebRTC is the only transport this plan uses.
- **Video.** H.264 must be in the offer's video section. The track is attached and removed with
  `replaceTrack` on the one sender, with no new offer. Frames are sampled and resized: brief
  movement and small text can be missed even at high resolution. No frame rate or size is stated.
  Removing the track stops new frames; earlier ones stay in the conversation, so the app tells the
  model when the camera goes off and on (`session.instructions.append`).
- **Audio** rides the media tracks. The format is negotiated; there is no audio on the data channel.
  Microphone mute is `session.input_audio.mute` / `unmute`.
- **Events on the data channel:** `session.started`, `session.input_transcript.delta` and
  `session.output_transcript.delta` (text with `start_ms` / `end_ms`; **there is no end-of-turn
  event**), `session.usage.updated` (`seconds`, `active_seconds`, `paused_seconds`,
  `video_seconds`, and the context window's fill), `session.paused` / `session.resumed`,
  `session.delegation.created`, `response.event` (a nested Responses event), acknowledgements,
  `error`, and `session.closed` (reason `close_requested`, `expired`, `content`, `remote_hangup` or
  `connection_lost`, with final usage). Closing is `session.close`, then wait for `session.closed`.
- **Context while running:** `session.instructions.append` (behaviour; can interrupt speech),
  `session.thinking.append` (quiet facts), `session.commentary.append` (to be said, paraphrased).
  Each is plain text up to 500 tokens.
- **Limits.** Instructions up to 16,384 tokens. Starting history (`session.input`) is text only, up
  to 128 messages and 8,192 tokens. The context window is 128,000 tokens and is managed by the
  server; its summary of older turns **does not keep video frames**.
- **Tools.** The Live model does not call functions itself. It delegates. With `responses`
  delegation OpenAI runs a Responses model we name, with our function tools; calls arrive as nested
  `response.output_item.done` events, the app runs them and answers with `response.item.create`
  then `response.create`. With `client` delegation (the default when omitted) the app gets a
  delegation event with no task text and must work the task out from the transcript, run it on any
  model, and return the result with `session.commentary.append`. A third type, `decisions`, is not
  used here. Up to eight sampled camera frames go to the Responses model with each delegation.
- **Reply timing.** `speech_eagerness` (`low`, `medium`, `high`; fixed at start) sets how readily it
  replies **during a pause in the caller's speech**. **Corrected:** it is not a dial for speaking
  unprompted.
- **Speaking unprompted. Corrected:** it is documented, as prompting. The prompting guide says to
  use the instructions "to tell GPT-Live what to watch for and when to speak", gives live sports
  commentary as an example, and gives wording for staying silent until spoken to. Whether it does
  this well enough for a blind wearer is unverified, and is this plan's first open question.
- **Standby.** `wake_policy: {type: "speech"}` with `idle_timeout_s` (5 to 60) pauses inference when
  quiet, at a lower rate. Only speech wakes it, never video, and the first frame after waking can be
  the last one from before the pause.
- **Storage.** `store` defaults to false. A stored session can be forked later; an unstored one is
  continued by starting a new session with text history.
- **Price** (model page): $0.05 a minute active, $0.02 a minute more while video is shared ($0.07),
  $0.02 a minute on standby. Creating a session bills 15 seconds, counted against its duration.
  The backend model's tokens and tools are billed on top.

Not stated anywhere we read: a frame rate or resolution, a session time limit over WebRTC, the
release date or snapshot ids, and whether session creation is accepted from a phone.

## Design

### Who creates the session

The phone does, with the wearer's own key from the Keychain, straight to `api.openai.com`.
OpenAI's guides put that call on "your trusted server" because a web page's visitors are not the
key's owner. Here the key is the wearer's and already goes from the phone to the same host for
chat, Realtime and speech. There is no Avenkin server in the path and none is added. The phone is
then the only place events arrive, so the data channel keeps its default of every event allowed and
no second (sideband) connection is opened. `store` is sent as `false` and no `safety_identifier` is
sent.

A key without GPT-Live access is said in plain words ("This OpenAI key can't use GPT-Live."), not
as an HTTP code.

### A fifth protocol, and what it can share

`RealtimeProtocolProfile.openAILiveV1` (`openai.live.v1`), offered only for OpenAI's own provider
and never for a compatible server. The engine's shape does not fit as it stands, and the plan says
where:

| Part | Reused | Not reusable, and why |
|---|---|---|
| Prompt | `buildSystemInstruction`, the preset prefix, `BlindAssistanceContract` | Split in two: a short conversation prompt for the Live model, the tool rules for the backend model |
| Tools | `sessionToolDeclarations`, `ToolCallRouter`, `ToolAuthorizationPolicy` | Calls arrive inside nested Responses events and are continued with `response.create` |
| Audio | `AudioSessionCoordinator`, the glasses microphone route, the local cues | `RealtimeAudioEngine`: WebRTC captures and plays. Local barge-in and playback truncation go: the model is full duplex |
| Camera | The camera claim, `LiveSessionCameraPolicy`, Audio-Only Mode, the blur relay | `FrameThrottler` and the still push: frames go on a video track |
| Turns | `LiveConversationRecorder`, idle end, ending by voice, the reply check | Fed by `GPTLiveTurnGrouper`, because the wire has no end-of-turn event |
| Recovery | `RealtimeReconnect.Policy`, the audible cues | No resumption: a new session seeded with text history |
| Transport | none | `RealtimeWebSocketTransport` |

New code lives in `Sources/Services/OpenAILive/`. The pure parts (P0):

- `GPTLiveModel`: reads an id. Which ids are Live session models, which take video (1.2 and later),
  which is the older `gpt-live-1`.
- `GPTLiveSessionRequest` / `GPTLiveSessionResponse`: the POST body and request, the 201, and each
  refusal as a reason the wearer can be told.
- `GPTLiveSDP`: the offer has audio, H.264 video and a data channel; the answer took the video.
- `GPTLiveEvent` / `GPTLiveCommand`: every event above decoded, every command encoded.
- `GPTLiveToolLoop`: collects the function calls of one backend response, and sends the results
  and exactly one `response.create` once every call has a result.
- `GPTLiveTurnGrouper`: transcript fragments into wearer turns and model turns, by speaker and gap.
- `GPTLiveSessionMachine`: offer, post, answer, wait for `session.started`, ready, standby,
  closing, closed. A reducer with no I/O.
- `GPTLiveRecovery`: what a replacement session is seeded with, and when to stop trying.
- `GPTLivePromptComposer` and `LiveWatchPolicy`: see **The five modes**.
- `GPTLiveCameraNotes`: what the model is told when the camera goes off, comes back, is pinned, or
  is withheld by the blur.
- `GPTLiveVideoPacer`: the frame-rate cap and size.
- `GPTLiveCost`: usage in seconds to money, and the plain-words lines.

The edge:

- `GPTLiveVideoFeed` subscribes to `outboundFrames.publisher` and hands paced frames to the track.
- `GPTLiveWebRTCTransport` owns the peer connection behind a `GPTLiveMediaTransport` protocol, so
  the session can be driven by a fake in tests.
- `GPTLiveSessionService` runs the machine over a transport and an HTTP client, and offers the same
  callbacks as the socket services so `RealtimeProviderSession` can hold it as a third backend (P1).

### Video

The track's frames come from `OutboundFrameRelay`, never from `cameraService.framePublisher` or
`latestFrame`. `GPTLiveVideoFeed` is on the `OutboundFrameConsumer` roster under the `liveSession`
scope, tap `outboundRelay`, mechanism `relay`. With Blur Bystander Faces on, the model receives
blurred frames. With the blur on and the phone locked the relay publishes nothing (its existing
rule), so the model is told the camera view is paused and the wearer hears that once.

We send at most 5 frames a second, longest side 1280 (decision 4). The model samples what it is
sent, so more is spent uplink, battery and blur passes. `PowerPolicyService`'s posture stretches the
interval as it does for stills.

The camera is attached only after `session.started` and only when the session claims the camera
(a model that takes video, Audio-Only Mode off). Turning it off removes the track and tells the
model that earlier images are history. A pinned frame holds the track on that frame.

`look_closely` (one sharp still) has no place on this wire: the Live model takes no still images.
Small text is read by the on-device reading tool through delegation, or in a later phase by a still
sent to the backend model.

### Audio (P1)

WebRTC's audio unit captures and plays. `RTCAudioSession` is put in manual mode so the app's
`AudioSessionCoordinator` stays the only owner of the `AVAudioSession`: it takes the lease (a new
owner, `openAILive`), sets the same play-and-record route today's live sessions use with the
glasses' microphone and speaker, and only then lets WebRTC start audio. The session's spoken cues
and sounds play locally as they do now. Echo cancellation is WebRTC's, so the wearer can talk over
the model on the phone's speaker too. The interpreter is not offered on this engine.

The field report that opening the glasses microphone over HFP can end a DAT camera session applies
here exactly as it does to today's live sessions.

### Tools and delegation

Responses delegation (decision 2). The backend model defaults to the one OpenAI's guides start with,
`gpt-6-luna`, and the wearer can change it (decision 3). Its instructions are the app's existing
tool rules; its tools are the app's existing declarations. Every call still passes
`ToolAuthorizationPolicy` before it runs. The Live model's own prompt lists what the backend can do
in a line each, under the guide's `Delegation policy` heading, and is told not to guess a result
while it waits.

Results that arrive after the session has closed or been replaced are dropped. Only function tools
are declared: no hosted tools, so no large events on the data channel.

### The model list

`ModelTransport.canUse` gives OpenAI the Live role for a Live session model as well as a realtime
one, when the connection is offered. Offered means the switch **OpenAI GPT-Live models** in AI
Models › Experimental is on (Plan OI: on until turned off, absent from the store build). `gpt-live-1`
stays "Needs a connection the app doesn't have yet" (decision 8), as do `gpt-live-transcribe` and
the translation models. A saved Live model gets the new protocol and the HTTPS endpoint, and reports
vision from its id, so `gpt-live-1.1` never claims the camera.

In P0 the connection is not offered in any build: the switch arrives with the wiring in P1. The
tests cover both answers.

### Reconnecting, and what the wearer hears

`session.started` is the moment the existing "ready" cue plays. ICE failing, or `session.closed`
with `connection_lost`, is the existing "connection lost" cue and starts the ladder
(`RealtimeReconnect.Policy`). Each attempt is a new session seeded with the recorder's recent turns
as text. The "reconnected" cue says context was carried only when a seed was sent, and always asks
for a fresh look, because no picture is carried. `expired` does the same with its own line.
`content` ends the session and says so. Each attempt bills at least 15 seconds, so the ladder stays
as short as it is today.

Ending is `session.close`, then up to 15 seconds for `session.closed` and its final usage, then
release. A session that ends without it records its cost as unconfirmed.

### Background and a locked phone

Audio continues as it does for today's live sessions. For video three things must hold with the
phone locked, and none is verified: DAT keeps delivering frames (it does for the still path), the
H.264 hardware encoder keeps running for a backgrounded app, and the blur is off (with it on the
relay sends nothing while locked). If the encoder stops, the session carries on by voice and says
the camera view is paused; a wearer who needs the camera with the phone in a pocket then stays on
OpenAI Realtime or Gemini Live until that is solved. This is the first check on glasses.

### Cost, in the app's words

On the model's row and in the switch's footer:

> OpenAI bills GPT-Live by the minute: about 5 US cents a minute, 7 with the camera on. That is
> about $3 an hour, or $4.20 with the camera. Lookups and tools are billed on top.

The session's running cost comes from `session.usage.updated` through the existing usage meter.
The daily allowance (Plan NH) and the idle end (Plan HY) bound it as they do every live session.
Standby is not used at first (decision 6).

## The five modes

Each is a live preset. `LiveWatchPolicy` (pure) gives a preset its watch block for the prompt, its
`speech_eagerness`, and whether it needs the camera. The watch presets are offered only while the
chosen live model takes video (decision 9).

| Mode | Preset | The connection alone gives | Needs more | Eagerness |
|---|---|---|---|---|
| Observation: say what changes, unasked | New: Observation | Video plus a prompt naming what to report (obstacles, doors, steps, people approaching, a change of place) and when to stay quiet. Documented as prompting; **unverified** | If it stays silent or chatters: a nudge from the phone's own change detection (`FrameGate`) as a quiet note | medium |
| Audio description: actions and events | New: Audio Description | Video plus a narration prompt. People are described by what they do and by visible cues: never named, never recognised, no feelings inferred, nothing that helps approach someone | The same nudge, if needed | medium |
| Reading: documents, signs, labels | Reading Assistant (exists) | Large text in view | Small or dense text: the on-device reading tool through delegation, because sampled video misreads small print | low |
| Object search | New: Find Something | The wearer names the thing; the prompt tells the model to speak when it comes into view and say where. **Unverified** | The thing being looked for re-sent as a quiet note after the server summarises old context | medium |
| Silent: watch, answer only when asked | New: Silent | The guide's own wording for staying silent until spoken to | Nothing | low |

Blind Assistant keeps its contract and gains video. Eagerness is `low` where the wearer pauses
mid-request (holding a page, or wanting quiet) and the default elsewhere; `high` is tried on glasses
before it is used anywhere. The four new presets are added to `LiveAIMode`, the picker and the Siri
intents in P3, after the live-preset work now in review has merged.

Meta's Acceptable Use Policy binds every one of these: nothing identifies a person by face or
voice, and the capture LED is lit for as long as the camera streams.

## Phases

- **P0, headless (this build).** Everything under "The pure parts", with tests on fixtures taken
  from OpenAI's reference. `GPTLiveVideoFeed` and its roster entry. `GPTLiveWebRTCTransport` and
  `GPTLiveSessionService`, compiled and driven by a fake in tests. The model-list rule and its
  tests, not offered in any build. One caller for the edge: **GPT-Live connection check** in the
  Developer panel, which opens a session with no microphone and no camera, waits for
  `session.started`, closes it, and shows what came back (about one US cent a run).
- **P1, needs an OpenAI key with GPT-Live access.** Run the check and correct whatever it
  contradicts. Then voice only: the third backend in `RealtimeProviderSession`, audio under the
  coordinator, cues, tools, turns into the recorder, recovery, the switch, the model form (voice,
  backend model, the cost line), and the privacy notice's line on continuous video.
- **P2, needs glasses.** The video track, camera notes, pinning, Audio-Only Mode, power posture, the
  locked-phone checks, and the frame-rate measurement.
- **P3, with the tester.** The four new presets and what they say unasked; the change nudge if it is
  needed.
- **P4.** Cost on the session card, standby where it is safe, a sharp still to the backend model,
  client delegation for a wearer who wants their own backend model, and a connection prepared ahead
  of the wake word.

## Owed checks

With a real key (P1):

1. Session creation from a phone with a project key is accepted.
2. The answer accepts our H.264 video section.
3. Every event we decode arrives on the data channel with the default permissions, in the shape the
   reference gives.
4. Function calls arrive, run and continue through `response.create`.
5. A replacement session seeded with text carries the conversation.
6. The usage figures match the bill.

On glasses (P2 and P3):

7. Video frames reach the model through the relay, blurred when the blur is on.
8. Video with the phone locked.
9. Unprompted description: whether it speaks at the right moments and stays quiet otherwise.
10. Glasses battery, heat and capture time with the camera streaming for a whole session.
11. The audio route with the glasses' microphone and speaker, and talking over the model.
12. How long a session lasts before `expired`.

## Decisions for the owner

Each is built on the recommended answer unless changed.

1. **Who creates the session.** The phone, with the wearer's key (recommended), or a server of ours.
   A server would hold every wearer's conversation setup and add a party to the privacy notice.
2. **Delegation.** Responses delegation (recommended: one key, and our tool declarations map
   straight across), or client delegation, where the app runs the task on any model. Client
   delegation is P4.
3. **The backend model.** `gpt-6-luna` by default, as OpenAI's guides start with (recommended),
   changeable in the model's form.
4. **What video we send.** At most 5 frames a second, longest side 1280 (recommended), measured
   against 2 and 15 in P2.
5. **Storage at OpenAI.** Never (`store: false`, recommended). Recovery is then by text history,
   not by forking a recording OpenAI keeps for 30 days.
6. **Standby.** Off at first (recommended). It would cut a quiet minute from 5 or 7 cents to 2, but
   the first answer after a pause can be about an old frame, which is the wrong failure for a blind
   wearer. Revisit for Silent once measured.
7. *(Replaced 2026-12-27: on by default.)* **The gate.** An Experimental switch, off by default and absent from the store build
   (recommended), until the checks above pass.
8. **Which ids.** `gpt-live-1.1` and later (recommended). `gpt-live-1` stays out of reach.
9. **Where the watch presets show.** Only while the chosen live model takes video (recommended), so
   no preset promises what its engine cannot do.
10. **How long a quiet watch session may run.** Until the daily allowance or 60 minutes, with a
    spoken warning a minute before (recommended), since every quiet minute is billed.

## Not in this plan

- Gemini Live's own video or unprompted speech.
- The interpreter on this engine.
- SIP, phone calls, custom voices, stored recordings.
- Identifying anyone. See `.claude/rules/dat-conventions.md`.
