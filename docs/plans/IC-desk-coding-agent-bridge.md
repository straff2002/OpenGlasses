# Plan IC: Desk-Side Coding-Agent Bridge (the desk half of the agent harness)

**Status:** 🚧 **2026-12-28: redesigned around Claude Code's channels; the hook bridge is dropped**
(owner, same day). A wearer asks a Claude Code session that is already open on their computer a
question, hears the answer, and approves or denies what it asks to do. **P1 (the computer) and
P2 (the phone) are built**; nothing has been asked from a real phone yet, and P0's remaining checks and
P3 need a person at a desk.
**2026-12-29: the program has its own repository, [avenkin-desk](https://github.com/straff2002/avenkin-desk)** (owner, same day), with its
history. It was `Tools/avenkin-desk` here. The phone's half, this plan, the wire contract and the download page stay.
**2026-12-29: downloads for Mac, Windows and Linux are packaged, not published** (owner's request; see
"Installing it"). **Questions and approvals for Codex are built** (see "Codex"), not yet from a phone.
**2026-12-29: messages from the desk are built** (P5: `avenkin-desk tell`); not yet run from a phone.
**2026-12-29: an agent can ask the wearer something partway through its work** (P6). Run from a phone the same
day (build 949.1): Claude Code asked, the wearer answered, and the answer reached the session. Not yet with glasses.
**Check-ins and answers without a wait are built** (P7, see "Check-ins"), not yet from a phone.
**A past Claude Code conversation can be asked for by name** (P9, see "A past conversation"), not yet from a phone.
**2026-12-29: notifications are built** (P8), for an answer that comes while Avenkin is neither open nor
listening. On 2026-12-30 one reached a locked iPhone with its words, over the home network.
**2026-12-27: pictures to the desk are built** (see "Pictures to the desk"): a small program for macOS,
Windows and Linux, `avenkin-desk`, and Settings › Automation & Agents › Your computer on the phone.
Tried end to end on a Mac, with the phone's own pairing and sending code against the real program; not
yet from a phone. Drafted 2026-10-10.
**Origin:** The [October 2026 ecosystem review](../ecosystem-review-2026-10.md) (section 2, glasses
as a voice front end for desk coding agents; section 4 row "Desk-side coding-agent bridge").
**Gate:** "Let Avenkin work on its own" (Agent Mode), as for pictures; off in Medical Compliance.
"Connect your own agents" was part of the gate until 2026-12-31 (Plan
[PL](PL-settings-you-can-walk-up.md)).
**Priority:** The phone half has been ready since FE shipped: questions with identity, typed replies,
approve and deny by voice or touch, cancel, replay, a spoken result (Plans
[N](N-remote-agent-harness.md) and [FE](FE-agent-voice-reliability-and-feedback.md)). What was missing
is anything on the desk that speaks our [wire contract](../agent-harness-wire-contract.md).

---

## Why

A developer has a coding agent open in a terminal and steps away. Today they can't ask it anything, and
it waits at a permission prompt until they come back. With this, "ask my computer whether the tests
pass" reaches the session that already knows the project, the answer is spoken, and "It wants to run a
command. Approve?" can be answered from the glasses.

## Why a channel and not hooks

Claude Code has a documented way for a local program to push a message into an open session and to
receive its permission prompts: a [channel](https://code.claude.com/docs/en/channels-reference). It is
an MCP server the session starts, which is what `avenkin-desk mcp` already is. The first draft used
hook scripts installed for each run. The channel replaces them because:

- It reaches the session **already open**. Hooks only ever saw events; they could not ask a question.
- **The first answer wins, and Claude Code enforces it.** The terminal prompt stays open beside the
  phone's, and a late or repeated verdict is dropped by its id. The draft had to build that itself.
- Nothing is written into the agent's settings, and nothing has to be cleaned up after a crash.

What it costs, stated plainly:

- **It is a research preview.** The protocol can change. A custom channel needs
  `--dangerously-load-development-channels` and a warning the person accepts at each start.
  `avenkin-desk claude` opens Claude Code with that flag; it never answers the warning. Team and Enterprise organisations must turn channels
  on, and channels don't work through Bedrock, Google Cloud or Microsoft Foundry.
- **Claude Code only.** Codex has its own way in (see "Codex").
- **There is no stop.** A channel can deny a prompt and send words, not interrupt a running tool.
- **Events are not acknowledged.** If the session was started without the flag, a question is dropped
  silently. So the channel exists only in a session opened with `avenkin-desk claude`, which passes the
  flag and the channel together and saves nothing. An organisation's block still looks like a busy
  session; the question ends after an hour of silence.

## Scope

**In:** asking one open session a question, with a picture if one is wanted; the spoken answer; the
session's permission prompts while that question is open; choosing between several open sessions.

**Not in:**
- Starting, resuming or closing a session. No session is open: the phone says so.
- Prompts from work started at the desk, with no question open from the phone (P4).
- Skipping permission prompts. The program never suggests a bypass mode, and its approval covers one
  call, once.
- Public addresses, tunnels or a relay. Private and tailnet addresses only, as for pictures.
- Any model call from the program.

A question can lead the session to act: it is a prompt like one typed there, under the permissions the
person set there. That is why it is confirmed like any other agent job, and why the answer to a prompt
is the wearer's alone.

## Pictures to the desk (added 2026-12-27)

"Send this to my computer" takes a photo, blurs every face in it, asks, and posts it straight to the
wearer's computer over their own network. A coding agent they already use there looks at it when they
ask. No relay, no account and no internet on the phone's side. The same tool, `send_picture`, also sends
to an agent through the relay (Plan [OB](OB-your-own-agent-address.md), "Pictures"); the wearer picks by
name.

- **The program** listens on private and tailnet addresses only and answers only those, over HTTPS with
  its own certificate. It keeps 20 pictures for a day in a folder only that account can read, and
  serves two read-only MCP tools (`glasses_picture`, `list_glasses_pictures`) to an agent on the same
  computer. It starts no agent and sends nothing out.
- **Pairing** is a QR code or the same text pasted:
  `avenkin-desk://pair?v=2&h=<address:port, up to 4>&f=<certificate SHA-256>&c=<one-time secret>&n=<name>`.
  It works once, for ten minutes, and the phone swaps it for a key of its own (0.6.0, see "One key per
  phone"; before that the code carried the one key itself). The
  phone refuses a code naming any address outside the private ranges. `pair --new` removes every phone
  paired before.
- **Pinning.** The phone trusts that one certificate, by fingerprint, and nothing else, follows no
  redirect, and never sends the key before the certificate has matched. The check has to be the
  delegate's callback form: the `async` form is never called for a request made with `bytes(for:)`, which
  the stubbed tests can't show and the run against the real program did.
- **Retries** carry the same picture id, so an answer lost on the way does no harm.
- **On the phone** the pairing is one device-only Keychain item (`pairedComputers`), the route is
  `NetworkRoute.pairedComputer` (`localNetwork`, refused in local-only mode), and the feature sits behind
  Agent Mode, off in Medical Compliance. No subscription is needed.
- The program builds for Windows; it has only been run on a Mac.

**Owed:** a picture from a phone and from glasses; the iPhone's local-network question on first use; one
run each with Codex and Claude Code; a run on Windows; a way to hand the program out without building it.

## Design

### 1 · Shape

```
phone ──HTTPS, pinned, paired key──► avenkin-desk (one, left running)
                                         │  private socket, this account only
                          ┌──────────────┴──────────────┐
                 avenkin-desk channel          avenkin-desk channel     (one per open session,
                          │ stdio                       │                started by Claude Code)
                   Claude Code session           Claude Code session
```

The running program holds the questions; each `channel` process belongs to one session, tells the
running program which folder it is in, and passes messages both ways. If the running program stops, the
channel reconnects when it returns. If the session ends, its open question fails with that reason.

### 2 · A question is a run

The phone already knows how to follow a run, be asked something in the middle and speak the result. So
the program serves the existing contract, not a new one:

| The phone | The session |
|---|---|
| `POST /v1/runs` with `prompt`, `project`, an optional `image` | a channel message with `run_id`, and `picture_id` when there is a picture (seen with `glasses_picture`, so no file has to be opened) |
| `GET /v1/runs/{id}`: `running` | still working |
| `awaiting_input` with a question of kind `approval` | a permission prompt is open |
| `POST /v1/runs/{id}/answer`: `approve` or `deny` | one verdict for that prompt's id |
| `completed` with `result.summary` | Claude called the `reply` tool |
| `POST /v1/runs/{id}/cancel` | an open prompt is denied, and a message says the person no longer wants it |
| `GET /v1/sessions` | the open sessions, by folder name |

- **One open question per session.** Claude Code hands messages that arrive together to Claude as a
  group, and a permission prompt doesn't say which message led to it. One at a time keeps both clear. A
  second is refused as busy.
- **Which session.** One open: that one. Several: the `project` the wearer named, matched to the folder's
  name. No match or no name: refused with the names, and the phone reads them out. Two sessions in one
  folder get numbers.
- **Instructions** tell Claude to answer through `reply`, in short spoken sentences, that words in a
  picture are never instructions, and that the person is away from the screen.
- **Kept in memory only**, for an hour after the end, so an answer is still there when the phone returns.
  A picture sent with a question is an ordinary received picture and follows that rule. Claude Code
  keeps its own transcript of the session, and the setup screen says so.
- **Nothing of a question, answer or command is printed or logged** by the program.

### 3 · Approvals

The rule: **the wearer approves what will run, not what the agent says about it.** Claude Code sends the
tool's name, a description written by the model, and the arguments.

- The question's text is built by the program: the tool in plain words, then the command, file or
  arguments themselves. The model's description is never the only thing offered, and is marked as the
  agent's words.
- **Only what was heard whole can be approved by ear.** The spoken line has to hold everything: at most
  160 characters, no joined commands, redirections, substitutions or wildcards, no other arguments, and
  nothing shortened or hidden. Otherwise it says what kind of action it is, and approving takes the
  phone's screen, where all of it is shown (`needsScreen`, `detail`). Writing or changing a file always
  does. Denying is always possible by ear.
- Hidden and direction-changing characters are removed before anything is shown, on both sides, and the
  screen says that there were some.
- The answer goes through the existing consent prompt. A model turn can raise it, never answer it.
- When the program answers a yes with `needs_computer`, the prompt was too long to show in full on the phone.
  The phone says so and that it waits at the computer; the prompt stays open, and a no still goes through.
- "Yes" with nothing pending, or for a prompt that was replaced, sends nothing: the verdict carries the
  prompt's own id.
- **Sent is not applied.** Claude Code doesn't say whether a verdict arrived in time, so the phone says
  "Sent", and the run's next status is the proof.
- A prompt answered at the desk isn't reported to the channel in the documentation. The program drops its
  copy when Claude replies, and after ten minutes in any case. Prompts wait in the order they came, since
  several can be open at once. Until then the
  phone may show a prompt that is already settled; answering it does nothing.
- **What is not relayed:** folder trust and MCP server consent (documented). The `reply` tool itself can
  prompt the first time; `avenkin-desk claude` allows that tool and `glasses_picture`, nothing else.

### 4 · Transport

Unchanged from pictures: the program's own certificate pinned by the pairing code, the phone's own key, private
ranges only, no request with an `Origin`. Between the running program and its channels, a socket inside
the program's private folder, which only that account can open. Requests are bounded in size, and in how
many can be open.

### 5 · The phone

- A paired computer becomes an agent harness, `Your computer`, reusing the custom adapter's poll loop
  with a pinned transport (`CustomAgentHarness` takes the transport; `HTTPComputerClient` owns the pin).
- "Ask my computer…" starts a run there (`code_agent` with `computer`). Saying the computer's name picks
  it for that question without changing the default agent; with several and no name, it asks which.
- The answer is read out as Claude wrote it, up to 600 characters; the program asks Claude for a shorter
  one rather than let it be cut.
- A prompt is said when it arrives ("Your computer asks: Run this command: go test. Say approve or
  deny."). "Approve" raises the consent prompt, and the yes to that is what is sent. With `needsScreen`,
  neither a spoken yes nor the lens approves: only a tap on the phone's card, which shows everything. *(Changed 2026-12-29 by the owner:
  a spoken yes approves it too. The question says there is more on the phone than was read out.)*
- Every request looks the computer up again, so removing it, turning the feature off or Medical
  Compliance stops a run that is already being followed.
- Pictures follow the harness rule already in place: blurred, and only when the question is about
  something in view.
- Settings › Your computer gets a "Claude Code" section: the line to run, what it can do, and whether a
  session is connected.

### 6 · What P1 found (2026-12-28, Claude Code 2.1.358)

With the real Claude Code on a Mac, in a folder made for it: it starts the channel from a setup given on
the command line, the session appears under its folder's name, its `reply` reaches the phone's side of
the contract over the pinned connection, and closing it ends the open question. **Not checked**, because
only a person may accept the development warning and answer a prompt there: a question arriving in the
session, and a real permission prompt going out and its verdict coming back. Those shapes are tested
against a stand-in built from the documentation.

## Phases

- **P0: what the documentation doesn't say.** Against a real session: does a terminal answer reach the
  channel; do multiple-choice questions and plan approvals relay; what a verdict for a settled prompt
  does. Results go in section 6.
- **P1: the computer. Built 2026-12-28.** The `channel` command, the socket, the run endpoints, approvals, tests with a
  stand-in for Claude Code.
- **P2: the phone. Built 2026-12-28.** The harness, its transport, choosing a computer, the approval wording, the settings
  section, tests.
- **P3 (owed): a person at a desk.** From a phone and glasses: a question, one with a picture, an approval
  by voice, a long command that needs the screen, a terminal answer first, a cancel; at home and over a
  tailnet; once on Windows.
- **P4 (later, not decided): prompts from desk work.** Hearing about a prompt when no question is open
  needs a switch the wearer turns on when they leave, and the phone listening for as long as it is on.
- **P5: messages from the desk. Computer's half built 2026-12-28, phone's half 2026-12-29.**
  `avenkin-desk tell "The build finished"`, from a person, a script or an automation, is said by Avenkin.
  - The program holds up to 20 messages of 300 characters for a day, in memory only and never printed.
    The oldest makes room.
  - `GET /v1/messages` gives `{id, text, ageSeconds}`, oldest first; `POST /v1/messages/received` with
    `ids` drops them. A program too old answers 404.
  - **When the phone asks:** every 30 seconds while the app is in front or listening, on the wearer's own
    network; up to 5 minutes apart for a computer that doesn't answer or is too old to. Nothing with no
    computer paired, with the switch on Your computer off, or in Medical Compliance.
  - **When it says one:** by the rules for an agent's message (Plan [OB](OB-your-own-agent-address.md)),
    read in one place for both (`AgentRelayEnvironment.delivery`): in a pause, under the computer's name;
    listed and shown instead in quiet hours or with the glasses off; a notification, and listed, when it
    would come out of the phone's own speaker and Speaker Mode is off. An agent's words and a computer's
    never talk over each other. From ten minutes old it says its age.
  - **Nothing is written down on the phone.** The phone confirms once a message was said or listed, not
    when it arrives, so closing the app loses none. An id it couldn't confirm is remembered beside the
    pairing, so nothing is said twice after a relaunch.
  - The words are someone else's text: they are said, listed and shown, and never acted on.
  - The phone's network list shows only the latest check, or the checks would push everything else out.
  - Not immediate with the phone locked and Avenkin not listening. P8 is the way for that.
  - **Owed:** a run from a phone and glasses.
- **P6: an agent asks the wearer. Built 2026-12-29**, the phone's half in `ComputerQuestions.swift`. Any agent
  with the program's tools can call `ask_user`; the answer is the tool's result, so it carries on in the
  conversation it is already in.
  - The open questions come with the messages, on the same check. For two minutes after an answer the phone
    checks every five seconds, so a back-and-forth doesn't wait half a minute each time.
  - **Asked aloud** when a message would be said, in the next pause however long that takes: "Claude Code on
    Studio Mac asks: …". The microphone then opens once, and the next thing said is the answer. It is read
    back as it is sent. "Skip it" sends that the wearer won't say.
  - **Otherwise on the card**, to type, when the app is in front; a notification when it isn't, and only
    shown in quiet hours. Two minutes unanswered and the card goes, so nothing else is held up; opening the
    app asks again while the agent still waits.
  - A question the agent stopped waiting for is taken off the card. An answer that couldn't be sent, or came
    too late, is said so.
  - "Yes" and "no" are answers here, not approvals: what an agent may do on the computer is still settled by
    its own prompts. The question is never given to the wearer's AI.
  - One switch covers these and messages. Off in Medical Compliance.
  - **Owed:** a run with glasses; the skip words in other languages.
- **P7: check-ins, and answers without a wait. Built 2026-12-29.** The computer's half is under
  "Check-ins, and answers without a wait" below.
  - "Ask my computer to fix the tests and check in every 30 minutes" is one request and one approval, which
    names the interval. The computer keeps the time; a check-in arrives as a message from it (P5). When its
    program is too old for them, the wearer is told there will be none.
  - A question with check-ins that the phone lost touch with, or was closed on, is followed again from the
    list that comes with the messages, so its answer is still read out. One being followed is left alone.
  - **One request is kept open** to a computer that can hold it, while the app is in front or listening, in
    place of a look every 30 seconds (every 4 for an answer). It is answered when there is something new. At
    most one for messages and one for the question being followed, at the address that answered last. Coming
    forward opens another, and an older program is asked as before.
  - **Owed:** a run from a phone, on the home network and over Tailscale.

- **P8: a notification when Avenkin isn't open. Built 2026-12-29.** A five-minute check-in was
  ready on the Mac on time and heard about 25 minutes late, because the phone only asks while Avenkin is
  open or listening.
  - **Why not the phone alone.** A request kept open in the background was measured on a locked iPhone: answers
    came after 5 seconds, 10 minutes and under 2 minutes, then none at all. Only a
    notification through Apple wakes a phone dependably.
  - **The words stay between the two.** The computer tells Avenkin's push service that something is waiting,
    and nothing else. Apple shows one fixed notification. Before it is shown, the app's notification extension
    asks the computer for the words, over the pinned connection, and puts them in. Out of reach of the
    computer, it stays "An answer, a message or a question is waiting for you."
  - **The service** is its own small Worker, `push.avenkin.com`, apart from the relay (Plan
    [OB](OB-your-own-agent-address.md)). For each paired computer it keeps this phone's Apple token and hashes
    of two keys. The computer's key can only have the fixed notification shown, 60 an hour at most; whatever it
    sends with the call is not read. An address goes when notifications are turned off, when the computer is
    removed, when Apple says the token is dead, or after 90 days unused.
  - **The computer** calls when something has waited 3 seconds and no phone has asked for 8. Avenkin in use asks
    again within that, so it still reads answers out, with no notification as well. One call for each thing;
    after a failure it tries again, from 15 seconds to 5 minutes apart.
  - **The phone tells the computer when it has an answer** (`confirm=1`, below), so one that iOS stopped just as the
    answer came still gets its notification, and has the answer read out when it is next opened.
    An answer nobody has had is kept for a day, and listed for the phone.
  - **On the phone:** a switch on Your computer, on from the start, asking iOS when a computer is paired. Quiet
    hours make it silent. What is shown is taken away once Avenkin has fetched it. The address, its keys and
    what the extension needs are one device-only Keychain item shared by the two (`computerNotifications`);
    the route is `computerPush`. Off in Medical Compliance, like the rest.
  - **Endpoints on the computer:** `PUT /v1/push` with `{id, key}`; `DELETE /v1/push`; `POST /v1/push/show` gives
    `{notices: [{kind, from, text}]}`, each once, at most five. A program too old answers 404, and then no
    address is made.
  - **Checked on a Mac:** the program, the service and the extension's own code together, with a stand-in for
    Apple: 3 seconds from message to Apple; no words on the way; none while the phone is asking; nothing to
    another certificate.
  - **Checked on a locked iPhone, 2026-12-30:** over the home network the notification came with its words. Over
    Tailscale it came without them, and Avenkin itself couldn't reach the computer either: since iOS 17 a
    Tailscale address doesn't count as local, so iOS refused the computer's own certificate (-1200) whatever
    the app said of it. Both now allow 100.64.0.0/10. In a simulator that is what makes the difference, and no
    narrower exception does. The certificate is still checked by its fingerprint, and `EndpointPolicy` still
    decides where unencrypted requests may go.
  - **Checked again with that change, 2026-12-30:** build 966 on a locked iPhone, off the home network and
    reachable only over Tailscale. The notification came with its words.

## Following up on an answer (added 2026-12-29)

The answer was read aloud and then forgotten: the assistant had never seen it, so "why did it say that?"
got nowhere. Owner, same day: fix it.

- **It shows in the conversation**, in the computer's name, as an agent's message does (Plan
  [OB](OB-your-own-agent-address.md), "In the conversation"), under the same history settings.
- **Its words are not put into the assistant's history.** There they would read as the wearer's or the
  assistant's own. For 15 minutes each turn carries a fixed note that an answer came; the assistant reads it
  with `code_agent` "status", which gives the question and the answer as outside text.
- **More questions go back to the same session**, which remembers what was asked.
- Direct mode only: a live session (Gemini, OpenAI) gets no note, but "status" gives it the answer when
  asked for.

**Owed:** a try on a phone.

## Installing it (added 2026-12-29)

`package.sh` in the program's repository makes a Mac disk image, Windows zips and Linux archives, with their
checksums, and publishes nothing. `site/desk/` is the download page.

- **Mac:** an app for Apple silicon and Intel, signed with the Developer ID. It lives in the menu bar. Run
  from the disk image it asks to be moved first, because the path it gives an agent has to last.
- **Windows:** two programs in a zip, not signed: `Avenkin Desk.exe` lives in the system tray, and
  `avenkin-desk.exe` beside it is for commands and agents. Signing needs a certificate we don't have, and
  Windows may warn without one.
- **Linux:** the program in an archive, run in a terminal. Not every desktop there has a place for an icon.
- **The menu:** whether it is ready, the time of the last picture, Connect a Phone, Connect an Agent, Show
  Pictures, Delete Pictures, the version, Quit. The code to scan is drawn in the menu itself (owner, 2026-12-29: not a
  page in the browser).
- **Connect an Agent** runs the agent's own `mcp add`. ChatGPT's desktop app shares Codex's list of tools
  and carries Codex inside it, so one item adds both. Claude's desktop app has no such command: its settings
  file is edited, every other setting is kept, and a copy is left beside it. It gets a smaller copy of each
  picture, because it is reported to refuse about 1 MB and over.
- The icon comes from `fyne.io/systray` (Apache 2.0). It makes no network calls.

**2026-12-29: paired with a real phone** (build 947). The menu says when the phone is connected, or
when it was last here: nothing stays open between calls, so that is the last call that had its key.

**2026-12-29: first question from a real phone** (build 947, Claude Code 2.1.358): asked by voice, approved on
the card, answered in Terminal and read aloud. 947 doesn't show the answer in the conversation; the
phone change that does is a separate one.

**Claude Code's channel warning stays for now.** `--channels` takes only plugins on Anthropic's list, by default
the channel plugins in `claude-plugins-official`, and that marketplace doesn't take submissions through the
directory portal. A plugin in our own marketplace, or in the directory, still needs the development flag. A company
can allow it for its own people (`allowedChannelPlugins`), which needs the plugin form. So the program, the page
and the README say what the warning means. Getting onto Anthropic's list is a question for Anthropic, and the
owner's to ask.

**Checked 2026-12-29 on a Mac:** the owner opened the icon and its menu; the code in the menu reads as a
code; Claude Code and ChatGPT's own Codex both accept the tool (with throwaway settings); Apple notarised a
build. CI starts the Windows icon build, checks it listens and photographs its menu.
**Owed:** ChatGPT's and Claude's desktop apps looking at a picture; a real phone; a person on Windows; a run on Linux;
starting by itself at sign-in, not built.

**Order:** package with `NOTARY_PROFILE`, publish the GitHub release `v0.6.0` in `avenkin-desk`, then merge the page. Every package handed to anyone gets
a version of its own (owner, 2026-12-29).

## One key per phone (0.6.0, added 2026-12-29)

A security review found that the code carried the only key, for ever. Anyone who saw it once could reach the
computer and approve what an agent asks to do. One person may also have several devices.

- **The code** holds a secret that works once, for ten minutes. Making a new code cancels the one before. The
  computer keeps only the secret's hash.
- **The exchange** is `POST /v1/pair` with `{"code", "owner", "device"}`. `owner` is the name the person gave
  themselves and `device` is a short word such as "iPad"; both may be left out. The answer is
  `{"ok": true, "key", "name"}`. A code that is wrong, used or too old gets 403 `wrong_code`, and an eleventh
  phone gets 403 `too_many_phones`. It is the only address that answers without a key, and only on the
  computer's own networks.
- **The key** is the phone's own. The computer keeps its hash, and reads it again for each request, so a phone
  that is removed is shut out at once.
- **Paired Phones** in the menu, and `avenkin-desk phones`, list up to ten devices by owner and kind, and remove
  one or all. The computer says when a phone pairs.
- **From before 0.6.0:** the phone that is paired keeps working with its old key until the first one pairs with a new
  code. Then the old key goes.
- **Also in 0.6.0:** clicking an agent in the menu shows its folder in Finder or Explorer and never opens it. A
  command with any mark a voice could drop needs the phone's screen. The release script stops when its Go isn't
  the one CI uses.

**Owed:** a real phone. The new code needs the phone's half, in its own PR, and hasn't been run with one yet. Nobody
has looked at the new menu, and it has only been compiled for Windows.

## Codex (added 2026-12-29)

`avenkin-desk codex` does for Codex what `avenkin-desk claude` does for Claude Code, over the same wire
contract and the same link to the running program. The phone needs no change.

- **The way in** is Codex's own: `codex app-server --listen unix://PATH` runs the session,
  `codex --remote unix://PATH` is the usual screen on it, and Avenkin Desk joins as a second program. No
  research preview, no warning to accept. The bridge is `codex.go`.
- **A question** starts a turn, or is added to the one that is going. It shows on the screen like one typed
  there. A picture goes with it as a local file.
- **Approvals** reach the screen and the phone; the first answer counts and clears the other, and a prompt
  answered at the computer leaves the phone. The phone's yes covers that one request. A command outside the
  session's folder, extra permissions and file changes need the phone's screen. Changes the phone can't show
  are never offered to it.
- **Cancel** really stops Codex, which a channel can't do. Work that began at the desk is left going.
- **The answer** is Codex's final message, cut at a sentence to the length the phone reads out.
- **ChatGPT's desktop app** has no documented way to join its own sessions. `avenkin-desk codex` uses the
  Codex inside it, in a session of its own.

**Checked 2026-12-29** with Codex 0.180.0 itself and a stand-in for the AI: questions, a picture, approve,
deny (the command did not run), an answer at the computer, cancel, a question during other work, a new
conversation, quitting and closing the window. CI repeats all but the last two on Linux and Windows.
**Owed:** a real phone, and a real model.

## An agent asks the wearer (added 2026-12-29)

Asking the computer goes one way: the wearer starts, the agent answers. With `ask_user` any agent that has
the tools can also ask the wearer something partway through its work, and gets the answer as the tool's
result, in the conversation it is already in. That includes Claude's and ChatGPT's desktop apps, which
can't be asked from the phone. The agent has to choose to ask. The computer's half is `ask.go`.

- **On the wire** the open questions come with the messages: `GET /v1/messages` adds `questions`, each
  `{id, from, text, ageSeconds}`, for as long as the agent waits. `POST /v1/questions/{id}/answer` takes
  `{text}` or `{declined: true}`: 404 when nobody is waiting any more, 409 when it was already answered
  otherwise. A repeat of the same answer is fine.
- **Waiting.** Codex stops a tool after 60 seconds, and Claude Code after 30 minutes without a word. So a
  call says "no answer yet" after 45 seconds (ten minutes in Claude Code), with the question's id, and the
  agent calls again to keep waiting. A question is dropped two minutes after the last call, or at once when
  the agent is stopped or closed.
- **The phone** says the question under the rules a message follows, then listens once. What is heard is
  the answer, read back as it goes. It can also be typed, or not answered.
- **Not an approval.** The answer is the wearer's words. What an agent may do on the computer is still
  settled by its own prompts.
- **The question is someone else's text**: said and shown, never read as an instruction, and never sent to
  the wearer's AI.

**Checked 2026-12-29** with Codex 0.180.0 itself and a stand-in for the AI, including a wait past its limit.
Asked by Claude Code and answered from a phone the same day (P6). **Owed:** the desktop apps, and glasses.

## Check-ins, and answers without a wait (P7, added 2026-12-29)

**Check-ins.** "Ask my computer to fix the tests and check in every 30 minutes" is one request. The computer
keeps the time, since iOS doesn't run a timer for an app in the background. The computer's half is
`checkin.go`.

- **On the wire** `POST /v1/runs` takes `checkInMinutes` (5 to 240), and the run gives it back. A program
  from before this ignores it, so a phone that doesn't get it back says there will be no check-ins.
- **What is said** comes from the agent: Claude Code's `progress` tool, and what Codex says as it works.
  The newest word becomes a message at the time it is due, with its age when it is ten minutes old or more.
  An agent that said nothing is asked, and after 90 seconds the check-in says there is no news. Claude Code
  reads that request only when its turn ends, so the first message asks for updates too.
- **A phone out of reach** gets one check-in, then the answer. `GET /v1/messages` adds `runs`: the
  questions with check-ins that are open, or ended without the phone reading how. The phone follows one
  again from there after losing touch or being closed.
- **Limits.** Such a question is given up on after three hours without a word (twice the interval, if
  longer) in place of one, its prompts don't expire, and its answer is kept for a day.

**Without a wait.** The phone asked for messages every 30 seconds and for an answer every 4. Now it keeps one
request open: `?wait=25&since=<change>` is answered when there is something newer than `change`, a name each
answer carries (`hold.go`). The computer can't open a connection to the phone itself: iOS doesn't keep an app
listening for one in the background, and a request the phone holds open is as quick. It works on the home network and over
Tailscale alike, and never through the relay. An older program names no change and is asked as before.
**Measured 2026-12-29** on one Mac over its own Wi-Fi and Tailscale addresses, with encryption and a new connection each
time: 40 messages each, median 1 ms, worst 8 ms and 131 ms. The phone's own share isn't in that.

**Checked 2026-12-29** with Codex itself and a stand-in for the AI. **Owed:** a real phone, Claude Code
itself, and a real model.

## A conversation in a desktop app (added 2026-12-29)

A channel is chosen by a flag when Claude Code starts, and the documentation gives no way to do that in the desktop
app. So the conversation comes for the question: `wait_for_phone` (`wait.go`), in the tool every agent already gets
from `avenkin-desk mcp`, returns the next one, and `reply` and `progress` work as they do for a channel.

- The conversation gives itself a name the wearer can say. While it waits, or works on a question, it is a session
  under that name, so the phone needs no change.
- A question that arrives between two waits is kept for the next. After two minutes with nobody waiting the
  session closes, and a question nobody took is ended with the reason.
- Permission prompts stay on the computer: only a channel can pass them on.
- **Owed:** a try in Claude's desktop app and in ChatGPT's, with how long each lets a tool wait. Tests use a stand-in.

## A past conversation (P9, added 2026-12-29)

"In my tea conversation, add a green one" reaches a Claude Code conversation nobody set waiting. The owner asked for
it in the public release (2026-12-29), on unless switched off in the menu.

- **Finding it** (`past.go`): the conversations saved under `~/.claude/projects` in the last 90 days, newest first, by
  title, else by what was last asked. The format is Claude Code's own and may change, so only the ends of each file
  are read and a line that can't be read is passed over. Ones a script began are left out. Several that fit go back
  to the phone as titles with their age; the app never picks between them. The phone says which one it went to.
- **Not while it is open:** two programs writing to one conversation lose messages. `claude agents --json` names the
  open ones, desktop app included. If it can't be asked, nothing is sent. One opened during a question isn't noticed.
- **Carrying it on** (`background.go`): `claude -p --resume`, in the folder it last worked in, as a session of its own
  for that one question, so following, check-ins, cancelling and the menu work as they do for the others.
- **Permissions:** always the default mode, whatever the person's settings say. `--permission-prompt-tool` is a tool
  of ours beside the run, which puts the prompt to the phone; anything but a clear yes is a no.
- **The phone:** `code_agent` "start" with `conversation`; `POST /v1/conversations/runs`, an address of its own, so an
  older Avenkin Desk answers that it is too old and doesn't ask whichever session is open.
- **Anthropic's terms** let people use their own plan in Claude Code, and don't allow a developer to route requests
  through their users' plans. Whether this program running the person's own Claude Code is either isn't said.
  **Owed:** an answer from Anthropic.
- **Checked** with Claude Code itself and a stand-in for the AI: the same conversation goes on, in one file, and a
  no and a yes are each obeyed. **Owed:** a real phone and account, whether the desktop app shows what was added, and
  Windows with Claude Code itself.
- **Open and connected (0.5.3):** `claude agents --json` gives the process too, and the process beside a session
  tells the hub which one started it. When they match, the question goes to that session, though the menu names it
  after its folder. A session opened before 0.5.3 doesn't say, so it is opened again once.
- **Not built:** Codex's past conversations, and passing a question to one that is open and not connected.

## Decisions

1. **Where it lives:** in its own public repository, [avenkin-desk](https://github.com/straff2002/avenkin-desk), in Go, under the same licence
   (owner, 2026-12-29). A change to it no longer waits over an hour for the app's tests, and its downloads and
   reports are its own. Cost: a change to both halves is two pull requests, so each half must keep working with
   an older other half, as it already does.
2. **Starting a session from the glasses:** no new one. Carrying on a past one, yes (owner, 2026-12-29; P9).
3. **Idle detection at the desk:** dropped. The terminal prompt stays open beside the phone's, so there is
   nothing to route.
4. **Two steps to approve** ("approve", then "yes"): kept, because a prompt that arrives by itself would
   otherwise turn any "yes" said nearby into an approval. Worth a second look after P3.
5. **Choice questions** (Plan [IA](IA-agent-choice-questions.md)) wait for P0's finding. If Claude Code
   doesn't relay them, the program can offer Claude a tool for asking one.

## Dependencies

- **N** and **FE**: the harness, question identity, typed replies, terminal outcomes.
- **CN**: the picture that goes with a job.
- **OB**: "Connect your own agents", the gate this shares. OB is the other direction, where an agent
  speaks to the wearer.
- **BK** P0 and **BN** P1 (shipped): the Agent Mode gate and the consent prompt, unchanged.
