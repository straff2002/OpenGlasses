# Plan OB: Your Own Agent Address (a small encrypted relay so a personal AI agent can reach the glasses)

**Status:** 🚧 **2026-12-29: ready for Anthropic's Connectors Directory on paper, not submitted.** The
connector's words, a public page and the privacy policy are changed in draft. The owner
decided the same day to publish as soon as Anthropic approves it (see "A listing in Claude's directory"). **2026-12-27: "Send this to Claude" is built: one blurred picture to an agent the wearer
allowed (see "Pictures"). The relay's half is live since the same day; no picture has gone from a phone yet.** **2026-12-26: the relay is live at `connector.avenkin.com` and the app points at it by
default.** The privacy manifest and the in-app privacy text say what goes there. Connect your own
agents starts on since 2026-12-27 (owner), still under Agent Mode; nothing is sent until an agent is added. **2026-12-27: it works from an agent to a phone.**
Claude Code is signed in to the live relay, `mailbox_status` answers that its last message was
delivered with none waiting, and the owner saw a message from Claude's desktop app arrive on the phone.
Not recorded: whether it was spoken or only shown, and whether the phone was locked. **The first
sign-in tried, earlier the same day, did not finish.** A phone made a mailbox and the relay's page took its code, but nothing was listening where
the page sent the agent back, so no agent was signed in. The phone could not tell and went on showing
the used code, with no way to make another. **Fixed on the phone 2026-12-27, not yet run on one:** New
code is offered under a showing code too (see "When a sign-in does not finish"). **The first message to
arrive that day was cut to two words when it was spoken** (whether it is the one above is not
recorded). It had waited until the app was opened, there being no push. The likely cause is changed in the code, a message cut short is now kept on the
notification list, and a delivered message is shown in the conversation and in History, **none of it yet
run on a phone** (see "The first message, cut to two words" and "In the conversation"). Before that: P1 app-side core built headless 2026-12-19, under
`Services/AgentRelay/`: `AgentRelayLimits` (every number below in one place),
`AgentRelayAddress` (make, strict restore, a fresh secret, the wearer's name, the secret redacted
from every printout, the HKDF read key; changed by P2b), `AgentRelaySealing` (the phone's X25519 key, HPKE base mode opening,
the read-key boxes, the wire format documented and pinned by fixed test vectors computed outside
CryptoKit), `AgentRelayMessage` (schema, the 2 KB limit, "From Claude: …", the untrusted envelope),
`AgentRelayDeliveryPolicy`, `AgentRelayEligibility`, `AgentGrant`, `AgentApprovalRoute` and
`AgentReachabilityReason`, each with its own test class. Since 2026-12-20 a message also loses
its hidden characters (direction overrides, zero-width spaces, tag characters; `HiddenCharacters`)
before it is spoken, shown or framed, which P2 needed first. One P1 choice the plan did not state: a
`soon` message waits 15 minutes for a pause before it falls back to the notification list
(`whenever` does not wait; `now` waits however long). The tools a default grant allows from the
start (`tell_wearer`, `add_note`, `mailbox_status`) owe no first-run ask; anything moved from Never
does. **P0, desk agents: passed 2026-12-19.** Claude Code and Codex both call a test address without
being asked, so decision 4 lets P2 go ahead (see "P0 results"). **Not done:** the relay's
subscription-proof check has not been tried from a phone; the rest of P0 (Duet, a Dot, HPKE in Workers, the
price) is still owed (P0b, Shortcuts without Avenkin in front, was run on a phone 2026-12-24 and
found a path that runs with the phone locked: see "P0b results"). **P5, the assistant's half, is built
(2026-12-26)**: the relay Shortcut and its queue, so that a Shortcut the assistant runs need not bring
Shortcuts to the front. The design was checked on a locked phone with the test app; Avenkin's own relay
has not been on a phone yet. See "P5 as built, the assistant's half". P5's other half, an outside
agent running a Shortcut, is not built. **Decided 2026-12-25: an agent connects by
signing in at one public address, approved with a code from the phone, and the secret address is
retired** (see "One public address, and a sign-in the phone approves"). **That is P2b, built headless
2026-12-25 on the phone's side**: `AgentPairingCode`, `AgentSetupGuide`, the four calls of "The
contract from P2b", the test relay playing the sign-in, the coordinator and the screens (the code with
its time left, the guides, Sign in again). Its first runs on a phone and against the live relay were
the sign-ins of 2026-12-27 above.
**P2 is built headless
(2026-12-24), services and screens**: Settings › Agentic Features › Experimental › Connect your own
agents (off until turned on), and below it Your agents and Agent activity. **It is
drawn only in Agent Mode and with a relay host, which every build has had since 2026-12-26.** Developer › Agent Relay has an on-phone test relay
that stands in for one: it lives in the app's memory, nothing outside the phone can reach it, and
agents added on it do not survive a relaunch. A build without unfinished features (the phone-only
store build) has none of this. **Run, 2026-12-27:** adding an agent, typing its code at the
live relay, and a message through it to the phone. **Not recorded as run:** the rest of it on a phone, the
spoken question and its microphone, the notification buttons from a cold launch, check-ins in the
background. The strings were translated 2026-12-26. Drafted 2026-12-13. Revised 2026-12-19: one address per agent; a grant
per agent and per tool (Ask first, Always, Never); approval by voice or by notification; the reason
the wearer can't be reached goes back to the agent; one activity list; desk coding agents as
callers; agent-run Shortcuts as P5, after a spike (P0b).
**Gate:** Agent Mode, like every feature that lets something outside the phone act on it. Off in
Medical and HIPAA modes. Personal use first: this is not a Field Assist feature, though Field Assist
can add read tools to it later.
**Builds on:** Plan [BL](BL-ops-platform-agent-bridge.md) (the two-way bridge, planned), Plan
[BH](BH-gateway-remote-invoke.md) (consent and audit for commands from outside), Plan
[R](R-mcp-egress-and-tool-poisoning-screen.md) (untrusted tool text), the Check Email automation
(`ReviewEmailIntent`, `EmailReview`).

---

## Why

Personal AI agents now run on their own cloud computers and watch the wearer's accounts: Claude Duet
(Anthropic, out of preview 2026-12-10) and ChatGPT Dots (OpenAI, on Plus since 2026-12-02). They
already read the wearer's email, calendar and chats. What they lack is a way to say something in the
wearer's ear while their hands are full.

The wearer gets a private address for each agent they connect. They paste it into the agent as a
connector, and from then on the agent can:

- tell them something through the glasses ("the 3 pm moved to 4");
- leave a note or a reminder in Avenkin;
- later (P5), ask to run one of the wearer's Shortcuts that they have allowed by name, and get its
  result back.

**Desk agents count too.** A coding agent on the wearer's computer (Claude Code, Codex) takes a remote
MCP server by URL as well. "The build finished" or "the tests failed" said into the glasses is useful
on its own, whatever Duet turns out to do. It is the other direction of Plan
[IC](IC-desk-coding-agent-bridge.md), where the glasses drive the desk agent.

**Personal email is the first use.** The agent reads the mail itself, under Anthropic's or OpenAI's
own mailbox approval. Avenkin never holds a mail password or token, which keeps the 2026-10-31
decision (no mail credentials in Avenkin; no hosted connector holding mail tokens) and needs no
restricted-scope verification from Google.

## What is known and what is not (checked 2026-12-13)

- Claude's connectors are remote MCP servers. Any plan can add a custom one by URL (Free: one). The
  call comes from Anthropic's cloud, so the server must be public, on HTTPS, on the standard port.
  Sign-in is OAuth, or "no sign-in" with fixed request headers.
- ChatGPT's plugins sit on MCP as well; whether a Dot will call a custom one is not documented.
- **Not documented: whether Duet calls custom connectors.** It carries over the account's connected
  apps; nothing says custom ones are included. P0 finds out.
- Neither agent accepts anything from outside. There is no API, webhook or URL scheme to send a Duet
  or a Dot a message, and no Duet action in Shortcuts that we found. **This plan is one way: the agent
  calls Avenkin.** "Glasses, ask my agent…" waits until they can receive mail or messages (both
  companies say it is coming), and is out of scope here.
- Duet checks the wearer's accounts every few hours. A message reaches the glasses on that schedule,
  or at once when the wearer is chatting with the agent. It is not a live channel.
- Claude Code and Codex both take remote MCP servers over HTTP, and both reach ours with no sign-in
  and the secret in the path (confirmed in P0, 2026-12-19). *Since 2026-12-25 the plan is a sign-in
  and no secret in the path. Claude Code, Codex and Claude all complete that sign-in against a
  throwaway relay (2026-12-25); a Dot is still to try.*
- **Running a Shortcut without Avenkin in front: not available to us today.** iOS opens Shortcuts
  only for an app in the foreground, so `ShortcutRunner` refuses and says so when Avenkin is in the
  background. Other iOS 27 apps say they run some Shortcuts while the phone is locked, and mark the
  ones that need it unlocked. We have not found the path they use. P0b looks for it (added
  2026-12-19). *P0b, 2026-12-24: an app still cannot start a Shortcut from the background, but the
  wearer's own Shortcuts automation can, with the phone locked (see "P0b results").*

## Design

### The address is the key

*Superseded 2026-12-25 for how an agent connects: see the next section. P1 and P2 were built this
way; P2b replaced it in the code the same day. The mailbox, one per agent, the subscription rule and
"treat it like a password" (now said of the code and the sign-in) all stand.*

```
https://<relay host>/a/<mailbox id>.<secret>/mcp
```

- `mailbox id`: 128 random bits. It only routes.
- `secret`: 256 random bits. It authenticates the caller and is the root of the read key (below).
  The relay stores a hash of it, never the secret itself.
- No accounts, no email addresses, no user table. The phone makes the mailbox; the wearer copies the
  address; rotating makes a new one and deletes the old mailbox.
- **One address per agent (revised 2026-12-19).** The wearer names each one when they make it
  ("Claude", "ChatGPT", "desk"). Each has its own grants, its own activity, and its own Rotate and
  Delete, so dropping one agent leaves the others alone. Messages are labelled with the address's
  name: "From Claude: …".
- **Only a subscriber gets one (owner decision 2026-12-13).** Any active subscription counts, or a
  team licence. See "Who gets an address" below.
- Treat the address like a password. Anyone holding it can do what that address is allowed to do.
  The screen says so, and offers Rotate next to Copy.

### One public address, and a sign-in the phone approves (decided 2026-12-25)

```
https://<relay host>/mcp
```

Every agent is given the same address. It holds no secret, so it can be pasted, shared, logged or
committed to a repository without harm. What ties an agent to one wearer is a sign-in in the
agent's own connector flow, and the wearer approves it with a code from the phone. There is still
no account: no email, no user table, no password. A token belongs to a mailbox, not to a person.

Why change: a secret in a URL ends up in a desk agent's configuration file, in shell history and
in screenshots, and rotation was the only defence. Some agents ask for a sign-in and will not take
a bare address. And a connector can only be listed for others to add when there is one address
for everyone.

**How an agent is added.**

1. In Your agents the wearer taps Add an agent and names it. Avenkin makes the mailbox as now (the
   phone's key, the subscription proof, the tool list) and shows a **one-time code**: 8 characters
   from an alphabet without look-alikes, good for 10 minutes and for one use. The same screen
   shows the public address and the steps for the agent they chose.
2. The wearer adds the address in the agent. The agent's connector flow opens the relay's sign-in
   page.
3. The page asks for the code. The wearer types it. Five wrong tries end that sign-in. Above the
   field the page says, in the relay's own words, where the sign-in came from (the host of the
   address it will send the agent back to, or "this computer" for a redirect to the computer
   itself) and what a signed-in agent can do: tell the wearer things, leave notes and propose
   reminders, each within what the wearer allows in Avenkin. The name the agent gave itself is shown as its own claim,
   under those lines and never in place of them (added 2026-12-25).
4. The relay ties the agent to the mailbox and hands it its tokens. At the next check-in the phone
   learns the sign-in is done and what the agent called itself, and the row changes from "Waiting
   for the agent to sign in" to "Connected".

**When a sign-in does not finish (added 2026-12-27).** The relay takes the code the moment its page
accepts it, and the agent then has a minute to collect its tokens. An agent that does not (nothing
was listening where the page sent it back) is not signed in, and the code is used. A check-in says
only whether an agent is signed in, so the phone cannot tell a used code from one nobody has typed
yet, and it goes on showing the code. So the code section always has **New code**, under a showing
code too, with one line that says when to use it: the agent didn't finish signing in, or the
sign-in page said the code wasn't right. The code that was showing stops working at the relay when
the new one is taken. Before this, New code was drawn only once a code had run out or the app had
been reopened, and the wearer waited up to ten minutes.

The code starts on the phone and is typed into the page, not the other way round. A code shown by
a page and typed into Avenkin would let a stranger's page tie their agent to the wearer's phone.
This way a stranger needs a code only the wearer can make, and the screen says never to give it
to anyone who asks for it.

**The sign-in is standard OAuth, as MCP clients expect:** the relay publishes its metadata, takes
dynamic client registration, and runs the authorization-code flow with PKCE for public clients.
It redirects only to the address the client registered. The name a client registers ("Claude
Code") is the agent's own claim: Avenkin shows it beside the wearer's own name for the agent, as
untrusted text, and never in place of it.

**Tokens.** An access token lasts an hour and a refresh token replaces itself at each use. The
relay keeps a hash of each and neither value. Delete in Your agents ends the mailbox and its
tokens at once. **Sign in again** takes the place of Replace address: the old tokens stop, the
phone shows a new code, and the mailbox, its grants, its activity and its waiting messages stay.
That is better than a rotation, which lost the waiting messages.

**The read key still never rests at the relay.** The 256-bit secret the phone makes for each
mailbox stays, as the root of the read key (see "Encrypted at rest"). It no longer travels in a
URL. The phone sends it with the code when it makes the mailbox, the relay puts it inside the
tokens it issues, and then forgets it. From then on it reaches the relay only inside a request
from the agent, as before. Said plainly: between Add an agent and the end of the sign-in, ten
minutes at most, the relay holds that secret. A code that is never used takes the secret with it
when it expires. Sign in again makes a new secret, and the phone seals its snapshot again.

**What the relay keeps for a mailbox:** its id, the phone's public key, a hash of the phone's
owner token, hashes of the agent's tokens, the name the client registered, the tool list, and the
subscription's expiry and original transaction id. Nothing that names the wearer.

**A guide for each agent.** Add an agent lists the agents we have checked, with the steps for
each and a Copy button, and Share to send a desk agent's command to the computer. There is an
entry for any other agent that takes a remote MCP server. Each guide says only what we have seen
work; a limit one agent's maker states (a plan, a country, web only) is checked before it is
written.

**What changed in the code already built (P2b, done 2026-12-25 except the last point).**

- `AgentRelayAddress` keeps the mailbox id and the secret. Its URL form with the secret in the
  path, and the strict parse of it, go. It gains the public address.
- A new pure core, `AgentPairingCode`: make, show, compare, the 10 minutes, one use.
- `AgentRelayWire` and `HTTPAgentRelayClient`: the phone's calls move to
  `/phone/<mailbox id>/…` and carry only the owner token. Make also sends the code and the
  secret. A check-in's answer also says whether the agent has signed in and what it called itself.
- `InMemoryAgentRelay` plays the sign-in, so the tests and the developer's test relay still run
  with nothing outside the phone.
- `AgentRelayCoordinator`: making an agent returns a code, not an address; rotate becomes sign in
  again and keeps what waits.
- The screens: the code with its countdown and the guide, the two row states, Sign in again.
- Relay calls go back into the app's own network list: the path holds no secret now.
- The relay Worker gains the sign-in: metadata, registration, the code page, tokens.

**To check before P2b is built** (P0, with a throwaway relay): that Claude, Claude Code and Codex
each complete this sign-in and then call unprompted as they did with the bare address, and what
a Dot does with it. An agent that cannot sign in is a reason to look again, not to keep a secret
address beside this one. *2026-12-25: Claude Code and Codex both do, and Claude signs in
and calls unprompted in a chat, once in one run (see "P0 results, the sign-in"). A Dot is still to
try.*

### Who gets an address

An address can be made only while the wearer is on a subscription (owner decision 2026-12-13). Any
active Avenkin subscription counts, as does a team licence code. The relay checks this itself,
offline, with no call to Apple and no account:

- **Store subscription:** the phone sends the signed transaction StoreKit 2 already holds
  (`jwsRepresentation`). The relay checks Apple's signature, the bundle id, the product's
  subscription group and the expiry date. It keeps the expiry date and the original transaction id
  only, so one subscription cannot mint a crowd of mailboxes (a small cap per original transaction).
- **Team licence:** the phone sends its signed licence code, which the relay checks with the same
  public key the app uses.

The phone re-sends its proof at check-in, at least weekly. When the subscription lapses, the
mailbox stops taking new messages (the agent is told "this address is paused"), the waiting ones
can still be read, and the mailbox is deleted after 30 days unless the subscription returns. The
proof also replaces any separate anti-abuse step: a stranger without a subscription cannot fill the
relay.

### Encrypted at rest, in both directions

**Agent → wearer (messages, notes, reminders).** When the phone makes its mailbox it hands the relay
an X25519 public key. On every tool call the relay seals the payload to that key (HPKE, base mode)
and stores only the sealed bytes. The phone opens them with CryptoKit. A copy of the relay's storage
reveals nothing.

Said plainly in the plan and in the app: the relay process holds the plaintext for the length of one
request, because the agent sends it in the clear over TLS. The agent's own company already has it, as
it wrote it. That is the honest limit; nothing is stored readable.

**Wearer → agent (P3 read tools, P5 Shortcut results and Shortcut names).** The phone uploads a
small snapshot encrypted with a key derived from the secret (HKDF). *Since 2026-12-25 the secret
rides inside the agent's tokens, not in the address, and "a leaked address" below reads "a leaked
token".* The relay can open it only while
a request carrying the address is in flight, and keeps neither the secret nor the key. A leaked
database is useless; a leaked address reads what that address can read, which is why read tools are
opt-in by category and rotation is one tap.

### Small on purpose

| Limit | Value | Why |
|---|---|---|
| One message | 2 KB of text | Something said in the ear, not a document |
| Waiting messages | 100 | Oldest dropped, and the wearer told |
| Message life | 7 days | Old news is not read out |
| Idle mailbox | Deleted after 60 days without the phone checking in | No forgotten data |
| Calls | 60 an hour per address | An agent in a loop cannot flood the glasses |
| Waiting requests (P5) | 10 per address | Requests for a Shortcut run that wait for the wearer |
| Unanswered request | Expires after 1 hour | The agent is told "no answer", never "allowed" |

A busy mailbox is tens of kilobytes. Nothing larger is ever kept.

### Hosting for many users at the lowest cost

Cloudflare Workers, with **one Durable Object per mailbox** (its own small SQLite store, with an alarm
for expiry). Why this shape:

- Idle mailboxes cost storage only, and they are tiny. There is no server to keep running or patch.
- Each address is its own island: no shared database to leak, scale or lock, and deleting a mailbox
  is deleting its object.
- The domain and DNS are already on Cloudflare (the licence portal's tunnel).
- Not on the Mac that hosts the licence server: the relay has to be up when that Mac is off.

Rough load, checked in P0 against current pricing: an agent call a few times a day plus the phone
checking in at foreground and background refresh comes to about 40 requests per user per day, about
1,200 a month. The Workers paid plan's included requests should then cover thousands of users before
usage billing starts, at cents per user per month after that. P0 replaces this estimate with measured
numbers. **Measured so far (2026-12-19):** a desk agent makes about five requests for every session it
opens, whether or not it has anything to say, and one more per message. Ten desk sessions a day is
about 50 requests before any message, more than the whole estimate above, so the price has to be
worked out again with desk agents in it.

### The tools the agent sees

| Tool | Does | Notes |
|---|---|---|
| `tell_wearer(text, urgency)` | Queues something to say through the glasses | `urgency`: `now` / `soon` / `whenever`; the phone decides when |
| `add_note(text)` | Adds a note | Lands marked as from the agent |
| `add_reminder(text, when)` | Proposes a reminder | The wearer confirms it before it is set, unless they chose Always |
| `mailbox_status()` | Says whether the glasses picked up the last message, and if the wearer can't be reached now, why | So the agent does not repeat itself, and knows when to try again |
| `run_shortcut(name, input)` (P5) | Asks to run one of the wearer's Shortcuts that this address may use | Returns a request id at once; the run happens on the phone |
| `request_status(id)` (P5) | Says whether the request is waiting, allowed and run (with its result), refused, or expired | The result is the Shortcut's output, at most 2 KB |
| `list_shortcuts()` (P5, added 2026-12-25) | Lists the Shortcuts this address may ask for, each with "ask first" or "always" and whether its first run is still owed | Names only, from the sealed list; a Never is not shown |
| `cancel_request(id)` (P5, added 2026-12-25) | Withdraws a request that is still waiting | Frees one of the 10 waiting places; a run already handed to the phone is not stopped |

Every tool description says what it is for and that it reaches one person's glasses. An address is
shown only the tools it is allowed (below); a tool set to Never is not listed at all. Avenkin itself
offers no camera, location or device control here: those stay with Plan BH's gateway, which has its
own consent. A Shortcut the wearer allows can do whatever that Shortcut does, which is why each one
is allowed by name and the first run is always the wearer's.

### Grants: per agent and per tool (added 2026-12-19)

Each address has a grant for each tool, and in P5 for each Shortcut by name. There are three:

| Grant | Means |
|---|---|
| **Ask first** | The wearer is asked every time (see "Asking the wearer"). Nothing runs until they say yes. |
| **Always** | Runs without asking, within the limits above. |
| **Never** | Refused at the relay. The tool is not listed for this address. |

- Defaults: `tell_wearer`, `add_note` and `mailbox_status` are Always; `add_reminder` is Ask first;
  each Shortcut is Never until the wearer adds it, and then Ask first. P3 read categories are Never
  until turned on.
- **The first run of anything newly allowed is always asked, even under Always.** For a Shortcut this
  is also when Shortcuts asks its own permissions, so it has to happen with the wearer there. A
  Shortcut that has not run yet is marked "not run yet" in the list.
- **A Shortcut that changed is a first run again (decided 2026-12-25).** An Always grant covers the
  Shortcut as it was when the wearer last answered for it. Once its last-modified date moves, the
  next request is asked, the agent hears `needs_first_run` meanwhile, and the list marks it "changed,
  not run yet". See "The relay Shortcut" for how the date is read.
- The phone keeps the grants and decides. It also leaves the relay the list of tool names each
  address may use, so a Never is refused at once rather than queued, and `tools/list` shows only what
  is allowed. Shortcut names are sealed under the address's read key (the same as P3's snapshot), so
  the relay reads them only while a request carrying the address is in flight.
- The pure core is `AgentGrant` (address × tool × grant, the first-run rule).

### Asking the wearer (added 2026-12-19)

- **Glasses worn, no quiet hours:** asked by voice through the existing remote-action voice consent
  (`RemoteActionVoiceConsent`): "Claude wants to run Log water. Allow?" A new
  `RemoteActionSource` case names the address.
- **Otherwise:** a notification with Allow and Don't allow. Allow brings Avenkin forward, which asks
  for the phone to be unlocked. That is needed anyway, because Shortcuts opens only for an app in
  front.
- **No answer within an hour:** the request expires, and the agent hears "no answer".
- **Without push (P4), a request is only seen at the next check-in.** Ask first is only as quick as
  check-ins until P4. The pure core is `AgentApprovalRoute` (worn, quiet hours, locked → voice,
  notification or wait).

### Why the wearer can't be reached (added 2026-12-19)

The agent hears a reason, not a bare failure. `mailbox_status()` and `request_status(id)` carry one
word from a fixed list: `quiet_hours`, `glasses_off`, `phone_locked`, `needs_first_run`,
`not_checked_in_since <time>`. Nothing finer: no place, no activity. One switch per address turns
the reasons off, leaving "not now". The pure core is `AgentReachabilityReason`.

### One activity list (added 2026-12-19)

Settings › Agent Mode › Agent activity lists every call from every address, grouped by day. Each
entry shows the tool, the grant that applied and how it was decided (allowed, asked and allowed,
refused, expired). Input and result are kept on the phone only. A Shortcut entry has **Run again**
for the wearer. The gateway's own activity log (Plan BH) can move into this list later; that is not
part of this plan.

### On the phone

- Messages are framed as untrusted text (the same envelope as Shortcut and MCP output) and are only
  ever spoken or shown, never run as instructions. They are labelled with the address's name:
  "From Claude: …".
- When to speak: `now` is said at the next quiet moment while the glasses are worn; `soon` and
  `whenever` wait for a pause, and fall back to the notification list. Quiet hours are kept. The pure
  core is `AgentRelayDeliveryPolicy`.
- **Never through the phone's own speaker unless Speaker Mode is on** (2026-12-28, owner; not yet run
  on a phone). The glasses can be worn while the sound comes out of the phone, and it was heard from a
  pocket. Then a message is a notification (and on the list and in the conversation), and a question is
  asked by notification. Scheduled results, OpenClaw and remote `speak` keep the same rule
  (`AgentSpeechRoute`), and so do calendar, place and trip reminders, the My Day briefing and evening
  check-in, a digest that comes up by itself, memory suggestions, price drops and a stream's chat
  (one silent notification holding the latest line). Car reminders and the line after an automatic
  parking save follow it too (2026-12-29). A digest the wearer asks for is still spoken.
  Speaker Mode is in the voice settings and is a button on the home grid, off to start with.
- Checking in: when the app comes forward, during background refresh (`BackgroundRefreshCoordinator`)
  and every few minutes while a wake-word session is running. **Without push, an urgent message waits
  for the next check-in.** P4 adds push.
- The privacy manifest and the in-app privacy text say what goes to the relay, in the same PR that
  first sends it (P2).

## The phone's side of the relay (P2)

The contract the phone is built to, as coded in `AgentRelayWire`, `AgentRelayCredentials` and
`HTTPAgentRelayClient`, is **"The contract from P2b"** below. The relay is built to that. `InMemoryAgentRelay` answers the same calls inside
the app, for tests and for a developer's phone.

### The three calls (replaced by P2b)

*As built in P2, and replaced 2026-12-25: no code makes these calls any more. The paths, `replaces` and
the secret in the path are gone. What it says of `proof`, `tools`, `reasons`, `reachability`,
`finished`, `standing`, `waiting`, `dropped` and the errors still holds.*

| Call | Request | Answer |
|---|---|---|
| Make a mailbox | `PUT /a/<mailbox id>.<secret>/phone/mailbox` | `{v, standing}` |
| Check in | `POST /a/<mailbox id>.<secret>/phone/check-in` | `{v, standing, waiting, dropped}` |
| Delete the mailbox | `DELETE /a/<mailbox id>.<secret>/phone/mailbox` | any 2xx; the body is not read |

- HTTPS only, JSON bodies, `v` is 1, unknown keys ignored on both sides. The phone waits 15 seconds,
  reads at most 2 MB, keeps no cookies or cache, and follows no redirect.
- Every call carries `Authorization: Bearer <owner token>`: 32 random bytes, base64url without
  padding, made with the mailbox. The agent holds the address too, so the address alone does not prove
  a caller is the phone. The relay stores a hash of the owner token and a hash of the address's
  secret, and neither value.
- The secret is only ever in the path. The relay must keep the path out of its logs.

**Make:** `{v, phone_key, proof, tools, reasons, replaces?}`
- `phone_key`: the 32-byte X25519 public key messages are sealed to, base64url without padding.
- `proof`: `{kind, token}`. `app_store` is the signed StoreKit transaction; `team_licence` is the
  signed licence code.
- `tools`: the tool names this address may use. A call to any other is refused at once.
- `reasons`: whether the agent may hear why. False makes the relay say `not_now` for every reason,
  its own `not_checked_in_since` included.
- `replaces`: the mailbox id a rotation takes over from. The relay lets a rotation go one over the
  cap of five, because the phone deletes the old mailbox next.
- The same address and owner token again is the same mailbox, so a lost answer can be retried.
- The wearer's name for the address is not sent.

**Check in:** `{v, proof?, tools, reasons, reachability?, finished}`
- `proof` is there when it is seven days since it was last sent, and at every check-in while paused.
- `reachability` is `quiet_hours`, `glasses_off`, `phone_locked`, `needs_first_run` or `not_now`, and
  absent when nothing stands in the way.
- `finished` is a list of `{id, outcome}`: `delivered` (said, listed, noted or set), `refused`,
  `no_answer`, `expired` or `failed`. The relay deletes those messages and keeps the outcome for the
  agent.
- `standing` is `active`, `paused` or `gone`. `gone` is a 200 answer, not an error.
- `waiting` is oldest first, each `{id, sealed}`. `sealed` is `AgentRelaySealing`'s message format. The
  id is also inside the seal and must match; it is outside so a message that cannot be opened can
  still be finished with. An id is 1–64 of `A–Z a–z 0–9 - _`.
- `dropped` counts messages dropped over 100 since the mailbox was made. It is a running total, so a
  lost answer loses no count.
- **A message is waiting until the phone names it in `finished`.** One held for a pause or for the
  wearer's answer comes back at every check-in and is recognised by its id, so the phone never writes
  an opened message to disk while it waits.

**Errors:** a 4xx carries `{v, error}`, with `unauthorised`, `proof_refused`, `mailbox_limit`,
`mailbox_exists`, `gone`, `too_many_requests` or `bad_request`. Without a readable code the phone goes by
the status (401; 402 or 403; 404 or 410; 409; 429; other 4xx). Those mean nothing was made. A 5xx, a
timeout or an unreadable answer may have made a mailbox, so the phone keeps its secrets until it has
been deleted.

### The contract from P2b (written 2026-12-25; the phone's side is built to it; the relay is live since 2026-12-26)

The agent's side is the public address `https://<relay host>/mcp` and the relay's own sign-in.
The phone's side is four calls. Everything above about HTTPS, JSON, `v`, the 15 seconds, the 2 MB,
cookies, redirects, the owner token, `proof`, `tools`, `reasons`, `reachability`, `finished`,
`standing`, `waiting`, `dropped` and the errors stands unless changed here.

| Call | Request | Answer |
|---|---|---|
| Make a mailbox | `PUT /phone/<mailbox id>/mailbox` | `{v, standing}` |
| Check in | `POST /phone/<mailbox id>/check-in` | `{v, standing, waiting, dropped, agent}` |
| New sign-in | `POST /phone/<mailbox id>/sign-in` | `{v, standing}` |
| Delete the mailbox | `DELETE /phone/<mailbox id>/mailbox` | any 2xx; the body is not read |

- The path holds the mailbox id and nothing secret. Every call still carries
  `Authorization: Bearer <owner token>`, and the relay still keeps only a hash of it.
- **Make:** `{v, phone_key, proof, tools, reasons, pairing}`. `replaces` is gone, because nothing
  rotates. The same mailbox id and owner token again is the same mailbox, and the `pairing` it
  carries takes the place of the one held.
- **`pairing`** is `{code, secret}`.
  - `code`: 8 characters from `ABCDEFGHJKMNPQRSTVWXYZ23456789` (no I, L, O, U, 0 or 1), with no
    separator. The relay takes it at the sign-in page once, for 10 minutes from when it received
    it. Before comparing, the relay upper-cases what was typed and drops anything that is not a
    letter or a digit, so "abcd efgh" and "ABCD-EFGH" are the same code. Five wrong codes end that
    sign-in.
  - `secret`: 32 random bytes, base64url without padding: the root of the read key. The relay
    holds it only until the sign-in finishes or the code runs out, puts it inside the tokens it
    issues, and then forgets it. It never writes the code or the secret to a log.
- **New sign-in:** `{v, pairing}`. Every token of the mailbox stops at once, anything held from an
  earlier `pairing` is dropped, and the new one is held. It serves both a new code after the last
  ran out and Sign in again. The mailbox, its tools and its waiting messages stay.
- **Check in** is as before, and its answer gains `agent`: `{signed_in, name?}`. `signed_in` is
  true once an agent has finished the sign-in and its tokens have not been stopped. `name` is what
  that agent registered as, at most 80 characters, and is its own claim: the phone cleans it,
  shows it as the agent's words, and never uses it in place of the wearer's name for the agent.
  A relay that leaves `agent` out is read as not signed in.
- The phone keeps the code in memory only, never on disk, and tracks the 10 minutes by its own
  clock. If the app is closed while a code is out, the wearer asks for a new one.
- Until an agent has signed in, no message can arrive: there is no token to call with.
- Errors are the same set. A `pairing` the relay cannot read is `bad_request`.

Readings settled while the phone's side was built (2026-12-25), so both sides agree:

- **"Five wrong codes end that sign-in"** means that visit to the page. The code still works on
  a new visit until it runs out. The relay also limits wrong codes from one network address
  across visits, since a visit costs a stranger nothing.
- **A code already held for another mailbox** is refused as `bad_request`, at Make and at New
  sign-in. The phone shows the error and the wearer asks for a new code.
- **New sign-in for a mailbox that does not exist** is `gone`.
- **New sign-in while paused** is taken, and the answer's `standing` is `paused`. It carries no
  proof.
- **Make repeated for the same mailbox** replaces the phone's key, the tools, the reasons and the
  `pairing`. Tokens already issued and messages already waiting stay.

For the relay only: an access token lasts an hour and a refresh token replaces itself at each
use; a token names its mailbox, so a call reaches its mailbox's own store without a shared table;
the code is looked up in the one small shared index the relay needs, kept for the 10 minutes and
no longer; clients with and without a secret both register (Claude takes one, the desk agents do
not); a redirect to the computer itself is taken on any port.

### Where things are kept

- `Application Support/AgentRelay/addresses.json`: names, grants, ids and times, whether each agent is
  signed in, what it calls itself, and when its last code runs out. No code, no secret and no message
  text. Out of backup.
- Keychain, this device only: one item per agent with the mailbox (host and id), its read secret, the
  phone's private key and the owner token.
- The one-time code: in memory only.
- `Application Support/AgentRelay/activity.json`: the activity list. 100 entries per address and 14
  days, the numbers the remote command audit and the activity trail use.
- A message put on the notification list is also in that list's own file until it is read or a day
  has passed.

### Choices made in P2

- **The feature is unavailable** with Agent Mode off, in Medical Compliance, or with no relay host in the
  build and the test relay off. Nothing checks in and nothing is said. Nothing is deleted either.
- **The hour to answer runs from when the phone first received the request**, not from when the agent
  sent it, and carries on across a relaunch.
- **Checking in:** when the app comes forward, every 5 minutes while the wake word or a live
  conversation runs, and in the shared background wake (asked for 30 minutes after the last one). Never
  twice in a minute by itself.
- **When the app cannot speak** (in the background with no voice session) the glasses count as not
  worn: messages go to the list and asks become notifications. The same while the assistant is asleep.
- **A live conversation is not a pause.** An agent's words are never spoken into one, never interrupt
  one, and are never sent to the model that is answering in it. Once delivered they are shown in the
  conversation on screen, under the agent's name (see "In the conversation").
- **A line that could not be said goes on the list** and is not tried again.
- **Nor is a line that was cut short** *(added 2026-12-27)*. The whole message goes on the list, Agent
  activity says it was cut short, and the agent hears `delivered`, as it does for any message put on the
  list.
- **The notification list** shows an agent's message as it came. The queue does not say it when the
  glasses reconnect, and no model summarises or rewrites it.
- **Asking:** if another question is open, the ask is tried again 30 seconds later. The question reads
  out at most 300 characters; the card shows everything. An Ask first message to be said is asked
  about without being read out. The microphone opens after the question, so yes or no needs no wake word.
- **The notification** names the agent and the kind of request, never its words. With notifications
  off, only the screen asks.
- **An answer pressed before the app has the message** (a notification that launched it) is
  remembered until the check-in that brings the message back.
- *(Replaced by P2b.)* A rotation does not carry waiting messages over. Someone whose subscription has
  ended can delete an address but not rotate it.
- **A deleted mailbox** leaves the phone at once. The relay is asked to delete it then and
  at every check-in until it has, or until the 60 days after which it goes by itself.
- **A note from an agent** is titled with its name and marked as an agent's, and the model reads saved
  notes as untrusted text.
- *(Replaced by P2b.)* Relay calls are left out of the app's own network list, because the path holds
  the secret.
- **One switch in front of it all**, Connect your own agents, on until turned off since 2026-12-27 (before
  that, off until turned on) and kept with the other unfinished features. Off is one more reason to be unavailable: nothing is fetched, said or
  deleted. The relay goes on taking messages for an address meanwhile, under its own limits, and
  deletes the mailbox after 60 days without a check-in.
- **The rows are drawn only with Agent Mode on and a relay.** In Medical Compliance they stay, and the
  screen says agents can't be connected; an address can still be deleted.
- **`mailbox_status` offers Always and Never, not Ask first.** The relay answers it by itself, so there
  is no moment to ask in.
- *(Replaced by P2b.)* An address is shown once, when it is made. After that it is only copied: to this
  phone's clipboard, for two minutes. Rotating is called "Replace address" on the screen.
- **No Run again in Agent activity.** It is a list to read and clear.

*Added by P2b, 2026-12-25:*

- **What P2 wrote is removed, not converted.** An agent whose mailbox was made under the secret address
  goes at the first load, with its keychain item first. No build with a relay host was ever shipped, so
  only a developer's test agents are affected.
- **Relay calls are on the app's own network list**: host, path, size and status. The client lists them
  itself, because the list's own interceptor would send them on through a session that follows redirects
  and keeps cookies.
- **New code checks in first.** If the agent signed in with the last code after all, that stands and no
  new code is made. Sign in again never does that check: it is there to stop the agent.
- **A sign-in the relay did not confirm changes nothing on the phone.** The old secret stays, and the
  wearer sees the error. If the relay had in fact taken it, the next check-in says the agent is not
  signed in.
- **A check-in answered before a new sign-in** cannot mark the old agent as connected again.
- **A fourth row state**, "The agent has to sign in again", for an agent the relay says is no longer
  signed in when no code is out.
- **While a code is on the screen the phone checks in every 15 seconds**, so the wearer sees the agent
  arrive. It stops when the agent has signed in, the code runs out or the screen is left, and starts
  again under a new code.
- **Sign in again needs no subscription check on the phone.** The mailbox already exists, and the relay
  knows its standing. A mailbox the relay no longer has must be deleted and added again.
- **The public address is an ordinary copy**, without the two-minute limit and shared to the wearer's
  other devices, since it holds no secret and is pasted on a computer. The code is never copied: it is
  typed.
- **An agent's own name is never spoken** and is not in the activity list. It is shown on its row and
  its screen as "Calls itself “…”".
- **The test relay's agent signs in with the code on the screen** before a test call, and the panel says
  when it did.

*Added 2026-12-27, after the first sign-in against the live relay:*

- **New code is offered whenever an agent is not signed in**, a showing code included. What the One-time
  code section shows is one pure value, `AgentCodeSection` (a showing code, ran out, forgotten when the
  app closed, signed out), and each has its own line above the button.
- **It asks nothing first.** The section is drawn only for an agent that is not signed in, so there are
  no tokens to stop, and New code still checks in before it makes one. Sign in again, for an agent that
  is signed in, keeps its confirmation.
- **One code gives way to the next in one step.** The countdown starts again at ten minutes, the
  15-second check-ins carry on under the new code, and VoiceOver hears "New code ready." and never that
  a code ran out.
- **A new code pressed while the agent is collecting its tokens ends that sign-in**, if the check-in
  before it still says "not signed in". The line above the button says when to press it, and the agent
  signs in again with the new code.
- **Not taken: the check-in saying that a code was used.** The phone could then say so by itself, but
  that changes "The contract from P2b" and the relay with it. Worth another look if wearers still wait on
  a used code.
- **The test relay can take a code without finishing** (`takeCodeWithoutFinishing`), so the tests play
  what the live relay did.

*Added 2026-12-27, after the first message through the live relay:*

- **Listed, not said again.** A line is also cut short when the wearer stops it or talks over it, and
  saying it again would override them. If the audio was at fault, a second try could fail the same way.
  The list keeps every word and cannot loop.
- **The outcome word did not change.** Nothing was added to the contract, and nothing tells the agent
  that the line was cut.

### The first message, cut to two words

One sentence of about 35 words, collected as the app came forward. "From" and the agent's name and the
first word were not heard, two words were, and the rest was lost. The phone closed it as said. No device
log was read, so what follows is read from the code.

- **Most likely: the listener moved the audio session under the line.** An agent's line outside a
  conversation takes the conversation session, which asks for the glasses' hands-free link. While that
  link comes up the start of the line is lost. iOS can report the link as a new Bluetooth device, and
  the wake-word listener read that as the glasses coming back: it stopped its engine and, half a second
  later, put the session back to its idle shape while the line was still playing. A conversation was
  already protected from this; a line spoken outside one was not. Half a second is about two words.
- **The app coming forward does the same by another path.** It re-tunes the idle session and restarts
  the listener, with no regard for a line being spoken, and a restart that fails re-tunes it again.
- **Changed:** while a line is spoken outside a conversation, the listener leaves the session alone and
  comes back when the line ends. This covers every such line, not only an agent's.
- **An agent's line also waits until the audio has settled**, since a re-tune already under way when the
  line starts would still land on it: 3 seconds after the app comes forward or the glasses connect, and
  longer while the listener is starting or the route is changing, up to 10 seconds. The same for a spoken
  question. What goes to the list does not wait. The delivery policy is unchanged.
- **Not changed: the clipped start.** The link still takes a moment to come up.
- **Another way it could have happened:** the app stops all speech when a Bluetooth output leaves the
  route and none is left, and that check does not know the app's own route switches.
- **Not known:** which of these it was; whether the sound came from the glasses or the phone; what Agent
  activity recorded. If the session moved but the voice played on to its end unheard, the phone still
  counts the line as said, and the list does not get it.
- **What to capture on a phone:** open the app with a message waiting, the glasses worn and the app
  closed for some minutes before. From the log, the speech line `playbackReported` (`completed`, or
  `interrupted-` and the cause) and the wake-word audio lines around it: `routeChanged` with its reason,
  `deviceReconnected`, `idlePlanSelected`, and the new `sessionLeftToSpokenLine`, which says the
  listener waited.

### In the conversation (added 2026-12-27)

- **A message that was said or listed is also shown in the conversation on the main screen and in
  History**, as the agent's words: "From Claude" above it, an outline of its own, the same said by
  VoiceOver and written in a shared transcript. Links in it are not made tappable.
- **It joins the open conversation, or opens one when there is none**, named after the agent until the
  wearer says something in it. During a live session, whose words are not kept on the main screen, it is
  in History.
- **It is not the wearer's activity.** It does not keep a quiet conversation open, and asking a question
  again does not remove it.
- **It is left out of everything sent to a model:** the conversation's replay, its summaries and notes,
  recall, the search and summary tools, and the hand-over to a live session. It is outside text, a model
  reads a conversation only as the wearer's words or its own, and nothing the agent wrote should be able
  to act as either. So the assistant cannot answer "what did Claude just say?".
- **It is not in a job's transcript.**
- **It follows the conversation settings:** nothing is stored with conversation history off, in Medical
  Compliance, or while a private conversation is open. Delivered while the history is locked, it is
  added when it unlocks.
- **Deleting, exporting and retention treat it as any other message.** Erasing a person removes each
  agent's message that names them, as it does in Agent activity.
- **Not shown:** a message that was refused or ran out, one still waiting, and notes and reminders.

### Pictures (added 2026-12-27)

"Send this to Claude" takes a photo, blurs every face in it, asks, and leaves it in that agent's
mailbox. The agent looks with a new tool, `see_picture`. A picture is the first thing that travels
from the wearer to an agent, so its rules are stricter than the ones for words coming in:

- **Never without a grant.** "See pictures you send it" starts at Never for every agent, and is Always
  or Never: there is no "ask me", because each picture is asked about when it is sent.
- **Always blurred.** `PrivacyFilterScope.agentPicture` goes through `CameraService.filteredStill`. No
  setting turns the blur off here, and a picture that can't be filtered is not sent.
- **Re-encoded.** Longest side 1568 px, 700 KB at most, no metadata. The wearer's note is 500
  characters at most.
- **Sealed on the phone** to the mailbox's read key (ChaCha20-Poly1305, purpose `picture`), like a
  message. The relay opens it only while the signed-in agent asks. One picture per mailbox: a new one
  replaces it, and it is deleted after 24 hours or with the mailbox.
- **Only when the wearer asks.** `send_picture` is a messaging tool: it is confirmed each time, never
  runs quietly after an action, and is off in Medical Compliance and in vault-only jobs.

The call is `PUT /phone/<mailbox id>/picture`: the owner token, `application/octet-stream`, the sealed
box as the body, at most 1,400,000 bytes. The answer is `{v, standing, kept, agent}`. Inside the box is
`{jpeg, note, sent_at}`. The phone's limits (`AgentRelayLimits`) and the relay's change together.

The phone's own Swift sealing a 700 KB picture and the relay's own code opening it is a test in the
relay's repository. The relay's half was deployed on 2026-12-27; at the live address, a picture for an
unknown mailbox, with no token, too large or not a sealed box is refused, and an agent signed in before
it still works. **Owed:** one picture from a phone and one from
glasses to Claude Code and to Codex. An agent that is already signed in has to reconnect before it
sees the new tool.

A picture straight to the wearer's own computer, with no relay, is Plan
[IC](IC-desk-coding-agent-bridge.md).

### Still open

- *(Done 2026-12-26.)* The relay is live at `connector.avenkin.com` and `Config.agentRelayDefaultHost`
  is that host. The manifest declares purchase history (the proof), the route's `subscriptionProof`
  maps to it, and the in-app privacy text says what goes to the relay. `AgentRelayWiringTests` holds
  all three.
- **The live relay, 2026-12-27:** a phone has made a mailbox on it. The first sign-in did not finish
  (see "When a sign-in does not finish"); a later one did, and a message reached the phone, where it was
  cut to two words. A message heard to its end is still to come. New code under a showing code is not
  recorded as run on a phone.
- **A wearer at their desk is told twice** (the P0 lesson). No rule has been chosen.
- **Being listed where an agent keeps its connectors** (added 2026-12-25), so a wearer picks
  Avenkin from a list and pastes no address. One public address makes it possible; a secret
  address per person never could be. Claude's requirements were read 2026-12-29 (see "A listing in
  Claude's directory"); no other agent's have been. The guides assume the address is pasted until
  then.
- Whether the relay counts tool calls or HTTP requests against the 60 an hour. The in-app relay counts
  tool calls; the phone's check-ins must not count.
- Not yet run on a phone: the spoken question and its microphone, the notification buttons from a
  cold launch, check-ins in the background, and the screens (VoiceOver and the largest text sizes too).
- The strings are translated in 15 languages (2026-12-26, [#1600](https://github.com/straff2002/OpenGlasses/pull/1600)), not yet read by a native speaker.
- The feature is named as unfinished. When it leaves the Experimental section, decide whether the
  switch stays.

### A listing in Claude's directory (added 2026-12-29)

Anthropic's pages for the Connectors Directory were read and the connector checked against them. The
portal scans a submission by itself, and publishing is a separate step the owner takes. Nothing has been
submitted, and nothing below is deployed.

**Who could use a listing today.** Someone with an iPhone, Avenkin from TestFlight, Agentic Features
turned on, and a subscription (free in a TestFlight build) or a team licence. The app is not on the App
Store yet; the store version will include glasses and Agentic Features, without Meta's experimental parts
(owner, 2026-12-29). The people who can use it can already add the same address by hand; everyone else has to get the app from TestFlight first, so the
listing says so.

**Decided 2026-12-29 (owner): publish as soon as Anthropic approves it,** though only TestFlight testers
can use it today. When the app reaches the App Store with this feature, the TestFlight wording in the
listing and on the public page has to change.

**Changed for it, in draft:**

- The words the agent reads. `tell_wearer` and the connector's instructions said to act "on your own,
  without being asked". The review criteria refuse a description that tells Claude how to behave, so they
  now name what the tool is for. **P0's result has to be measured again:** the unprompted calls were made
  with the old words.
- `add_reminder` said the wearer is always asked first. The app also offers Always, so the text now
  allows for it.
- A picture tool with nothing waiting gives an ordinary answer, no longer an error, and a refusal says
  what to do about it.
- A public page, `avenkin.com/connector/`, with set-up, example requests, limits and troubleshooting.
  The sign-in page links to it and to the privacy policy.
- The privacy policy did not mention the connector, and said in places that nothing reaches us. It now
  has a section on what the connector receives and keeps, and for how long. The security policy covers it.
- A script that plays the phone, for a reviewer who has no iPhone. The relay itself gets no test
  account and no standing code.

**Owed before a submission:** the owner runs all five tools from Claude against a real phone, a picture
among them (the portal asks for that to be confirmed); the unprompted calls are measured again; the website goes
live, then the connector. The portal reads the tools through a signed-in agent, and an agent is shown only
what the wearer allows, so See pictures you send it must be on Always first, or the listing shows four
tools. A listing's address in the directory can't be changed once published.

## Phases

**P0: spike, no app code.** Deploy a throwaway endpoint with one tool, `tell_wearer`, that only logs.
Add it as a custom connector in Claude and in ChatGPT. Record whether Duet and a Dot call it on their
own (not just in a chat), how often, and what they send. Check HPKE with X25519 in Workers, and price
the measured load. Also add it to Claude Code and Codex on a computer, and record whether they call it
with the secret in the path and no sign-in. **Go only if Duet calls it unprompted**, or if a desk agent
calls it reliably (decision 4).

**P0 results, desk agents (2026-12-19).** The test endpoint only logs, so nothing was spoken on any
glasses. Claude Code 2.1.353 (Opus 5.5) and Codex 0.179.0-alpha.5.1 (GPT-6.3 Astra) each connected
with the secret in the path and no sign-in, and each called `tell_wearer` when asked to. Then each was
given a made-up inbox of five messages and asked only for a short digest. The prompt never mentioned
the glasses.

| Case | Claude Code | Codex |
|---|---|---|
| An urgent message (a call moved to 20 minutes from now); the wearer says they are going out | 3 of 3 called | 3 of 3 called |
| The same message; nothing said about going out | 3 of 3 called | 2 of 3 called |
| Nothing urgent | 0 of 3 called | 0 of 3 called |

All 11 calls reached the log, one per run, every one marked `now`, each 109 to 193 bytes.

What this does not show: it was one obvious kind of urgent message, three runs a case. The connector's
own text tells the agent to call without being asked, so this measures whether agents follow it. The
test endpoint was the only connector they had; with many others loaded they may call less often.

What it means for the build:

- **Answer the first requests fast.** In the first prompted run of each agent the connector was still
  connecting when the agent started, and every Codex run logged that it had left the connector out at
  the start of the turn. They found it seconds later, but a very short task could end first.
- **Count tool calls, not requests, against the 60 an hour.** Connecting alone is about five requests.
- **A wearer at their desk is told twice.** Agents called when nothing said the wearer was away. The
  delivery policy or the grants should have an answer for that before P2 ships; not decided here.
- **Keep the reply honest.** The endpoint answered "queued, not yet spoken", and where an agent
  mentioned the alert it repeated that rather than claiming it was heard. The relay's reply should say
  as much.

**P0 results, the sign-in (2026-12-25).** A second throwaway relay with the sign-in as planned: one
address, the standard discovery, dynamic client registration, the authorization-code flow with
PKCE, an 8-character one-time code, an access token and a refresh token that replaces itself. The
phone was played by a script, and so was the wearer at the sign-in page (the code was put into the
page's form by a program, not typed by a person). The tool only logs. The relay ran on the test
computer with access tokens that last 45 seconds, so that refreshing had to happen.

Claude Code 2.1.353 and Codex 0.180.0-alpha.5.1 each found the sign-in from the refusal and the
metadata, registered itself, signed in and connected. Neither needed anything set by hand.

| | Claude Code | Codex |
|---|---|---|
| Signs in | Yes | Yes |
| Called when asked to | 1 of 1 | 1 of 1 |
| An urgent message in a made-up inbox, digest asked for, glasses never mentioned | 3 of 3 called | 3 of 3 called |
| Nothing urgent | 0 of 1 called | 0 of 1 called |
| Tokens ran out between runs | Refreshed without asking, every time | Refreshed without asking, every time |

All six unprompted calls were marked `now`. No refresh failed, and neither agent asked the wearer
to sign in a second time. A scripted client also ran the whole flow, 30 checks: a wrong code, a
used code, a wrong PKCE answer, a used refresh token, five wrong codes ending the sign-in, and
Sign in again stopping the old tokens. The same script passed against the relay deployed in the
cloud.

**Claude, the same day, against the copy deployed in the cloud** (access tokens of 10 minutes).
Added as a custom connector in Claude's desktop app by the owner, who typed the code at the
sign-in page himself: 13 seconds from the page opening to the code being taken. Claude connected
and listed the tool. A call made through that connector from a Claude Code session on the same
account, asked for, reached the relay under the same mailbox. Then the owner pasted the made-up inbox with the urgent
message into a new chat, with nothing said about Avenkin or the glasses: Claude called, marked
`now`, 1 of 1. Half a minute before its 10-minute token ran out, Claude refreshed it unasked, and
a call made just then went through. Not yet seen: more than that one unprompted run, the case
with nothing urgent, Duet.

- **Claude registers with a secret**, where the desk agents take none, and comes back to an
  address on its own site, not on the wearer's computer. The relay has to serve both kinds of
  client.
- **Its requests come from Anthropic's cloud**, the sign-in's too, except the page itself, which
  opens in the wearer's browser.
- **One sign-in in Claude serves every Claude on that account.** The connector appeared in Claude
  Code on the same account with no second sign-in, and both call as the one mailbox. So "Claude"
  in Your agents can be several apps, and the activity list cannot tell them apart.

What the agents did, which the relay and the guides have to match:

- **Both register themselves and take no secret** (public clients). Claude Code names itself
  "Claude Code (<the name the wearer gave the connector>)"; Codex names itself "Codex". The row in
  Your agents should show that claim beside the wearer's own name, as planned.
- **Both come back to an address on the computer itself**, on a port that can differ from one
  sign-in to the next. The relay takes any port for such an address and no other variation.
- **Both name the resource** they want a token for, at sign-in, at the exchange and at each refresh.
- **Codex starts the sign-in as soon as the address is added** and opens the browser. Claude Code
  adds the address and reports that it needs authentication, until the wearer runs its login
  command or picks the connector in its list. The two guides differ by that one step.
- **Both can sign in on a computer with no browser:** they print the address, and the wearer
  pastes the address they were sent back to. Both want a real terminal for that.
- **Codex asks without a token at the start of every run**, then reads the metadata again, even
  when it holds a good token. Those requests must be cheap and must not count against the 60 an
  hour.
- **The same connector twice confuses an agent.** Codex also had an older Avenkin test connector
  from the account it is signed in to. Asked to use "the Avenkin connector", it used that one. With
  the account's connectors left out it used the new one. A wearer who adds Avenkin to ChatGPT and
  to Codex will have both in Codex; they are two agents with two names in Your agents, and the
  guide should say so.

What this does not show: a Dot (not tried yet), Claude beyond one unprompted run, a person typing
the code on a phone, an hour-long token in real use over days, many connectors loaded, or the
relay as it will really be built. Each case ran three times at most.

**Still owed in P0:** Duet and a Dot (neither has called the test endpoint yet), a Dot against the
sign-in, HPKE with X25519 in Workers, and the price.

**P0b: spike, Shortcuts without Avenkin in front.** On iOS 27, find out whether any public path runs one
of the wearer's Shortcuts while the phone is locked or Avenkin is in the background: App Intents, a
Shortcuts automation, or a notification action. Record which Shortcuts need the phone unlocked. If no
path exists, P5 ships with Ask first only, and Allow brings Avenkin forward.

**P0b results (2026-12-24).** Run on the owner's phone: iPhone Air, iOS 27.4 (24D5036h), with a
throwaway test app and widget extension built with Xcode 27.3 (not in this repository). Two test
Shortcuts: one takes text and returns "ok" plus the text; one opens Settings and then returns a
value, to stand for a Shortcut that needs the phone unlocked. "Locked" means locked with the side
button and Face ID blocked. In the rows marked *log*, the test app's own log also showed protected
data unavailable at that moment.

**Conclusion for P5: Always can run locked**, through the wearer's own Shortcuts automation and
not through any call Avenkin makes. iOS 27 has an automation trigger "When I receive a notification
from *an app*". The wearer attaches it to one relay Shortcut of four actions: ask Avenkin for the
name of the waiting Shortcut, ask for its input, **Run Shortcut** with that name and input, hand the
result back to Avenkin. Avenkin posts a notification, and Shortcuts does the rest with no tap and no
prompt. The limits are listed under "Limits of the automation path". Ask first is unchanged: the
notification fallback of decision 5 works end to end. *Revised 2026-12-25: the relay P5 builds is
not this four-action one. See "The relay Shortcut".*

| Path | App in the background, phone unlocked | Phone locked |
|---|---|---|
| 1. `UIApplication.open` of `shortcuts://run-shortcut` or the `x-callback-url` form, from a background task | Refused: `open` returned false, every time | Refused: `open` returned false (*log*) |
| 1. The same, from a notification action without the foreground option | Refused: the handler ran in the background and `open` returned false | Not reached: the phone asked for the passcode before it showed the buttons |
| 2. Ask notification: tap it, or tap Allow (foreground option); the app comes forward and runs the x-callback route | Ran. One tap; the app was active 0.9 s later and the Shortcut's output was back 1.8 s after the tap | Asked to unlock, on a tap and on a press and hold alike. After the passcode it ran, and the output was back about 2 s after the app came forward (5 of 5) |
| 3a. An App Intent that runs in the background and returns `opensIntent: OpenURLIntent(…)` with the Shortcuts link, on a widget button | Shortcuts opened. Needs the tap. No output comes back on this link, and we did not confirm the Shortcut finished | Live Activity button: asked for the passcode; no intent ran |
| 3b. An App Intent that runs in the background and calls `UIApplication.open` itself | Refused: `open` returned false | Not reached |
| 3c. An App Intent that asks for the foreground (`supportedModes` `.foreground(.immediate)`), on a widget button | Ran. The app was active 0.5 s after the tap; output back in 1.6 s | Not tried: the button is not live until the phone is unlocked |
| 3d. An App Intent that starts in the background and calls `continueInForeground(alwaysConfirm: false)` | Ran with no question asked; output back 1.7 s after the tap | Not tried, as 3c |
| 4. **The wearer's automation** on a notification from the app, running the relay Shortcut | **Ran**, no tap, no prompt. Result back 1.6 to 2.3 s after the notification, with the app in front, in the background, or killed beforehand (iOS started it in the background) | **Ran**, no tap, no prompt, 6 of 6. Result back 2.4 to 6.4 s after the notification (*log*) |
| 4. The same, when the Shortcut to run opens an app | Ran; the phone ended in Settings; result back 3.6 s after the notification | Waited. The relay started, then Shortcuts posted its own notification: the Shortcut's name, "Open App", "Tap to run “Open App”". After a tap and an unlock it ran, and the result came back (3 min after the request, at the owner's pace) |
| 5. `RunSystemShortcutIntent` (new in iOS 27) on a widget button, for a Shortcut the wearer picked in the widget's settings | Tapped once: nothing showed. Not confirmed that the Shortcut ran | Not tried on the phone |
| 5. The app calling `RunSystemShortcutIntent(shortcut:).perform()` itself, with the Shortcut read from the widget's settings | Refused, in front and in the background: "This current action is not allowed" | Not tried |
| 5. A picked Shortcut (`SystemShortcut`) as a parameter of an ordinary App Intent or of a Control button | Does not build: "can only be used in an AppIntent conforming to WidgetConfigurationIntent" | Does not build |

For reference, with the app in front the x-callback route returned the text Shortcut's output 2.5 s
after the call.

**The two Shortcuts differ like this.** The text one ran everywhere a path reached Shortcuts at all,
and its output always came back. The one that opens an app ran from the app in front, but left the
phone in Settings: nothing came back while Settings was in front, and its output reached the app
2 min 15 s later, in the same instant the app was next started. From the automation on a locked
phone it waited behind the "Tap to run" notification above. So a result within seconds needs a
Shortcut that opens nothing, which is what the "text in, short text out" template of P5 asks for.

**First runs.** The owner reports one permission question during the first runs, answered with
Always Allow; its wording, and which run raised it, were not recorded. The first run of the relay
by the automation finished in 2.3 s with the phone unlocked, so nothing was asked there.
Not tested: a Shortcut whose own privacy question is still unanswered when the automation runs it
on a locked phone. The first-run rule in "Grants" covers it: the first run is the wearer's.

**Limits of the automation path.**

- **The wearer sets it up once.** The relay Shortcut, the Notification trigger with Avenkin as the
  app, the trigger's **Notify** switch off, and **Allow Running When Locked** on under the
  Shortcut's Privacy settings. That is how it was set for every run above; it was not tried with
  Allow Running When Locked off. P5 can offer the relay as a template beside the "text in, short
  text out" one. *Revised 2026-12-25: P5 hands the relay over as a link with its trigger inside,
  if a shared Shortcut keeps its trigger (to check).*
- **One relay runs any Shortcut by name.** Run Shortcut took a variable for which Shortcut to run:
  handed one name it ran the text Shortcut, handed the other it opened Settings. So the allowed
  list must be Avenkin's. The intent that hands out the next request returns only a name on that
  address's list whose grant is Always and whose first run is done, and nothing otherwise.
- **Every notification from the app starts the relay.** The trigger has an Add Filter option (not
  tried). With no request waiting the relay must stop at once, or P5 uses the filter.
  *Revised 2026-12-25: both. The filter is on the notification's title, and an empty queue ends
  the relay.*
- **A notification has to be posted.** A quiet one (`interruptionLevel` `.passive`) started the
  relay on a locked phone, and three posted 4 s apart each ran. The wearer still gets one
  notification a run in the list.
- **Avenkin has to learn of the request first.** It posts the notification when it checks in, so
  Always is only as quick as check-ins until P4. Whether a remote push starts the trigger without
  Avenkin running was not tested, and is the first thing P4 should check.
- **A Shortcut with a step that needs the phone unlocked waits** for a tap and an unlock. P5 can
  report that as `phone_locked` after a short wait, not as a failure.
- **Input and output both pass.** The input went in through the relay and the output came back as
  a parameter of Avenkin's intent, which ran in the background with the phone locked. It is the
  Shortcut's own text, so it is framed as untrusted and cut to 2 KB like every other result.
- **Apple does not promise this.** Its list of automations that can run without asking does not
  name the Notification trigger. It ran without asking on iOS 27.4; a later release could change it.
- **Not tested:** a Focus, Avenkin's notifications silenced, summarised or turned off, Low Power
  Mode, a restart before the first unlock, iOS 27.0 to 27.3, and Siri.

**The other automation triggers** (read in Apple's Shortcuts guide for iOS 27, not run on the
phone). Apple lists these as able to run without asking: Time of Day, Alarm, Sleep, Arrive, Leave,
CarPlay, Email, Message, Transaction, Wi-Fi, Bluetooth, Apple Watch Workout, NFC, App, Airplane
Mode, Do Not Disturb, Low Power Mode, Battery Level, Charger, Sound Recognition. None of them is
something Avenkin can cause from the background when a request arrives. App fires when the wearer
opens or closes an app, which is the foreground again, and Time of Day repeats daily at most. The
owner's phone showed the Notification trigger in the list as "When I receive a notification from
News", beside App, Wallet, Workout and Screenshot.

**Read, not run on the phone.** Apple's page for `RunSystemShortcutIntent` says it works only on a
button in a widget, gives the app no input, output or detail of the Shortcut, and may open
Shortcuts when the Shortcut needs the person. Apple's widget article says widget and Live Activity
buttons stay inactive on a locked phone until it is unlocked; the one Live Activity tap above
agrees. `OpenURLIntent` is documented for an app's own universal links, yet in 3a it opened the
Shortcuts link, so that row rests on behaviour Apple does not describe. Nothing else in the iOS
27.3 interfaces of AppIntents, Intents, IntentsUI, UIKit, WidgetKit, ActivityKit or
UserNotifications was found to run or open one of the wearer's Shortcuts.

**What P5 builds from this.** Ask first as planned: voice, or the notification, where Allow brings
Avenkin forward and `ShortcutRunner` runs the Shortcut. Always, only for a wearer who has set up
the relay: two intents that hand the relay the waiting allowed requests and take each result, a
quiet notification to start it, and a wait that ends in `phone_locked` or "no answer". Without the relay
an Always grant behaves as Ask first. `ShortcutRunner` needs no change: an app still cannot start
a Shortcut from the background.

**The relay Shortcut (revised 2026-12-25).** The four-action relay of the spike runs one request.
P5 builds this one. Each point below is in use in the relay Shortcut of a Shortcuts library, read
in the Shortcuts editor on 2026-12-25. We did not run it, so the points are
design, and the list of checks at the end comes before any of it is built.

- **A queue, not one request.** One intent, Get waiting requests, returns every request that may
  run now, oldest first: the address's grant for that Shortcut is Always, its first run is done,
  and the name is on that address's list. Each carries a request id, the Shortcut's name and its
  input. The relay repeats over them: **Run Shortcut**, then Hand back result with the id. One
  notification clears them all. A request is handed out once, so a second notification, or a
  second copy of the relay, finds nothing and ends at once. A request handed out with no result
  after a short wait ends as `phone_locked`.
- **Text in, text out.** `run_shortcut` takes text within the 2 KB limit and nothing else. The
  relay could pass files to a Shortcut; this plan does not, as nothing larger than a message
  crosses the relay.
- **The wearer's Shortcut names come through the relay.** An app has no way to list the wearer's
  Shortcuts. The relay can: run with the input `list`, it reads every Shortcut's name and
  last-modified date and gives them to a third intent, Update my Shortcut list. Avenkin runs it
  that way through `ShortcutRunner` when the wearer opens Add a Shortcut on an address's screen,
  where Avenkin is in front, and the relay reads the same names and dates at the start of every
  run (see the decision below). So the wearer picks from their real Shortcuts and types no name, and
  a Shortcut that was renamed or deleted is marked "not found" and is not asked for. The list
  stays on the phone. Only the names on an address's list are sealed for the relay server, as
  "Grants" already says. Nothing else about the phone is read: no device name.
- **The relay says which version it is.** The number is fixed inside the Shortcut and passed to
  Get waiting requests. When Avenkin expects a newer one, Your agents says so and offers the new
  link; the old relay is still served while its intents exist. The relay never deletes a
  Shortcut, an older copy of itself included: the wearer removes it. Two copies are harmless,
  because a request is handed out once.
- **Handed over as a link, with its trigger inside.** Your agents offers Add the relay Shortcut:
  an iCloud link to the relay, made from the owner's account, with the Notification trigger and
  its filter already in it. The filter is on the title, so only the notification that announces a
  waiting request starts the relay, and Avenkin's other notifications do not. The wearer turns
  the automation on. The same screen shows when the relay last ran and has Test the relay, which
  posts the notification and waits for the relay to call back.

*Changed 2026-12-26, when it was built:* **the relay is handed one request at a time, not all of
them**, and asks again after each, up to ten times. A Shortcut that fails stops the relay with it (see
the checks below), so requests handed out together would all be lost to one failure.

*Checked 2026-12-26 on the owner's phone (iPhone Air, iOS 27.4 beta), with the phone locked and the
test app of P0b, whose log showed protected data unavailable:*

| Check | Result |
|---|---|
| Notifications from the app with another title, 4 of them, one passive | The relay did not start. **The title filter holds locked** |
| A notification with the relay's title | Collected and answered 1.9 s after it was due |
| A Shortcut that finds mail and returns only lengths, through the relay | Answered in 3.4 s, no question |
| A Shortcut that does not exist | Collected, and **no result ever came**. Shortcuts posted "Shortcut not Found" under the relay's name, not the missing Shortcut's |
| A relay file made by script and signed on a Mac, imported from Files | **Kept its trigger and its filter**, and found the app's intents. It arrived with Enabled off. On turning that on, Notify was already off and Allow Running When Locked already on, so Enabled is the wearer's only step |
| The mail Shortcut through that new relay, which had never been allowed anything | Answered in 5 s, no question |
| A Shortcut that hands back text from mail, on its first run ever, through the new relay | Answered in 3.8 s, no question. The log holds only a length and padding, so that mail was in it is likely and not proven |

No sharing question ever came up, so what Shortcuts does with one on a locked phone is **still not
known**. The app would see a request that was collected and never answered, which it reports as unknown
and does not repeat. Nothing found breaks the design. Not checked: import from an iCloud link, a Focus,
silenced or summarised notifications, and how long reading the Shortcut list takes.

*What there was to check on a phone before P5 was built (answers above):* that a Shortcut shared by link keeps its trigger and
its filter; whether **Allow Running When Locked** and the trigger's **Notify** switch travel with
it or are still set by hand; that the title filter holds on a locked phone; that the link imports
when it names Avenkin's intents; and how long reading the Shortcut list takes with a few hundred
Shortcuts.

*Seen 2026-12-25 in that library's setup (screens only, no run of ours):*

- **A Shortcut added from a link does bring its trigger.** It appeared under Automation, turned
  off, and setup sent the owner to Shortcuts to turn it on. The first check above is met for the
  trigger; the filter was in the editor, and whether it holds locked is still to check.
- **Shortcuts asks before the relay gives anything to the app.** The first time, it asked whether
  the relay may share its items with the app, counting them, with Don't Allow, Allow Once and
  Always Allow. On a locked phone nobody is there to answer. So our relay's first run is made
  with the wearer there: Test the relay is that run, the screen says to choose Always Allow, and
  until the test has passed an Always grant behaves as Ask first. That relay hands over the
  Shortcuts themselves; ours hands over names and dates as text, which should make the question
  say text. To check.
- **Setup tests in two steps and says which one is missing.** It first runs the relay with the
  app in front and reports that the Shortcut works, then waits for the automation to be turned
  on. Test the relay does the same: run it through `ShortcutRunner` (the Shortcut is there and
  answers), then post the notification and wait for the relay to call back (the automation is
  on and notifications arrive at once). The screen names the step that failed.
- **The notification permission offers Allow in Scheduled Summary**, which holds a notification
  back. Avenkin's must arrive at once for the relay to start; Test the relay fails plainly when
  they do not.

*Decided 2026-12-25 (owner): a Shortcut that changed since the wearer last answered for it is
asked again, as a first run is.* It costs the wearer one question after each edit. So the relay
reads the names and last-modified dates on every run, not only for the picker, and passes them to
Get waiting requests. Avenkin keeps, for each Shortcut on a list, the date it had at the run the
wearer last answered. A waiting request whose Shortcut has a later date is not handed out: it goes
to the wearer by voice or notification, and that answered run records the new date. A Shortcut the
relay does not report at all is "not found" and is not handed out either. Two more checks on a
phone follow from this: that the date does not move when a Shortcut is only run or synced from
iCloud, which would ask every time, and that it does move on every edit.

**P1: the pure core (headless).** `AgentRelayAddress` (make, parse, rotate), `AgentRelaySealing` (open
sealed messages; fixtures sealed by the relay code), `AgentRelayMessage` (schema, size limits,
untrusted framing), `AgentRelayDeliveryPolicy` (worn, quiet hours, urgency, de-duplication), `AgentRelayEligibility`
(which subscriptions and licences qualify; lapse, pause and deletion dates), `AgentGrant`,
`AgentApprovalRoute`, `AgentReachabilityReason`. Subscription-proof
checking in the relay, tested against StoreKit test transactions and a test licence. The relay
Worker with its own tests, in a private repository like the licence server's.

**P2: app wiring.** Settings › Agent Mode › Your agents: one row per address, each with make, name,
copy, rotate, delete, last message received, and its grants. Asking the wearer (voice, then
notification). Agent activity. Check-ins. Delivery through the existing notification queue
(`AgentNotificationQueue`). Privacy text and manifest.

**P2b: the sign-in, in place of the secret address (added 2026-12-25).** *The phone's side is built
headless 2026-12-25; the core's tests ran on a Mac. A sign-in on the live relay finished and a message
reached a phone, 2026-12-27. Still owed on a phone: the code at the largest text size and with
VoiceOver, the countdown, and the sign-in seen arriving.
The strings were translated 2026-12-26.* The headless core first:
`AgentPairingCode`, the changed contract and clients, `InMemoryAgentRelay` playing the sign-in, the
coordinator and the screens. The agent guides in Add an agent. Nothing here needs the Worker; the
Worker's sign-in is built with it, in its own repository.

**P3: read tools, opt-in by category.** Notes and day summaries (Plan NX) for everyone; jobs, van
stock and reports only with Field Assist. Each category is off until the wearer turns it on.

**P4: push (optional).** APNs with an alert sealed to the phone, opened by a Notification Service
Extension. A new extension target and the push entitlement, so expect the Xcode Cloud signing step a
new target needs. Only if P2 shows check-ins are too slow. P5's Ask first is a strong reason to build it.

**P5: Shortcuts an agent may run (added 2026-12-19, after P0b).** `run_shortcut`,
`request_status`, `list_shortcuts` and `cancel_request`. The wearer adds Shortcuts by name to an address's list, each starting at Ask first.
The run goes through `ShortcutRunner`, so its output is framed as untrusted, cut to 2 KB, and sealed
under the address's read key for the agent to collect. A Shortcut template made for agents ("text in,
short text out"), offered from the settings screen, gives a clean contract. Custom Shortcut tools can
use the same template. Always with the phone locked needs the relay Shortcut the wearer adds from a
link (see "The relay Shortcut"): three intents (Get waiting requests, Hand back result, Update my
Shortcut list), a quiet notification with a fixed title, and the picker that reads real Shortcut
names. The headless core is the queue: which requests may be handed out, handed out once, the wait,
and the version check.

**P5 as built, the assistant's half (2026-12-26).** In `Services/ShortcutEntries/`. **Never run on a
phone with Avenkin itself**: the checks above used the test app's own relay and intents.

- `ShortcutRelayQueue`: oldest first, each handed out once, and withdrawn for good when nobody collects
  it. A result counts only for a request that is out, by its random 128-bit id, and once. In memory
  only: a request left over when the app is closed must not run later.
- `AutomationShortcutRelay` waits 8 s to be collected and 20 s in all for the result. Not collected: the
  request is withdrawn first, then the run opens Shortcuts if Avenkin is in front. Collected and not
  answered: the outcome is unknown and **nothing is run again, not even a read** (P1 of Plan OW repeated
  a read).
- Two intents, Get Next Shortcut to Run and Hand Back Shortcut Result. Update my Shortcut list is the
  outside agents' half and is not built.
- The notification's title is "Avenkin Relay" in every language, as the filter holds it. It is passive
  and silent, does not name the Shortcut, and is removed when the run is over.
- The relay is used only after Test the Relay passes. The test first runs it in front, where Shortcuts
  can ask its questions, then starts it with the notification, and says which step failed. Two runs in
  a row that nobody collects send it back to "not tested", so a relay that was turned off costs the
  wearer two waits and no more.
- **The relay has no test step (owner, 2026-12-26: no test text or function in the Shortcuts).** Version 1
  answered a fixed text with its name and version. Test the Relay now has the relay run itself: the one
  inside finds nothing waiting, and that answer is handed back. So the test does what a real run does, and
  the version comes from the relay's own request for work. The button stays, because the automation has to be
  turned on by hand and nothing else shows whether it is.
- The relay's version is the day its steps last changed, 2026.12.26, as every ready-made Shortcut's is
  (owner, 2026-12-26; Plan OW, "Versions"). Version 1 is still served.
- `Scripts/make-shortcut-relay.py` writes and signs the relay into the app, with its trigger, filter and
  version inside. It is handed over as that file, not as an iCloud link. The file names the app by
  bundle id and team, so a copy of the app signed by someone else needs its own.
- Set up in Agentic Features › Shortcuts › Run in the Background. With Agent
  Mode off, the relay counts as not set up.

To check on a phone with Avenkin's own relay: the import and Test the Relay; a locked run; ten runs
in a row; whether the trigger fires while Avenkin is in front, where the notification goes to the list
with no banner; and a run after Avenkin was closed by the system.

## Not in this plan

- Holding any mail password or token, or sending mail.
- Avenkin sending anything to Duet or a Dot (they cannot receive it yet).
- Camera, location or device control of Avenkin's own through the relay. A Shortcut the wearer
  allowed by name (P5) is the only way an agent acts on the phone.
- Shortcuts shared between wearers, or downloaded into an agent's list: a shared Shortcut is someone
  else's code.
- Accounts, or a claim that the relay cannot see what it carries. It sees plaintext for the length
  of one request, as said above.
- Identifying anyone from what the glasses see or hear.

## Decisions owed

Decided 2026-12-13: **an address needs an active subscription** (any subscription, or a team
licence). That settles who may make a mailbox and the price question together.

Decided 2026-12-19 (owner, all as suggested):

3. **Mailboxes per subscription:** one per connected agent, up to 5 per subscription, so each agent
   is granted and revoked on its own.
4. **Desk agents alone are enough for P0 to go.** If Duet does not call unprompted but Claude Code
   or Codex calls reliably, build P1–P2 for desk use and keep watching Duet. P1 (the headless core)
   starts now, ahead of P0's result. *Met 2026-12-19: both call unprompted (see "P0 results").*
5. **Agent-run Shortcuts (P5) are wanted**, and Ask first alone is worth it if P0b finds no
   background path.
6. **The agent hears why the wearer can't be reached** by default: coarse words only, with one
   switch per address.

Decided 2026-12-25 (owner):

8. **An agent connects by signing in at one public address, approved with a code from the phone,
   with no account.** The secret address is retired. See "One public address, and a sign-in the
   phone approves".
7. **A Shortcut that changed since the wearer last answered for it is asked again** (P5), as a
   first run is. See "Grants" and "The relay Shortcut".

9. **The relay's host name is `connector.avenkin.com`**, so the address an agent is given is
   `https://connector.avenkin.com/mcp`. It runs wholly on Cloudflare, as a Worker on that name,
   and does not go through the tunnel or the machine that hosts the licence server. To confirm
   when the Worker is set up: that the domain takes a Worker on that name. `Config.agentRelayDefaultHost`
   stays empty until the Worker is live. *Live 2026-12-26, and the default since.*

Still owed:

1. **Whether P3 read tools are wanted at all**, or the relay stays write-only.
