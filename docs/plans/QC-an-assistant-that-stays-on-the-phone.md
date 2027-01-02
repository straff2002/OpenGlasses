# Plan QC — An Assistant That Stays on the Phone (one switch that keeps everything here, and a local model that can do more with it on)

**Status:** 📝 Drafted 2027-01-03. All nine decisions were settled the same day. Nothing of it is built. Medical
Compliance's half of P0 landed first, in PR 1785 (build 999).
**Track:** Everyday use, privacy, on-device models.
**Builds on:** `MedicalEgressGuard` and `NetworkRoute` (every request the app makes, already named and
already stoppable), Plan [GE](GE-automatic-offline-handoff.md) (what works with no signal), Plan
[MQ](MQ-local-model-tool-harness-and-qualification.md) and Plan [JD](JD-apple-intelligence-tools.md)
(tools on downloaded models and on Apple's), Plan [NQ](NQ-one-conversation-suite-for-every-model.md) (one
test suite for every model).
**Waits on:** Plan [PY](PY-people-you-mention.md) P1 before a local model may call or text by name; Plan
[KI](KI-tasks-that-wait.md) P1 before a task may wait for a reply.

---

## Trigger

The owner asked on 2027-01-03 what gaps to fill for an agent that runs only on the phone, then asked for
one plan covering all five, in order.

**What "only on the phone" means here.** What you say, show and save stays on the phone, and so does the
AI that works on it. Looking something up online is a separate choice, because the question itself has to
leave. So does sending a message you asked to send.

## Outcome

- You turn on **Keep Everything on This Phone**. From then on no question, photo or memory goes to an AI
  company, whatever fails.
- "What's the weather?" → "That needs the internet, and look-ups are off. Turn them on?"
- "Text Sarah I'm late and remind me to ring her tonight." → both happen, on a local model, in two small
  steps, and it asks before the text.
- The phone is locked. Your 7 am check still runs on Apple's model, when iOS gives it a turn.
- We can say how often a local model gets everyday requests right, with numbers from a phone.

## What exists today (read 2027-01-03, `main` at build 996; the Medical Compliance rows at 999)

| Piece | Today |
|---|---|
| Choosing a local model | You can. It is a choice of model, not a promise: everything in the next three rows still applies. |
| When the local model fails | With the fallback switch on (the default), the same question goes to a saved cloud model whose company you've already agreed to. The app says so, as it sends. |
| When it is unsure | A local model's unsure answer can start a web search by default (Plan [BI](BI-uncertainty-web-search.md)). |
| Your voice | The wake word is recognised on the phone. **The question after it uses Apple's recogniser without requiring that it stay on the phone**, so the audio can go to Apple. Only private conversations and spoken procedures require it, and only where the language allows. |
| The strict rule | Medical Compliance has Local LLM Only. It stops every request the app makes itself, except model downloads and the clinic's own record system, and ends sessions already open. It also stops the weather. Since PR 1785 it also covers what iOS sends for the app: speech is recognised on the phone or not at all, and place search, travel times, directions, address look-ups and the parking map are off (`MedicalSystemRequestGuard`). |
| What it doesn't do for anyone else | All of that needs Medical Compliance on. A person who only wants an assistant that stays on the phone has no such switch. |
| Everyday tools, Apple's model | 20. None calls, texts, looks up a contact, controls the home, sets a car reminder, takes a note or runs a Shortcut. |
| Everyday tools, downloaded models | 19, at most five in one question, picked by the question's words. The same ones are missing. |
| Fixed phrases with no model | Notes, parking, "where are my keys", timers, steps and the time. **Used only when signal is lost**, not when you chose a local model. English only. |
| Testing | The tool test set has 719 cases, and 10 are everyday ones. Plan NQ has nine everyday conversations, run against written answers, not yet against a real model. |
| With the phone locked | Downloaded models can't run: iOS refuses them the graphics processor. Apple's model may run in the background up to a limit iOS sets, and the scheduler already lets it. Never tried on a phone. |
| Jobs with several steps | A downloaded model stops after three tool calls. Plan-then-act needs Agent Mode and asks for the whole plan at once, as JSON, from a list of every tool. It isn't kept from local models, and was written for large ones. |

### Measured so far

| Test | Result |
|---|---|
| Apple's model, 60 everyday phrases held back from the wording, on a Mac | Right tool for 49. Called a tool for 3 of 14 that needed none (Plan [PO](PO-room-for-more-tools.md)) |
| Gemma 4 E2B, the 326 tool cases, on a phone | 326, nearly all Field Assist |
| Qwen 3.5 0.8B, photos on the main processor, phone locked | 59 of 59, 6.8 s each, in the test app (Plan [PG](PG-smaller-offline-photo-models.md)) |

Those photos were drawn circles to count. Nothing yet shows how fast that model writes a sentence on the
main processor, or what it costs in battery.

## Design

### 1. Keep Everything on This Phone

**One rule, made from the one that exists.** `MedicalEgressGuard` already sits at every request the app
builds. It becomes the guard for two reasons to refuse, medical and personal, and the stricter one wins.
It is not copied: two lists of what may leave would drift apart.

Every `NetworkRoute` gets a personal rule beside its medical one. The switch over routes has no default,
so a new request can't be added without someone choosing:

| Rule | Requests | With the switch on |
|---|---|---|
| **Stays off** | Cloud AI, live AI sessions, cloud voices and recognition, conversation summaries, agent gateways, tool servers, add-ons, video to a browser or stream | Refused, and any open session ends |
| **Look-up** | Web search, news, weather, places, travel times, currency, podcasts, aircraft | Refused until Look Things Up Online is on |
| **You sent it** | A message, call or email you asked for; a job report to your own company; a medical export to your own record system | Allowed, asked for as today |
| **Your own home** | Home Assistant on your own network, HomeKit | Allowed. Through the relay or a tunnel, refused |
| **Your computer** | A computer you paired, over Wi-Fi or the relay | Refused: it usually passes the question to a cloud AI |
| **No content** | Model and voice downloads, purchase and licence checks, connecting the glasses | Allowed |

**What iOS sends for us** has a list of its own since PR 1785, `SystemRequest`: speech recognition, place
search, directions, address look-up and map tiles, with a test that reads the source and fails on a use
that doesn't ask the guard. P0 gives each a personal rule. Speech follows decision 3; the others are
look-ups. Weather and music are checked and added if they belong there.

**Each part, with the switch on:**

- **The model.** The chosen one if it is local; otherwise a downloaded model or Apple's, whichever is
  ready. Medical's rule only ever swaps in a downloaded one. With neither, the app says what to
  download. It never falls back to a cloud model, and Apple's larger model on Apple's servers counts as
  cloud.
- **Speech.** Recognition is required to stay on the phone. Where a language can't, turning the switch on
  says so and offers two choices: let Apple recognise speech, or type.
- **Voice.** An iPhone voice or a downloaded one. A cloud voice is replaced, not silenced.
- **Photos.** Only a model on the phone that sees pictures. Otherwise: "No model on this phone can see
  pictures yet."
- **Cloud models and keys stay saved,** greyed out, and come back when the switch goes off.

**Look Things Up Online** sits under it, off at first. The first time a look-up is needed the app offers
it, by voice or on screen. What is sent is the search or the place, never the conversation. An unsure
answer never starts a search by itself while the main switch is on.

**Where it is.** Settings › Assistant › AI Models, at the top, and in settings search. How Requests Are
Processed shows the result, and Network Activity still lists what really went out, which is how anyone can
check us. A small mark by the model's name says the switch is on.

**A company** can lock it on, never off, as it can Local LLM Only. Medical Compliance is unchanged.

### 2. Everyday tests

These come before new tools, so the numbers choose the tools.

- **About 150 everyday requests** in Plan NQ's format: one tool, no tool, a follow-up ("make it eight
  instead"), two things at once, something the app can't do, something that needs the internet with
  look-ups off, and a request with a detail missing.
- **Half are held back** while wording is being changed, as Plan PO did. They are written by more than one
  person. One author's phrasing is the main weakness of the numbers above.
- **They run on a phone** through NQ's P1 (Apple's model) and P2 (downloaded models), which are not built.
  Building those two is most of this phase. They live in the separate qualification app, so nothing
  touches the settings on a phone someone uses.
- **The bar for offering a model as an everyday assistant:**

| Measure | Bar |
|---|---|
| Right tool | 9 in 10 |
| A tool called when none was needed | No more than 1 in 20 |
| Said it did something it didn't | None |
| A message or call to the wrong person, or a wrong time | None |
| Time to the first word | Recorded, no bar yet |

A model below the bar still works. The app just doesn't suggest it for this.

### 3. More everyday tools

**Fixed phrases first.** The phrase router runs whenever the model is local, not only without signal. It
is quicker than a model and can't pick the wrong tool. Its phrases move to the phrase sheets, so they can
exist in every language.

**Then the missing tools, in this order.** Each is added with its own test requests, and stays only if the
numbers hold:

| Group | Tools | Needs first |
|---|---|---|
| Notes and things | save a note, read notes, where I left something, parking | Nothing |
| The day | My Day, car reminders, what I'm waiting on | Nothing |
| Home | lights, switches, scenes. Locks and doors always ask | Nothing |
| People | look up, text, call | Plan PY P1, so it can't pick the wrong Sarah |
| Shortcuts | your own, by name. This is also how it finds mail | The list of names, fetched by code |

- **Still at most five a question** on a downloaded model. The question's words choose them, and the words
  come from the phrase sheets too. Apple's model keeps its counted limit from Plan PO.
- **Short descriptions are shared**, one wording for both kinds of model, as Plan PO's P3 already says.
- **Anything that leaves the phone or can't be undone is asked about first**, with the person and the words
  read back. "Always allow" works as it does today.
- Result lists are cut by code before the model sees them. A model with this little room shouldn't read
  forty notes to find one.

### 4. Work with the phone locked

**Code does the watching, a model only the wording.** Watchers, reminders, goal check-ins and keep asking
already run without a model. That stays.

- **Apple's model first.** When iOS says the limit is reached, the run is put off and tried later. Today
  that arrives as "busy" and would count as a failure. `runsOnCloudModel` is renamed for what it now
  means: can run in the background.
- **Then measure the main processor.** Qwen 3.5 0.8B and Gemma 4 E2B, phone locked, a real scheduled
  prompt with two tools: seconds, heat, battery, memory. A background turn has about 25 seconds including
  loading the model. If neither fits, this stops there, and the plan says so.
- **Ask the phone about the graphics processor.** iOS has a way to ask whether an app may use it in the
  background. Record the answer on each test phone. Nothing is designed around a yes.
- **Learning from conversations** (who works where, who is whose sister) is skipped on local models, because
  of background limits, not privacy. It runs on Apple's model when a conversation ends with the app open,
  or at the next background turn. It keeps its own switch.
- **Results arrive as a notification.** Nothing is spoken from a locked phone that wasn't already listening.
- **We don't promise a time.** iOS decides when a background turn comes, and it may not come. The setting
  says "around 7 am, when iPhone allows it".

### 5. Jobs with several steps

**The app holds the job. The model does one step.** `LocalStepRunner`, pure, with the model behind a seam:

1. **Split.** Code splits what it can ("…and remind me…"). For the rest, the model is asked only for a short
   list of steps in plain words, not for tools or JSON.
2. **Each step is a fresh, small question:** the goal in one line, this step, and only the facts it needs,
   with at most five tools. Nothing earlier is carried except those facts.
3. **Facts are kept by code,** taken from what tools returned and what you said, each with where it came
   from. Text from outside the phone is never read as an instruction.
4. **Stop** at six steps, at a step that fails twice, or when something needed is missing. It then says what
   is done and what isn't.
5. **The ending is written from the record,** not from the model's memory of it. It can't claim a step that
   didn't run.

- Steps are kept as goal steps (Plan [IW](IW-goals-and-activity-trail.md)), so a job survives the app
  closing, and "where did we get to?" works.
- Waiting for a reply is Plan KI's. When its P1 exists, a step here can wait.
- It doesn't need Agent Mode when you asked for the job yourself. Anything unprompted still does.
- Cloud models keep the existing planner.

## Phases

Each is its own pull request. Everything that can be tested without a phone comes first in each.

- **P0, the rule, no screens.** The personal rule on every route, `SystemRequest`, the choice
  of model, speech, voice and photo with the switch on. Builds on PR 1785.
- **P1, the switch.** The setting, look-ups and their offer, ending open sessions, the two privacy pages,
  the company lock, and new words in every language.
- **P2, everyday tests.** The requests, NQ's two phone runners, and a first run on three models. Changes
  nothing in the app, so it can start at any time.
- **P3, everyday tools.** Phrases, then the groups in order, with a run of P2 after each.
- **P4, phone locked.** Apple's model, the measurements, then a decision about a small model.
- **P5, several steps.** The runner, then goals, then waiting once KI P1 exists.

P3 waits for P2's first numbers. P5 waits for P3. P4 can run beside either.

### Fixed on the way (PR 1785, merged 2027-01-03)

Writing this plan turned up two problems in Medical Compliance, fixed ahead of it in their own change:
Local LLM Only didn't cover what iOS sends, and two privacy pages said nothing left the phone when Medical
Compliance was off and Local LLM Only had been left on. Not yet tried on a phone.

## Tests

- Every route and every `SystemRequest` has a personal rule. A new one fails until it has.
- Switch on, a cloud model saved, and the local model made to fail in each way it can: no request is built.
- Switch on during a live session, a cloud voice or a stream: each ends.
- Both switches on: the stricter answer wins for every route.
- Look-ups off, then offered, then on. An unsure answer starts no search.
- Each language with no on-phone recognition: says so, and sends nothing until a choice is made.
- No local model at all: says what to download, and never answers from the cloud.
- A company lock can turn it on and can't turn it off.
- Every fixed phrase in every language that has a sheet, and near misses that must go to the model.
- The same everyday requests with each tool group added: earlier groups don't get worse.
- A background limit puts a run off and doesn't count as a failure.
- The step runner: two things at once, a failed step, a missing detail, a refusal, the app closed halfway,
  a tool result with instructions in it, and an ending that matches the record.

**On a phone:** a day with the switch on, with Network Activity checked at the end and the phone's traffic
watched from a Mac; the everyday run on three models; a scheduled check overnight, locked; heat and
battery; and the switch used with VoiceOver.

## Decisions (settled 2027-01-03)

1. **What the switch is called.** Keep Everything on This Phone.
2. **Look-ups.** Off at first, offered when one is needed. With them on at first, the switch's name would
   not be true.
3. **A language with no on-phone recognition.** Ask once: let Apple recognise speech, or type.
4. **Your own network.** The home is allowed: Home Assistant on your own network, and HomeKit. A paired
   computer is not, over Wi-Fi either, because it usually passes the question to a cloud AI and the
   switch's name would stop being true.
5. **Suggesting it.** Never turned on for anyone. Offered in setup beside the choice of a local model. A
   company can still lock it on.
6. **The bar.** The numbers in the table. They are a starting point, and the first run may move them.
7. **Steps without Agent Mode.** Yes, when you asked for the job. Anything unprompted still needs it.
8. **Medical Compliance.** It requires on-phone recognition and stops Apple Maps requests too. Built in
   PR 1785. A clinic in a language without on-phone recognition has to type.
9. **When.** P2 now, since it changes nothing in the app. The rest after the App Store launch, which is on
   fixes only.

## Risks

- **The promise is broken by something not on a list.** The two source-reading tests guard the code, and
  watching a phone's traffic for a day guards the tests. The switch doesn't ship before that day.
- **People expect a cloud model's answers.** A local model knows less and is wrong more often. The switch
  says what is given up, in one line, when it is turned on.
- **More tools make a small model worse.** That is why each group is tested before the next.
- **Heat and battery.** Nothing runs on the main processor in the background until it is measured.
- **Older phones.** Without Apple Intelligence, and without the memory for a downloaded model, there is no
  local assistant. The switch isn't offered there, and the app says why.

## Out of scope

- Errands on websites, buying, booking and ringing businesses. They need services outside the phone.
- Connecting to an outside agent. It can be its own plan, and would be off with this switch on.
- Training a model on the phone, or a model of our own.
- What iPhone itself does with your iCloud, Photos or keyboard.
- A new live voice mode. Plan [BU](BU-offline-live-session.md) has it, and it would work with the switch on.
- Field Assist's manuals on local models, which Plans MQ and [MP](MP-apple-intelligence-manual-answers.md)
  cover.
