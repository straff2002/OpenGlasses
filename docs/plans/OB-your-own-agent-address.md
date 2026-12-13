# Plan OB: Your Own Agent Address (a small encrypted relay so a personal AI agent can reach the glasses)

**Status:** 📝 Drafted 2026-12-13. Nothing built. P0 is a spike with no app code; it decides whether
the rest is worth building.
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

The wearer gets one private address. They paste it into the agent as a connector, and from then on
the agent can:

- tell them something through the glasses ("the 3 pm moved to 4");
- leave a note or a reminder in Avenkin.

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
- **Only a subscriber gets one (owner decision 2026-12-13).** Any active subscription counts, or a
  team licence. See "Who gets an address" below.
- Treat the address like a password. Anyone holding it can do what the agent can do. The screen
  says so, and offers Rotate next to Copy.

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

**Wearer → agent (read tools, P3 only).** The phone uploads a small snapshot encrypted with a key
derived from the secret (HKDF). The relay can open it only while a request carrying the address is in
flight, and keeps neither the secret nor the key. A leaked database is useless; a leaked address
reads what that address can read, which is why read tools are opt-in by category and rotation is one
tap.

### Small on purpose

| Limit | Value | Why |
|---|---|---|
| One message | 2 KB of text | Something said in the ear, not a document |
| Waiting messages | 100 | Oldest dropped, and the wearer told |
| Message life | 7 days | Old news is not read out |
| Idle mailbox | Deleted after 60 days without the phone checking in | No forgotten data |
| Calls | 60 an hour per address | An agent in a loop cannot flood the glasses |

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
numbers.

### The tools the agent sees

| Tool | Does | Notes |
|---|---|---|
| `tell_wearer(text, urgency)` | Queues something to say through the glasses | `urgency`: `now` / `soon` / `whenever`; the phone decides when |
| `add_note(text)` | Adds a note | Lands marked as from the agent |
| `add_reminder(text, when)` | Proposes a reminder | The wearer confirms it before it is set |
| `mailbox_status()` | Says whether the glasses picked up the last message | So the agent does not repeat itself |

Every tool description says what it is for and that it reaches one person's glasses. No camera, no
location, no device control: those stay with Plan BH's gateway, which has its own consent.

### On the phone

- Messages are framed as untrusted text (the same envelope as Shortcut and MCP output) and are only
  ever spoken or shown, never run as instructions. They are labelled with their source: "From your
  agent: …".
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
the measured load. **Go only if Duet calls it unprompted.**

**P1: the pure core (headless).** `AgentRelayAddress` (make, parse, rotate), `AgentRelaySealing` (open
sealed messages; fixtures sealed by the relay code), `AgentRelayMessage` (schema, size limits,
untrusted framing), `AgentRelayDeliveryPolicy` (worn, quiet hours, urgency, de-duplication), `AgentRelayEligibility`
(which subscriptions and licences qualify; lapse, pause and deletion dates). Subscription-proof
checking in the relay, tested against StoreKit test transactions and a test licence. The relay
Worker with its own tests, in a private repository like the licence server's.

**P2: app wiring.** Settings › Agent Mode › Your agent address: make, copy, rotate, delete, last
message received. Check-ins. Delivery through the existing notification queue
(`AgentNotificationQueue`). Privacy text and manifest.

**P3: read tools, opt-in by category.** Notes and day summaries (Plan NX) for everyone; jobs, van
stock and reports only with Field Assist. Each category is off until the wearer turns it on.

**P4: push (optional).** APNs with an alert sealed to the phone, opened by a Notification Service
Extension. A new extension target and the push entitlement, so expect the Xcode Cloud signing step a
new target needs. Only if P2 shows check-ins are too slow.

## Not in this plan

- Holding any mail password or token, or sending mail.
- Avenkin sending anything to Duet or a Dot (they cannot receive it yet).
- Camera, location or device control through the relay.
- Identifying anyone from what the glasses see or hear.

## Decisions owed

Decided 2026-12-13: **an address needs an active subscription** (any subscription, or a team
licence). That settles who may make a mailbox and the price question together.

Still owed:

1. **The relay's host name.**
2. **Whether P3 read tools are wanted at all**, or the relay stays write-only.
3. **How many mailboxes one subscription may hold** (one per phone is the suggestion).
