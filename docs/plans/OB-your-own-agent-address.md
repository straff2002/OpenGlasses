# Plan OB: Your Own Agent Address (a small encrypted relay so a personal AI agent can reach the glasses)

**Status:** 🚧 P1 app-side core built headless 2026-12-19, under
`Services/AgentRelay/`: `AgentRelayLimits` (every number below in one place),
`AgentRelayAddress` (make, strict parse, rotate, the wearer's name, the secret redacted from every
printout, the HKDF read key), `AgentRelaySealing` (the phone's X25519 key, HPKE base mode opening,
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
being asked, so decision 4 lets P2 go ahead (see "P0 results"). **Not done:** the relay Worker and its
subscription-proof check (private repository); the rest of P0 (Duet, a Dot, HPKE in Workers, the
price) and P0b (Shortcuts without Avenkin in front) are still owed; nothing is wired into the app
(P2). Drafted 2026-12-13. Revised 2026-12-19: one address per agent; a grant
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
  and the secret in the path (confirmed in P0, 2026-12-19).
- **Running a Shortcut without Avenkin in front: not available to us today.** iOS opens Shortcuts
  only for an app in the foreground, so `ShortcutRunner` refuses and says so when Avenkin is in the
  background. Other iOS 27 apps say they run some Shortcuts while the phone is locked, and mark the
  ones that need it unlocked. We have not found the path they use. P0b looks for it (added
  2026-12-19).

## Design

### The address is the key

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
small snapshot encrypted with a key derived from the secret (HKDF). The relay can open it only while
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
| `add_reminder(text, when)` | Proposes a reminder | The wearer confirms it before it is set |
| `mailbox_status()` | Says whether the glasses picked up the last message, and if the wearer can't be reached now, why | So the agent does not repeat itself, and knows when to try again |
| `run_shortcut(name, input)` (P5) | Asks to run one of the wearer's Shortcuts that this address may use | Returns a request id at once; the run happens on the phone |
| `request_status(id)` (P5) | Says whether the request is waiting, allowed and run (with its result), refused, or expired | The result is the Shortcut's output, at most 2 KB |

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
- Checking in: when the app comes forward, during background refresh (`BackgroundRefreshCoordinator`)
  and every few minutes while a wake-word session is running. **Without push, an urgent message waits
  for the next check-in.** P4 adds push.
- The privacy manifest and the in-app privacy text say what goes to the relay, in the same PR that
  first sends it (P2).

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

**Still owed in P0:** Duet and a Dot (neither has called the test endpoint yet), HPKE with X25519 in
Workers, and the price.

**P0b: spike, Shortcuts without Avenkin in front.** On iOS 27, find out whether any public path runs one
of the wearer's Shortcuts while the phone is locked or Avenkin is in the background: App Intents, a
Shortcuts automation, or a notification action. Record which Shortcuts need the phone unlocked. If no
path exists, P5 ships with Ask first only, and Allow brings Avenkin forward.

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

**P3: read tools, opt-in by category.** Notes and day summaries (Plan NX) for everyone; jobs, van
stock and reports only with Field Assist. Each category is off until the wearer turns it on.

**P4: push (optional).** APNs with an alert sealed to the phone, opened by a Notification Service
Extension. A new extension target and the push entitlement, so expect the Xcode Cloud signing step a
new target needs. Only if P2 shows check-ins are too slow. P5's Ask first is a strong reason to build it.

**P5: Shortcuts an agent may run (added 2026-12-19, after P0b).** `run_shortcut` and
`request_status`. The wearer adds Shortcuts by name to an address's list, each starting at Ask first.
The run goes through `ShortcutRunner`, so its output is framed as untrusted, cut to 2 KB, and sealed
under the address's read key for the agent to collect. A Shortcut template made for agents ("text in,
short text out"), offered from the settings screen, gives a clean contract. Custom Shortcut tools can
use the same template.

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

Still owed:

1. **The relay's host name.**
2. **Whether P3 read tools are wanted at all**, or the relay stays write-only.
