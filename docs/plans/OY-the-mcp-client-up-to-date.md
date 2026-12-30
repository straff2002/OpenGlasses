# Plan OY — The MCP Client, Up to Date (the current protocol, sign-in with one tap, and a catalogue that says what it does)

**Status:** 🚧 The first pull request ([#1592](https://github.com/straff2002/OpenGlasses/pull/1592), merged 2026-12-26) is **P0 plus four client fixes
brought forward from P1 and P4**, and it stops the app refusing plain `http` to a Tailscale name
(whether iOS then allows that request is unverified). Its unit tests pass in CI;
nothing in it has been run on a phone or against a server. The check of a real Home Assistant with a
token was run on 2026-12-26 from a phone on build 858, which has the client from before this plan, and
it passed. The catalogue entry is repaired in [#1598](https://github.com/straff2002/OpenGlasses/pull/1598). A run of the current client
against a Home Assistant is still owed (see "As built" under P0). Linear was taken out of the catalogue the
same day at the owner's request. **The rest of P1 (the protocol in both
forms) merged the same day ([#1593](https://github.com/straff2002/OpenGlasses/pull/1593))**; owed for it: the check inside the app
against real servers (see P1). A follow-up the same day
([#1601](https://github.com/straff2002/OpenGlasses/pull/1601)) gives a server's row a line for the failures that left it blank
(see "Why a server has no tools" under P1), and another ([#1614](https://github.com/straff2002/OpenGlasses/pull/1614)) a line for tools
that were left out. **P2a, the core of the sign-in, merged the same day
([#1594](https://github.com/straff2002/OpenGlasses/pull/1594))**, with no screen and nothing in the app that starts a sign-in.
**P2b, the sign-in on screen, is written (2026-12-26, [#1607](https://github.com/straff2002/OpenGlasses/pull/1607))**: the system sheet, the confirmation, the row
states, Sign out, and the site's two files; nobody has signed in to a real server with it, and the
sheet has not been seen on a phone (see "As built: P2b" under P2). **P4 merged the same day ([#1595](https://github.com/straff2002/OpenGlasses/pull/1595))**:
answers read as they arrive, an older server's own requests answered, and the old event stream type
out of the editor; the run against real servers is owed (see "As built" under P4). **P3, the one-tap catalogue, merged 2026-12-29 ([#1665](https://github.com/straff2002/OpenGlasses/pull/1665))**, with no Release build finished first, by the owner's decision. Builds 939 and 940 do not compile, for a reason that is not this plan's ([#1671](https://github.com/straff2002/OpenGlasses/pull/1671) is the fix), so the first build to try it on is 941. Its two new strings are translated in all 21 languages. Notion's entry is Install and sign in, held to Notion's own host. **It was switched without the check this plan asked for first: nobody has signed in to Notion, or to any real server, with Avenkin** (the owner has no Notion account to try, and chose to go on while the app is on TestFlight; see "As built" under P3). P5 is not built. The 13 strings the first four pull requests (P0, P1, P2a, P4) added to the MCP screens and errors are translated in all 15 languages ([#1597](https://github.com/straff2002/OpenGlasses/pull/1597), not yet read by a native speaker). The 78 strings that came after them (#1601, #1607, #1614) are translated in all 16 languages, Hebrew now among them, since 2026-12-27, also not yet read by a native speaker. All nine decisions were taken by the owner on 2026-12-26, as recommended (see
"Decisions"). "What exists" below describes the code as it was read on `main` @ `041bb6d3e`,
before that pull request. The specification was read on the web the same day;
what could not be confirmed is listed under "Could not confirm".
**Thirteen more entries (2026-12-31, at the owner's request)**: see "More entries" under P3. Five of
them sign in, and nobody has signed in to any of them with Avenkin. **Google Maps, the same day**, with
the sources, notices and limits its terms ask for: see "Google Maps" there. No real key has been used.
**Track:** Every build that has outside tool servers (Settings › MCP Servers). Not the
developer-only local server, and not the relay for outside agents.
**Comes from:** the owner, 2026-12-26: should the older MCP piece be brought up to date? Yes, for
the client.
**Takes over from:** [Plan V](V-mcp-catalogue-and-transport-breadth.md), whose two deferred items
(sign-in, and the live event stream) move here.
**Related:** [Plan R](R-mcp-egress-and-tool-poisoning-screen.md) (the screens every server passes
through, unchanged), [Plan OB](OB-your-own-agent-address.md) (the relay for outside agents, which
asks its callers for exactly the sign-in this client cannot do), [Plan FG](FG-workflow-vaults-and-enterprise-auth.md)
(one refresh at a time per credential), [Plan BL](BL-ops-platform-agent-bridge.md) (wants a
stream reader), [Plan E](E-mcp-server-mode.md) (the developer-only local server, left alone).

## Outcome

The wearer picks a server from the catalogue, taps once, signs in on the server's own page in the
system sign-in sheet, and the assistant can use that server's tools. Avenkin keeps the sign-in
alive by itself and says so plainly when it cannot. A server the wearer adds by hand signs in the
same way when it asks for it. The client speaks the protocol as it is published today and still
works with servers that speak an older one. No screen says that something is coming.

## Why

Three things are wrong today, in rising order of cost.

1. **The catalogue breaks a house rule.** Nine lines of app text say a feature "is coming", "is
   deferred" or "isn't wired yet". App text says what the app does.
2. **Two of the six catalogue entries cannot connect at all**, and a third only for a wearer who
   knows how to make a token by hand. Home Assistant and Linear are listed with the old event
   stream connection, which this client refuses. Linear has since removed that address. Notion
   and GitHub ask for a sign-in the client cannot do.
3. **The client speaks a protocol revision four revisions old**, sends it without reading the
   answer, and ignores parts of the answers it does get (a tool that reports its own failure, a
   second page of tools, a result that is not text).

Meanwhile the app's own relay (Plan OB) asks outside agents for the standard sign-in: discovery
from a refusal, registration, an authorization code with PKCE, tokens that renew. The app asks
others to do what it cannot do itself.

## What exists (read in code, `main` @ `041bb6d3e`)

**The client, [MCPClient.swift](../../OpenGlasses/Sources/Services/MCPClient.swift).**

- Servers are kept in the Keychain as one item, `mcpServers`, headers included. A pasted token
  lives in `MCPServerConfig.headers`.
- `discoverTools` sends `tools/list` with `id` 1 and no cursor. It reads the first page only.
- `performCall` sends `tools/call` with `id` 2. It joins the `text` parts of `result.content` and
  drops everything else. It does not read `isError`, so a tool that reports its own failure is
  handed to the model as an ordinary answer. A JSON-RPC `error` becomes one fixed sentence.
- An idempotency key rides in `params._meta` under the app's own namespaced key.
- Every definition is scanned at discovery (`ToolDefinitionScanner`), its digest is compared with
  the one last accepted (`ToolDefinitionDigestStore`, `ToolDefinitionReviewPolicy`), and a changed
  one is quarantined. Tools are offered only under `server__tool` names. Discovery runs again at
  launch (`rediscoverAtLaunch`).

**The transport, [MCPTransport.swift](../../OpenGlasses/Sources/Services/MCP/MCPTransport.swift).**

- `HTTPTransport` sends `initialize` with `protocolVersion` `"2024-11-05"`, empty capabilities
  and `clientInfo` `Avenkin` / `1.0`. **It never reads the answer's body**: the version the
  server chose, its capabilities and its instructions are thrown away. It then sends
  `notifications/initialized`.
- It keeps the `mcp-session-id` header's value per server, in memory, and sends it afterwards. It
  sends no `MCP-Protocol-Version` header.
- A 400 or 406 while it holds no session makes it start again once. A 404 while it holds a
  session is an error like any other. It never ends a session.
- A failed `initialize` is remembered as "this server has no sessions" and the real request is
  sent anyway. That is what lets a bare single-request server work.
- It accepts `application/json` and `text/event-stream`. A stream answer is **read whole**
  (`consentedData` returns when the server closes the connection), then the answer is picked out
  by `SSEEventParser.jsonRPCResponse`, which matches on `id` alone. With no match it takes the
  first event.
- A 401 is thrown as `MCPTransportError.http(status:body:)`. The `WWW-Authenticate` header is
  never read.
- Timeouts: 120 s for `tools/call`, 15 s for everything else.
- Every request goes through `MedicalEgressGuard`, `EndpointPolicy.require(for: .mcpHTTPTransport)`
  (web addresses only, no user name or password in the address, cleartext rules for Release) and
  the cloud processing consent (`consentedData`).
- `MCPTransportKind.sse` maps to `SSEUnavailableTransport`, which throws. `isLive` is false for it.
- `MCPAuthKind` is `none`, `bearer`, `header` or `oauth`. `oauth` is a label: `isAutomated` is
  false and the credential is still a pasted header.

**The stream parser, [SSEEventParser.swift](../../OpenGlasses/Sources/Services/MCP/SSEEventParser.swift).**
Pure, safe across chunk boundaries, with `consume` and `flush`. Only its one-shot `parse` is used.

**The catalogue, [MCPCatalog.swift](../../OpenGlasses/Sources/Services/MCP/MCPCatalog.swift) and
[mcp-catalog.json](../../OpenGlasses/Sources/Resources/mcp-catalog.json).** Six entries, bundled,
version 1. A bad row is dropped, not fatal. An install makes an ordinary `MCPServerConfig` with
the outbound policy set to redact.

| Entry | Listed as | Today |
|---|---|---|
| Home Assistant | old event stream, `http://{host}:8123/mcp_server/sse`, pasted token | Cannot connect: that connection type throws. |
| Slack (own server) | one request per call, pasted token | Listed correctly. Not run for this plan. |
| Notion | one request per call, `oauth` | Asks for a token most wearers cannot make. Hint says sign-in "is coming". |
| GitHub | one request per call, `oauth` | A pasted personal access token is the way in its publisher documents for an app like this. Not run for this plan. Hint says sign-in "is coming". |
| Linear | old event stream, `https://mcp.linear.app/sse`, `oauth` | Cannot connect, and that address is gone (see below). Hint says both parts "are deferred". |
| Graph Memory (own server) | one request per call, pasted token, Agent Mode | Listed correctly. Not run for this plan. |

**The screens.** [MCPServersView.swift](../../OpenGlasses/Sources/App/Views/MCPServersView.swift)
(the list, the editor, Discover Tools), [MCPCatalogView.swift](../../OpenGlasses/Sources/App/Views/MCPCatalogView.swift)
(browse and install, with a token field), [MCPServerTrustView.swift](../../OpenGlasses/Sources/App/Views/MCPServerTrustView.swift)
(outbound policy per server, trust badges, recent outbound decisions).
[MCPServerSettingsView.swift](../../OpenGlasses/Sources/App/Views/MCPServerSettingsView.swift)
belongs to the developer-only local server and is not touched.

**Text that says something is coming, or not yet** (all of it goes in P0):

- `mcp-catalog.json`: the `hint` and the `notes` of Notion, GitHub and Linear (six strings).
- `MCPCatalogView`: "…connections aren't wired for live calls yet — this server saves but won't
  connect until SSE support ships."
- `MCPServersView` (the editor's footer): the same sentence in other words.
- `MCPTransportError.notYetSupported`: "…transport is not wired for live calls yet."

The editor's other footer, "This server uses OAuth. Paste an access token here as a Bearer
value.", is true today and changes only when sign-in exists (P3).

**The screens every server already passes through (Plan R, unchanged by this plan).**
`EgressScreen` and `SecretPatterns` screen the arguments of every call in `NativeToolRouter`
before they leave. `ToolDefinitionScanner` screens every definition. `PromptInjectionPolicy`
frames every result as untrusted. `PrivacyLog` has typed events for discovery, screening,
outbound decisions and failures, with the server as a `PrivateIdentifier` and errors as a
`SafeErrorSummary`.

**Sign-in parts the app already has for other accounts.**

- `PKCE` and `OAuthRedirect` in `OAuthSupport.swift`.
- `ASWebAuthenticationSession`, the system sign-in sheet, in `GoogleOAuthService` and
  `ClinicWorkbookService`.
- `LoopbackCallbackServer`: answers a redirect to the phone itself, loopback only, one path, one
  use, `state` checked, nothing logged.
- `EntraOAuth.Credentials`: tokens whose description, debug description and mirror never show a
  token.
- `SingleFlightRefresher` and `OAuthRefreshFailure` (Plan FG): one refresh at a time per
  credential, and a dead credential told apart from a network fault.
- `KeychainService` with this-device-only accessibility, and `Config`'s list of every credential
  on the device as literal values, which the support report's redactor masks.
- The associated domains entitlement holds `applinks:licence.avenkin.com` and nothing else. The
  deployment target is iOS 26.0.

**Tests today.** `MCPTransportTests` (18), `MCPTransportConcurrencyTests` (4), `MCPCatalogTests`
(28), `SSEEventParserTests` (11), `MCPSecurityTests` (22), `MCPDeclarationsTests` (5),
`NativeToolRouterEgressTests`, `ToolDefinitionReQuarantineTests`.

## What the specification says (read 2026-12-26)

Each fact carries the revision it was read in. Revisions are named by date.

### The revisions

| Revision | What changed for a client like this one |
|---|---|
| **2024-11-05** | What the client sends today. Its HTTP connection was a long-lived event stream plus a second address to post to ("HTTP+SSE"). |
| **2025-03-26** | One address, one POST per message ("Streamable HTTP") replaces HTTP+SSE, which is called deprecated from here on. A sign-in framework based on OAuth 2.1. Tool annotations. Audio content. Batches of messages allowed. |
| **2025-06-18** | Batches removed. After `initialize` every request must carry an `MCP-Protocol-Version` header. A tool result may carry `structuredContent`, and links to resources. A server is an OAuth resource server and publishes protected-resource metadata; a client must name the server as `resource` when it asks for a token. A server may ask the wearer a question through the client (elicitation). Tools gain a display `title`. |
| **2025-11-25** | A server may close the connection before it has answered and expect the client to come back with `Last-Event-ID`. A wrong argument is reported as a tool failure (`isError`), not a protocol error. Guidance on tool names. Client ID Metadata Documents become the recommended way for a client to identify itself; registration becomes optional. More scope can be asked for in steps. Sign-in servers may be found through OpenID Connect discovery. Tasks, experimental. |
| **2026-07-28** | **The current revision.** See below. |

The versioning page says: "The **current** protocol version is **2026-07-28**". A draft page
exists with two small changes since. No revision after 2026-07-28 was found.

### 2026-07-28 is a break, not a step

- **No handshake.** `initialize` and `notifications/initialized` are removed. "There is no
  negotiation handshake. Every request carries its protocol version, and the server accepts or
  rejects each request independently."
- **No sessions.** `Mcp-Session-Id` is removed. A server that speaks only this revision ignores
  the header and answers a GET or a DELETE with 405.
- **Every request says who is asking.** `params._meta` must carry
  `io.modelcontextprotocol/protocolVersion` and `io.modelcontextprotocol/clientCapabilities`, and
  should carry `io.modelcontextprotocol/clientInfo`.
- **Three headers on every POST:** `MCP-Protocol-Version`, `Mcp-Method`, and for `tools/call`
  `Mcp-Name` with the tool's name. Each must match the body. A mismatch is a 400 with error
  `-32020`.
- **A tool may ask for one of its arguments as a header too** (`x-mcp-header` in its schema, sent
  as `Mcp-Param-…`). "Clients **MUST** support this feature", and must leave out of the list a
  tool whose annotation is invalid.
- **A wrong version is answered, not negotiated:** error `-32022` with the list the server does
  support. "The client **SHOULD** select a mutually supported version from the `supported` list
  and retry".
- **`server/discover`**: every server must have it; calling it is optional. It returns the
  supported versions, the capabilities, the server's name and its instructions.
- **Every result carries `resultType`**: `complete` or `input_required`. Absent means complete.
  Any other value is invalid.
- **A server no longer sends requests to the client.** When a tool needs something from the
  wearer it answers `input_required` and the client asks again with the answer. A server "**MUST
  NOT** send an `inputRequests` that the client has not declared support for".
- **No long-lived GET stream and no resuming.** "Resumable SSE streams via `Last-Event-ID` are
  not supported." A broken stream loses the request, and the client must send it again with a new
  id. A client that wants change notices sends `subscriptions/listen`, a POST whose answer is a
  stream that stays open. Nothing requires a client to send it.
- **Lists say how long they stay fresh.** `tools/list` results carry `ttlMs` and `cacheScope`.
  "Clients **SHOULD NOT** treat TTL as a polling interval that triggers automatic background
  refetches."
- **Request ids** need only differ from the sender's other requests still waiting. Up to
  2025-11-25 the rule was stricter: an id "**MUST NOT** have been previously used by the
  requestor within the same session".
- **Sign-in:** registering by a request to the server (dynamic client registration) is
  **deprecated** in favour of Client ID Metadata Documents, and stays in the specification for at
  least twelve months. A client that still registers must say `application_type`. The client must
  check who answered the sign-in (`iss`) before it sends the code anywhere. What a client holds
  for one sign-in server must never be used at another.

### Meeting a server from the other side of the break (2026-07-28)

- A client that knows both "**MAY** detect which era the server implements by attempting a modern
  request first".
- A recognised modern error (for example `-32022`) means: try again with a version from its list.
- Anything else on a 400 (the versioning page says any 4xx) means an older server: "fall back to
  `initialize` and continue with the legacy version for subsequent requests".
- Which era a server is in "is a property of the server, not of an individual request". A client
  should remember it for the address, may keep it across restarts, and tries again if what it
  remembered stops working.
- In the older handshake (2025-11-25) the client sends the newest version it knows; a server that
  does not know it "**MUST** respond with another protocol version it supports"; a client that
  does not know that one "**SHOULD** disconnect".
- For HTTP+SSE: a GET that answers with an `endpoint` event marks a 2024-11-05 server.

### The older connection rules that still matter (2025-03-26 to 2025-11-25)

- A request may be answered with JSON or with a stream, and "the client **MUST** support both".
- On a stream the server may send its own requests and notifications before the answer, and
  should end the stream after it.
- 2025-11-25 only: the server should first send an event with an id and empty data, may close the
  connection before answering, and the client should then come back by GET with `Last-Event-ID`,
  after the wait the server's `retry` field names.
- With a session: a 404 means the session is over and the client "**MUST** start a new session".
  A client should end a session it no longer needs with a DELETE.

### Sign-in (2026-07-28, with 2025-11-25 where it differs)

- Sign-in is optional, and is for HTTP connections.
- **Finding it.** A server answers 401 and may name its metadata in `WWW-Authenticate`
  (`resource_metadata`). With none, the client tries
  `/.well-known/oauth-protected-resource/<path>` and then `/.well-known/oauth-protected-resource`.
  The document lists at least one sign-in server.
- **The sign-in server's own metadata**, tried in order. For an issuer with a path:
  `/.well-known/oauth-authorization-server/<path>`, `/.well-known/openid-configuration/<path>`,
  `<path>/.well-known/openid-configuration`. Without one: the first two without the path. The
  `issuer` in the document "**MUST** be identical" to the one the address was built from, or the
  document is not used (2026-07-28).
- **Who the client is**, in this order: details it already holds for that server; a Client ID
  Metadata Document, if the sign-in server says it takes them; registration, if the server has a
  registration address; otherwise ask the person.
- **A Client ID Metadata Document** is a JSON file at an `https` address with a path. That
  address is the client's id. It must hold `client_id` (the same address), `client_name` and
  `redirect_uris`.
- **PKCE** with S256 is required. If the metadata does not list its methods the client "**MUST**
  refuse to proceed".
- **`resource`** must be sent when asking for the code and for the token, on every revision from
  2025-06-18.
- **Scope**: what the 401 named, else everything in `scopes_supported`, else none. A 403 with
  `insufficient_scope` may be answered by asking the person again, "no more than a few times".
- **Tokens** go in the `Authorization` header on every request, never in the address. A client
  must not send a server a token that another sign-in server issued.
- **Refresh tokens** for a client with no secret are replaced at each use by the sign-in server.
  A client must not assume it will be given one.
- **Redirects**: "All redirect URIs **MUST** be either `localhost` or use HTTPS" (2025-11-25 and
  2026-07-28). `state` is recommended.
- **A redirect to the computer itself can be imitated.** "Client ID Metadata Documents cannot
  prevent `localhost` URL impersonation by themselves." Sign-in servers should warn when a client
  has only such redirects, and must show the redirect's host.
- **Addresses a server hands the client** (the 2025-11-25 security page): require `https` except
  for the device itself, open only `http` and `https` addresses, consider not following
  redirects, and block private address ranges where that applies.

### The four catalogue servers that are not the wearer's own (their public pages and metadata, 2026-12-26)

| Server | Address | Sign-in |
|---|---|---|
| Notion | `https://mcp.notion.com/mcp`. Its event stream address retires on 2027-02-23. | Sign-in server on the same host. Takes registration and Client ID Metadata Documents. S256. A pasted token only for a Business or Enterprise workspace owner. |
| Linear | `https://mcp.linear.app/mcp`. "The legacy `/sse` endpoint is no longer available." | Sign-in server on the same host. Takes registration and Client ID Metadata Documents. S256. Also takes an API key as a Bearer header. |
| GitHub | `https://api.githubcopilot.com/mcp/` | Sign-in server `github.com/login/oauth`. **No registration address and no metadata-document flag**: "Each MCP host application needs to configure a GitHub App or OAuth App". A personal access token as a Bearer header works. |
| Home Assistant | Its page names `/api/mcp`, and does not mention `/mcp_server/sse`. | Sign-in on the Home Assistant itself, with Client ID Metadata Documents, no registration, no secret. |

### Could not confirm

- **Which revision any catalogue server speaks.** It cannot be asked without signing in.
- **How many servers speak 2026-07-28 at all.** Five months after it was published, none was
  seen to. The relay of Plan OB, as built, answers 2025-11-25 at the newest.
- Whether an older server always answers a modern request with a 4xx. The one that answers it
  successfully without a handshake is handled (see P1), but no real server was tried.
- The two pages of 2026-07-28 disagree on the fallback trigger: 400 on one, any 4xx on the other.
- What a client that declared no way to ask the wearer must do if it is sent `input_required`
  anyway. The pages give no rule.
- Whether a retried `tools/call` is safe. The pages say nothing about it. The app's own
  idempotency key is all there is.
- **A private address scheme as a redirect** (`avenkin://…`). No page mentions one. The one rule
  ("localhost or HTTPS") leaves it out. No page cites the native-app guidance of OAuth.
- Whether a redirect to the phone itself may use any port. The pages show fixed ports only.
- Whether the client must check that the metadata's `resource` matches the address it called. The
  pages read do not say. The rule is in the standard the pages build on, which was not read again
  today. Notion's and Linear's root documents name the host, not the `/mcp` address.
- Any rule on signing out or on telling a sign-in server to revoke a token. None was found.
- What a client does with a 401 once it holds a token. Only the 403 case is described.
- Home Assistant: whether `/api/mcp` is the one-request connection, which release added it, and
  whether a long-lived access token is taken there. Its page states none of the three. **Answered
  in part by the check of 2026-12-26 (see "As built" under P0):** it is the one-request connection
  and it takes a long-lived access token. Which release added it was not looked up.
- GitHub: whether its sign-in can be finished by an app with no secret, and whether fine-grained
  tokens work.
- Which associated-domain service Apple asks for when the system sign-in sheet returns to an
  `https` address. **Read in P2b:** `webcredentials`, not `applinks` (the iOS SDK's header for the
  `https` callback says the host must be associated through web credentials domains).

## Design

### Two eras, one client

The client knows two ways to talk and remembers which one each server takes.

- **Modern (2026-07-28):** no handshake. Every request carries the version, the capabilities and
  the client's name in `_meta`, and the three headers.
- **Older (2025-11-25 down to 2024-11-05):** `initialize`, read the answer, keep the version the
  server chose, send it in `MCP-Protocol-Version` from then on (2025-06-18 and later), keep the
  session id if one was given.

**Finding out.** On first contact, and whenever what it remembered fails, the client sends
`server/discover` in the modern form. It has no side effects, so nothing is lost if it is
refused. A real tool call is never the probe.

| Answer to the probe | Meaning | Next |
|---|---|---|
| 200 with a result | Modern | Keep the versions it lists. |
| Error `-32022` with a list | Modern, another version | Use the newest version in both lists. None in common: say so on the server's row and stop. |
| 401 | Sign-in needed | See "Sign-in". The era is still unknown. |
| Any other 4xx, or a body that is not a modern error | Older | `initialize` with `2025-11-25`. |

A server saved with the old event stream type is not probed. Its row says the address uses a
connection type Avenkin does not use (see "Streams").

In the older handshake the client accepts any of `2025-11-25`, `2025-06-18`, `2025-03-26` and
`2024-11-05` as the server's choice, and stops on anything else. A server that answers nothing
sensible to `initialize` but does answer requests keeps working as today (the bare
single-request server): it is remembered as "older, no handshake".

The era and the version are kept in memory, per server and address, for the life of the process: a
launch asks again. Nothing is stored. They are dropped when the server's configuration changes, and
when they stop working: a modern server that answers `-32022` or with a refusal that is not the
modern protocol's own, and an older one that still answers 400, 404 or 405 after its one retry.

**A pure core decides all of it.** `MCPProtocolProbe` takes the status, the content type and the
body of an answer and returns one of the rows above. `MCPRequestBuilder` takes an era, a version,
a method and its parameters and returns the body and the headers. Neither touches the network.

### What each era changes in what the client does

| | Today | Older eras | Modern |
|---|---|---|---|
| Request ids | 0, 1 and 2, reused | A counter per server, never reused in a session | The same counter |
| Version header | None | The version the server chose, from 2025-06-18 | Always, and equal to `_meta` |
| `Mcp-Method`, `Mcp-Name` | None | None | Always (`Mcp-Name` on `tools/call`), encoded when the name is not plain text |
| `Mcp-Param-…` headers | None | None | Sent when a tool asks, from the arguments **after** the outbound screen. A tool with an invalid annotation is left out of the list. |
| Session id | Kept | Kept. A 404 starts a new session once. Removing a server or signing out ends the session with a DELETE, best effort. | None |
| Capabilities declared | Empty | Empty | Empty |
| `clientInfo` | `Avenkin` / `1.0` | `Avenkin` and the app's real version | The same |

**Capabilities stay empty on purpose.** The client declares no way to ask the wearer a question
for a server, no sampling and no roots. So an older server has no business sending requests, and
a modern one must not answer `input_required` with questions. If either happens:

- A `ping` from an older server is answered (P4: it needs the stream read as it arrives).
- Any other request from a server is answered "method not found" (P4, for the same reason).
- `input_required` ends the call with a plain line for the model: the server asked for something
  Avenkin does not provide.

**Reading results, in every era.**

- `isError: true` is a failed tool. The model is told it failed and is given the server's text,
  framed as untrusted like every result. Today it reads as success.
- A JSON-RPC `error` gives its code's meaning in the app's words. The server's `message` is
  passed to the model as untrusted text and is never shown as the app's own.
- With no text parts and a `structuredContent`, that is given as JSON.
- Parts that are not text (image, audio, a resource link, an embedded resource) are counted and
  named in one line ("the server also sent 1 image, which was left out"). They are not fetched. A
  link in a result is never followed by the client.
- `resultType` other than `complete`, `input_required` or absent is an invalid answer.
- `tools/list` follows `nextCursor`, up to 20 pages and 500 tools per server. Past that the row
  says how many were left out.

**When the tool list is read again.** At launch, when the wearer taps Discover Tools, after a
server's configuration changes (all as today), and new: when a call is answered "unknown tool" or
with a header mismatch, and when the app returns to the front with a list older than the server's
`ttlMs` and older than 15 minutes, whichever is longer. A refused call reads the list again at most
once a minute per server. A server that gave no `ttlMs` is not read again on return to the front.
Never on a timer. Every list read passes the definition scan and the digest review, so a
definition that changed is quarantined exactly as now.

### Sign-in

**It starts with a tap.** Sign-in opens only from a button the wearer pressed on the phone: Sign
in on a server's row, or Install on a catalogue entry that needs it. It never opens from a tool
call, a tool's result, something the model said, or a refusal that arrives during a conversation.
A call that is refused for want of a sign-in fails with one line the assistant can say: the
server needs the wearer to sign in again, in Settings › MCP Servers.

**The steps, each a pure function with the network behind a seam.**

1. **Ask.** Send the probe with no credential. A 401 is expected.
2. **Find the server's metadata.** From `WWW-Authenticate` if it names one, else the two
   well-known addresses in order. If there is none at all, try the sign-in metadata on the
   server's own host (the 2025-03-26 arrangement). Endpoints are never guessed.
3. **Check it.** The document's `resource` must be the server's address, or its host with a path
   that the address starts with. Another host is refused.
4. **Pick the sign-in server.** The first `https` entry in `authorization_servers`.
5. **Read its metadata** in the specification's order. The `issuer` must match exactly. It must
   list S256. Its authorization and token addresses must be `https`.
6. **Decide who the client is.** A client id the catalogue entry carries; else the app's Client
   ID Metadata Document if the server takes them; else register (with `application_type`
   `native`, no secret, the app's name and redirect) if there is a registration address; else ask
   the wearer for a client id in the editor. A registration is kept in the Keychain under the
   sign-in server's `issuer`, and is never used anywhere else.
7. **Show the wearer where they are about to sign in** (see "Keeping the sign-in page from
   becoming a phishing route").
8. **Open the system sign-in sheet** (`ASWebAuthenticationSession`) on the authorization address
   with `response_type=code`, the client id, the redirect, the S256 challenge, a fresh `state`,
   `resource` and the scope. The issuer is recorded before the sheet opens.
9. **Take the redirect.** `state` must be the one sent, compared in constant time, used once.
   `iss` is checked as 2026-07-28 says, before the code goes anywhere. On a mismatch nothing from
   the answer is shown.
10. **Exchange the code** at the token address from step 5, with the verifier and `resource`.
11. **Store the tokens**, then run discovery.

**The redirect** is an `https` address on a host the app is associated with (decided 2026-12-26; the
address proposed is `https://avenkin.com/mcp/signed-in`), given to the sheet as its `https` callback. Only Avenkin can
receive it, because iOS ties that address to the app. A redirect to the phone itself with
`LoopbackCallbackServer` is allowed by the specification and is the fallback if a real server
will not take the `https` one; it is not built unless the device pass shows it is needed. A
private scheme is not used: the specification's one rule leaves it out, and the app's own relay
refuses to register one.

**The Client ID Metadata Document** is a small JSON file on the public site (decided 2026-12-26:
`https://avenkin.com/oauth/mcp-client.json`): the address itself as `client_id`, `client_name`
"Avenkin", the redirect, `authorization_code` and `refresh_token`, no secret. **Its address is
the app's identity at every server that takes it. Changing it later signs every wearer out**, so
it was decided once (decision 3) and does not move.

**Tokens in the Keychain.**

- One Keychain item per server, apart from the `mcpServers` item. It holds the access token, the
  refresh token if one was given, the expiry, the scope granted, the issuer, the `resource`, and
  the client id it was issued to.
- This device only, never synced, readable after the first unlock so a call made with the phone
  locked still works.
- A token is never put in `MCPServerConfig.headers`, never in an address, never in the editor,
  and never in an export of settings.
- The transport adds `Authorization: Bearer …` itself, last, and only to a request for the exact
  server the token was issued for. A request that carries a token follows no redirect.
- Changing a server's address, or removing the server, deletes its tokens.
- The type that holds them describes itself as "redacted", as `EntraOAuth.Credentials` does.
- The tokens join `Config`'s list of credentials as literal values, so the support report's
  redactor masks one that leaked into any line.

**Refresh.**

- Five minutes before expiry, and once on a 401 that follows a token, through
  `SingleFlightRefresher`: one refresh at a time per server.
- The new refresh token is written before the new access token is used.
- A refusal that means the credential is dead (`invalid_grant`) deletes the tokens and the row
  says Sign in again. A network fault keeps them.
- One refresh and one retry per call, then stop. Never a loop.
- A 403 for more scope is never answered automatically. The row says the server asks for more
  access and offers Sign in again. The scope names are shown as the server's words.
- An answer lost on the way to a refresh that replaced the token ends the sign-in. The row says
  Sign in again. The relay of Plan OB behaves this way by design.

**Sign-out.**

- Sign out deletes the tokens on the phone first. That always works.
- Then, best effort: tell the sign-in server to revoke the refresh token if its metadata names a
  revocation address, and end the session on an older server.
- The row then says what is true. With a confirmed revocation: "Signed out." Without one: "Signed
  out on this phone. Notion may still list Avenkin until you remove it there."
- Removing a server signs out first.

**What the wearer sees.**

| Where | What |
|---|---|
| A catalogue entry that needs sign-in | What it can do, then one button: **Install and sign in**. No token field. |
| The system sheet | The server's own page, with its address showing. Avenkin sees nothing typed there. |
| The server's row | One of: **Signed in** · **Not signed in** (Sign in) · **Sign in again** with the reason in one line (it ran out, the server ended it, the server asks for more access) · **Signing in…** |
| The server's detail | When it was signed in, what access was granted in the server's own words, Sign out. |
| A hand-added server that answers 401 | "This server asks you to sign in." and a Sign in button, in place of an error. |
| In a conversation | The assistant says the server needs a sign-in again and where. It never opens a sheet. |
| A sign-in that fails | One sentence saying which step failed, in the app's words. Never the server's error text as the app's own. |

Every state is a label VoiceOver reads, and none depends on colour.

### Keeping the sign-in page from becoming a phishing route

The danger: the address of the sign-in page comes from the server. A server that is hostile, or
taken over, can name any page, for example one that imitates a well-known login. These rules
stand between that and the wearer.

1. **Only the system sheet.** Never a web view inside the app, and never handing the address to
   another app. The sheet shows the real address. Avenkin cannot read what is typed. The phone's
   passwords and passkeys are offered only on the real site, which is the strongest check there
   is: a look-alike site gets no saved password.
2. **A catalogue entry pins its sign-in host.** Each entry that signs in lists the hosts its
   sign-in may use (`sign_in_hosts`). Metadata that names any other host is refused, with a line
   that says the server pointed somewhere unexpected. This is what lets a catalogue install stay
   one tap.
3. **A hand-added server always shows a confirmation first**, in the app's own words: "*label*
   (`host of the server`) asks you to sign in at `host of the sign-in page`." When the two hosts
   do not share a site, a second line says so: "That is a different site from the server." The
   wearer continues or cancels.
4. **Hosts are shown as the app reads them**, from the address, in their plain ASCII form, so a
   look-alike written in another script shows as what it is. A name the server gives itself
   (`resource_name`, `client_name`, any description) is never the headline. Where it is shown at
   all it is marked as the server's own words, cut to one line, with hidden characters removed.
5. **Only `https`.** The authorization, token, registration and revocation addresses must be
   `https`. Nothing else is ever opened or called. A server on the wearer's own network with a
   cleartext sign-in keeps the pasted token it uses today.
6. **Metadata is fetched narrowly.** GET only, `https` only, no redirects followed, no cookies,
   no credentials, at most 256 KB, JSON only, a short timeout. The server's own metadata must be
   on the server's host. A sign-in server on a private address is taken only when it is the same
   host as a server the wearer typed themselves. This keeps a server from pointing the phone at
   things on the wearer's own network.
7. **The redirect comes back only to Avenkin**, to one exact address, with a `state` that is used
   once and an `iss` that must match the sign-in server recorded before the sheet opened. The
   code goes only to that server's token address. PKCE makes a code that someone else saw
   useless.
8. **A token goes only where it was issued for**: one server, one address, no redirects. A server
   cannot get another server's token, and the model never sees any token.
9. **Nothing a server says can start a sign-in.** Not a tool's result, not an `input_required`,
   not a link. A server that asks the client to open an address is refused, because the client
   declares no way to do it.
10. **The wearer is asked at most once per tap.** A sign-in that fails does not reopen the sheet.

### Keeping tokens out of logs

- The new files write only through `PrivacyLog`, with new typed events: a sign-in step
  (`discovery`, `metadata`, `registration`, `authorize`, `exchange`, `refresh`, `signOut`), the
  server as a `PrivateIdentifier`, and an outcome from a closed list. No free text.
- Never logged, in any build: an access or refresh token, a code, a verifier, a `state`, a client
  secret, the authorization address (it carries the `state` and the challenge), the address the
  sheet came back to (it carries the code), a token answer's body.
- A refusal from a token address is logged as its `error` word only when that word is on the
  standard's list, else as "other". Its description is never logged or shown.
- The support report says, per server: signed in or not, and whether the token is current. No
  values.
- `MCPTransportError.http` carries up to 200 characters of a server's body into its description.
  Sign-in errors get their own type with no body at all.
- `./Scripts/check-privacy-logging.sh` already fails a build that logs outside `PrivacyLog`. A
  new test adds the token-shaped checks listed under P2.

### The catalogue

**Version 2 of `mcp-catalog.json`.** An entry that signs in gains `sign_in_hosts`, and may carry
a `client_id` for a server that has no other way. A version 1 reader ignores both.
`MCPAuthKind.oauth` becomes real: `isAutomated` is true for it once P2 is in.

**The entries, as they should read at the end.**

| Entry | Address | Way in | Note |
|---|---|---|---|
| Notion | `https://mcp.notion.com/mcp` | Install and sign in | Pinned to `mcp.notion.com`. |
| Linear | `https://mcp.linear.app/mcp` | Install and sign in | **Not in the catalogue since 2026-12-26 (owner).** This row is what the entry would be if it comes back. Pinned to `mcp.linear.app`. An API key in the editor stays possible. |
| GitHub | `https://api.githubcopilot.com/mcp/` | A personal access token, pasted | Its sign-in takes no app that has not registered with GitHub by hand (decision 4). The hint says how to make the token and nothing else. |
| Home Assistant | `http://{host}:8123/api/mcp` | A long-lived access token, pasted | Only after P0's check on a real Home Assistant, which passed 2026-12-26. One on a public `https` address can be added by hand and signs in like any server. |
| Slack (own server) | as now | A pasted token | No change. |
| Graph Memory (own server) | as now | A pasted token, Agent Mode | No change. |

*The table above is as of P3. "More entries" under P3 lists what was added on 2026-12-31.*

**An entry is switched to "Install and sign in" only after that server has been seen to sign in
and list its tools from a phone.** Until then it keeps the wording that is true: a pasted token.
*Set aside for Notion by the owner, 2026-12-28: switched untested, while the app is on TestFlight.
The rule stands for any other entry, and the check on Notion is still owed.*

**Wording rule for every hint and note:** it says what the wearer does and what Avenkin does,
today. No "coming", "soon", "deferred", "not yet", "for now". A guard test holds the rule.

### Streams

**A POST answered with a stream.** What is needed, and nothing more:

1. **Read it as it arrives.** `consentedBytes` exists beside `consentedData`. Feed
   `SSEEventParser.consume`, which already copes with chunk boundaries.
2. **Stop at the answer.** The answer is the event whose JSON has the request's `id`, has
   `result` or `error`, and has no `method`. Then the stream is closed. Today the id alone is
   matched, so a server's own request with the same number would be taken for the answer.
3. **Do not wait for the server to hang up.** Today a server that keeps the stream open after
   answering makes every call fail at the 120 s limit, with the answer already received.
4. **Pass over what is not the answer.** Progress and log notifications are dropped. An event
   with empty data (the 2025-11-25 opening event) is skipped; today the "first event" fallback
   would return it as the answer. The "first event" fallback goes.
5. **Limits.** 4 MB per answer, 2,000 events, 120 s overall for a tool call, 30 s without a byte.
   (As built, the wait without a byte is 120 s: see P4.)
6. **A stream that ends with no answer** is a failed call, and the model is told the server
   closed the connection before answering. For a call that changes something, the model is told
   it may or may not have happened. Nothing is sent again by the transport. The existing
   idempotency key is what makes a retry by the caller safe where a server honours it.

**Coming back to a stream the server closed early (2025-11-25 only).** Not built. It was in one
revision and is gone from the next. If the live check finds a server that depends on it, it is
added then, bounded by the call's own time limit (decision 6).

**The old HTTP+SSE connection (2024-11-05).** Not built. It has been deprecated since 2025-03-26,
and both catalogue servers that were listed with it now have a one-request address. `sse` leaves
the editor's picker. A saved server of that kind still loads, and its row says the address uses a
connection type Avenkin does not use and to change it to the server's current address (decision
5).

**A stream that stays open, on a phone.** Not built, and the reasons are worth keeping:

- What it would bring: a notice that a server's tool list changed. Nothing else this client
  uses.
- iOS suspends the app when it is not in front and not playing or recording. The stream dies
  with it, and 2026-07-28 has no way to ask for what was missed.
- While it is open it is a held connection per server, on the radio, for a notice that almost
  never comes.
- The specification gives the alternative itself: a freshness time on the list, and a client that
  "relies entirely on TTL-based freshness".
- A changed list has to pass the scan and the digest review whenever it is read. Reading it at
  the moments named above loses nothing but minutes.
- A server that needs to reach the wearer when the app is not in front is what the relay of
  Plan OB is for, with a push behind it.

Plan BL wants a stream from its own peer, under its own contract. That stays BL's. The reader
built in P4 (bytes in, events out, limits, a clean stop) is written so BL can use it.

## Phases

Each phase is one pull request. Each names what runs headless and what needs a server or a phone.

### P0 — Say what is true today

Text and data only. No sign-in, no protocol change.

- Replace the nine strings listed under "What exists" (six in the catalogue, two on screens, one
  error) with what the app does today.
- Linear: the address becomes `https://mcp.linear.app/mcp`, one request per call, with an API key
  pasted as a Bearer header. This entry cannot work as listed, so this is a repair. **Not done:
  the entry was taken out instead (owner, 2026-12-26). The repair stays written here for when it
  comes back.**
- Home Assistant: the address becomes `/api/mcp`, one request per call, **after** the check
  below. If the check fails, the entry says exactly what works and what does not. **✅ Done
  2026-12-26** ([#1598](https://github.com/straff2002/OpenGlasses/pull/1598)): the check passed and the address is changed.
- GitHub and Notion: the hint says to paste a token and how to make one, and that Avenkin sends
  it as a Bearer header. Notion's says who can make one.
- A guard test fails on "coming", "soon", "deferred", "not yet", "for now" and "isn't wired" in
  the catalogue file and in the four MCP screens.
- `mcp-catalog.json` goes to version 2 only in P3. P0 changes no shape.

**Headless:** the guard test; `MCPCatalogTests` still pass with the changed rows; the bundled
file loads with nothing rejected.
**Needs a server:** one `initialize` and `tools/list` against a real Home Assistant at
`/api/mcp` with a long-lived token, from the simulator or a phone. The result is written into
this plan. (The same check against Linear was dropped with the entry.)

#### As built (2026-12-26, [#1592](https://github.com/straff2002/OpenGlasses/pull/1592))

One pull request, three code commits kept apart so any one can be lifted out: the wording and
the catalogue; four client fixes brought forward; the app's own refusal of a Tailscale name over
plain `http`, removed.

**The wording and the catalogue.**

- The nine strings are replaced, and a tenth of the same kind was found and left: the
  developer-only local server screen says its secure pairing "is not implemented yet". That
  screen is outside this plan. The guard names it as its one exception, and a test fails once
  the exception is no longer needed.
- The guard (`MCPWordingGuardTests`) holds the six phrases and three more (`not wired`,
  `not … yet`, `ships`), because the six alone do not catch three of the nine old strings. It
  also fails on a plan letter in the catalogue file or on the four screens.
- Notion and GitHub change `kind` from `oauth` to `bearer` in the file. The install screen puts a
  typed token in the `Authorization` header only for `bearer` and dropped it silently for
  `oauth`, so the new hints would have been false. A test pins that a typed token is sent.
- **Linear is out of the catalogue** (owner, 2026-12-26: not for the moment), and no screen, test
  or string names it. Its repair, for when it comes back: the address
  `https://mcp.linear.app/mcp`, one request per call, an API key pasted as a Bearer header (a key
  is made in Linear under Settings › Account › Security & Access, and a workspace's admins can
  stop members making one). The live check against Linear is dropped with the entry.
- **Home Assistant is not repaired yet.** The entry keeps the event stream address and its notes
  now say that Avenkin does not make that kind of connection. What is known, read with no token
  on a Home Assistant 2026.12.3 with the MCP Server integration loaded (2026-12-26): a POST to
  `/api/mcp` answers 401 and a GET answers 405, so that address exists; `/mcp_server/sse` also
  still answers 401; an unknown path answers 404. Not shown: that a long-lived token is accepted
  at `/api/mcp`, or that this client completes `initialize` and `tools/list` there. **That check
  is still owed**, and the entry's address changes only after it.
  **Checked and repaired later the same day (2026-12-26, [#1598](https://github.com/straff2002/OpenGlasses/pull/1598)).** The entry now
  installs `http://{host}:8123/api/mcp` with the one-request type.
  - What was run: build 858 on a phone, on the same home network as a Home Assistant 2026.12.3 with
    its MCP Server integration loaded. Build 858 has the client from before this plan, which opens
    with `initialize` asking for 2024-11-05. The server was added by hand, not from the catalogue:
    `/api/mcp` on port 8123 over plain `http`, one request per call, a long-lived access token
    pasted as an `Authorization: Bearer` header.
  - What happened: the token was accepted, `initialize` and `tools/list` completed, and 27 tools
    were read. In a conversation the assistant asked to run Home Assistant's turn-on tool for the
    lights in one room. After the wearer approved, the call succeeded in 0.3 s, and Home Assistant
    itself then showed those lights on.
  - Not shown: the current client against a Home Assistant. Build 858 predates P1 and P4, so the
    modern form first, the older handshake asking for 2025-11-25, and the reading of stream answers
    were not exercised. Also not shown: an install from the catalogue entry itself.
- Read on each service's public pages, 2026-12-26. Confirmed: Notion's "MCP token" (New MCP
  token in its Developer portal, workspace owners on Business and Enterprise plans, sent as a
  Bearer header); GitHub's personal access token as a Bearer header and the path to make one.
  Not stated on the pages: the menu path to Notion's Developer portal; whether GitHub needs a
  fine-grained or a classic token; whether Home Assistant takes a long-lived token at `/api/mcp`
  (every example there signs in). The check on 2026-12-26 showed that it does.

**Four client fixes, brought forward from P1 and P4** (marked ✅ in those phases):

1. A tool that reports its own failure (`isError`), or a server that refuses the call with an
   `error` object, reaches the model as a failure. The server's words go inside the untrusted
   envelope, and the sentence around them names the tool as the model called it.
2. Every page of `tools/list` is read, up to 20 pages and 500 tools, and every tool on every
   page goes through the same scan and review. A server whose list was cut short is marked.
3. The answer to `initialize` is read and kept per server: version, capabilities, instructions.
   Nothing acts on it, the instructions reach no prompt, and the version sent is unchanged.
4. An answer that arrives as a stream is matched as a response, so a server's own request with
   the same id is not taken for it.

**The app no longer refuses a Tailscale name over plain `http`** (owner, 2026-12-26, after
trying a real Home Assistant from a phone on build 858). A release build refused `http://<name>.ts.net:8123/…` before
anything was sent, and the only trace was a log line reading `badURL`.

- `EndpointPolicy` now accepts a host that is `ts.net` or ends in `.ts.net` over `http` and `ws`
  in a release build, on `localNetwork` and `gateway` routes only. Loopback, cloud and public
  routes still refuse it, and so does a host that only looks like such a name (a trailing dot
  included). The app cannot prove where the name resolves: its spelling is taken as the wearer's
  word that it goes through their own tunnel. `URLFetchGuard` is unchanged, so a tailnet name is
  still not a private host anywhere else. **This removes the app's own refusal and nothing more.**
- **Whether iOS then lets the request through is not verified, and needs a phone.** The app's
  `Info.plist` carries a transport security exception for `ts.net`, but public reports from
  other iOS apps with the same exception go both ways: some connect to a `ts.net` name over plain
  `http` or `ws`, and one found that iOS still moved the request to TLS, where it failed.
- **The way known to work is `https` on the Tailscale name** (Tailscale's own serving, with a
  real certificate). The app's rule and iOS both accept that with no change.
- A Tailscale number (`100.x.y.z`) over `http` passes the app's rule and is refused by iOS as not
  local (error -1022, seen on the phone, and every report agrees). This plan does not change
  that.
- An MCP server whose address was refused now says why on its row in Settings › MCP Servers: no
  web scheme, a sign-in inside the address, an unencrypted connection to a host the app cannot
  tell is the wearer's, or iOS refusing the connection (with its own sentence for a Tailscale
  number). Before, discovery failed with nothing on screen. No line tells the wearer to use a
  Tailscale name over `http`: they suggest `https` or the server's address on the home network.
  The log names the kind of refusal and never holds the address.
- The same exception reaches a pasted or scanned gateway setup code, which is checked on a
  `gateway` route. It still only fills a gateway that has no address.

**Checked:** on macOS, in scratch packages outside the app: the wording guard, the answer reader
and the stream parser against the real files (34 tests); the guard run against the old files,
where it failed as it should; and the endpoint rule, the transport and the client tests against
the real sources with stand-ins for the rest of the app (146 of 154, the other 8 being catalogue
tests that need the bundled file). **Not checked:** anything on a phone or against a server, and
the new row line has never been seen on a screen. The app's own test target first compiles and
runs these in CI on the pull request.

**Owed:** the current client (P1 and P4 included) against a Home Assistant, installed from the
catalogue entry; a check on a phone that a `ts.net` name over plain `http` gets past iOS, which has
not been tried on a build with this change; a look at the new row line on a phone. The changed and new
strings are translated ([#1597](https://github.com/straff2002/OpenGlasses/pull/1597)).

### P1 — The protocol

**Written 2026-12-26.** The probe, the older handshake asking for 2025-11-25, and the era kept per
server (`MCPProtocolProbe`, `MCPRequestBuilder`, `HTTPTransport`); ids from a counter; the
protocol's headers, which a header saved with the server cannot set; arguments as headers, from the
screened arguments, with a tool that asks for them wrongly left out (`MCPToolHeaderAnnotations`);
one new session after a 404, and the DELETE that ends one when a server is removed or changed;
results read as designed (`MCPAnswerReader`); the list read again after a refusal and on return to
the front. `MCPClient.protocolStatus` holds the era, the version, what was left out and when the
list was read, for the servers screen. The server's instructions are kept, cut to 4,000 characters,
and reach no prompt.

**Owed:**

- The "Needs a server" check below, inside the app.
- **✅ Written 2026-12-26 ([#1614](https://github.com/straff2002/OpenGlasses/pull/1614)).** The row text on the servers screen for tools left out
  (`MCPServerRowLine`): how many are past the limit of 500, how many the protocol does not allow,
  and, when the list was not read to its end, that some are missing, with no number because it is
  not known. A line about why the server cannot be used comes first and alone. Not looked at in the
  app. Its five strings are translated (2026-12-27).
- **✅ Written in P4 (2026-12-26).** Answering a server's `ping`, and "method not found" to its
  other requests. Both need the stream read as it arrives, so they moved to P4.
- **✅ Done 2026-12-26 ([#1597](https://github.com/straff2002/OpenGlasses/pull/1597)).** The catalogue sync for the two new strings, with the eleven others the plan's pull requests added.

**Why a server has no tools (written 2026-12-26, [#1601](https://github.com/straff2002/OpenGlasses/pull/1601), a follow-up to P0 and P1).** When "Discover Tools"
fails, the row says what happened:

- A refusal by status: 401 and 403, worded by whether a saved header was sent; 404 and 405, which
  point at the path; 429; 5xx; and any other by its number.
- No answer in time, a name iOS cannot find, no connection to the port, a connection that ended
  early, no network, a secure connection or certificate that failed, and more sent than the app reads.
- An answer that is not a list of tools (a web page, a JSON-RPC error, a result without tools).

The Local Network hint still comes first where it applies. No line holds the address, a header value
or the server's words. Three things have no line of their own: a sign-in that stopped (P2b's row
states), a cancelled request, and a redirect to another address. The app does not follow that
redirect and the transport drops its status, so the row says the answer was not a list of tools.
Which error iOS gives for each real failure is read from the names of its codes, not seen on a
phone. **Owed:** a look at these on a phone. The 18 new strings are translated (2026-12-27).

A server that never answers the probe, rather than refusing it, costs its 10 seconds and is then
sent the older handshake, as it was before the probe existed. Any other fault on the network is
passed on and nothing is remembered: it says nothing about the era.

- `MCPProtocolProbe` and `MCPRequestBuilder`, pure. The era and version remembered per server.
- `initialize`'s answer is read: version, capabilities, instructions. The instructions are kept
  as untrusted text and are not put in front of the model by this plan. **✅ Done in P0's pull
  request**: the answer is kept per server and nothing acts on it. Acting on the version (the
  era, the header) is still P1.
- The version header, the two method headers, the `Mcp-Param-…` headers after the outbound
  screen, ids from a counter, the 404 that starts a new session, the DELETE that ends one.
- Results read as under "Reading results". Pages followed. The list read again at the named
  moments. **✅ Done in P0's pull request**: `isError`, the `error` object and text content, and
  every page of `tools/list` with the cap. **Still P1**: `structuredContent`, counting the parts
  that are not text, `resultType`, reading the list again at the named moments, and the line on
  a server's row when its list was cut short (the client marks such a server; no screen reads
  the mark).
- `clientInfo` carries the real version.

**Headless:** a table test for the probe (every row above, both pages' reading of the fallback
trigger, a body that is not JSON); golden tests for the request bodies and headers in each era;
`URLProtocol` scripts for: modern first try, version retry from a `-32022` list, fall back to
`initialize`, each older version accepted, an unknown one refused, the era forgotten when the
address changes, a 404 with a session, `isError`, an `error` object, `structuredContent` alone,
mixed content, an unknown `resultType`, three pages of tools, the page cap, a tool with a bad
`x-mcp-header`, a name that needs encoding in `Mcp-Name`, and that `Mcp-Param-…` values are the
screened ones. The existing transport tests must pass unchanged where behaviour is unchanged.
The scripts for `isError`, an `error` object, three pages of tools and the page cap exist since
P0's pull request (`MCPClientAnswerTests`, `MCPAnswerReaderTests`); P1 adds to them.
**Needs a server:** which era and version each reachable server answers (the Plan OB test relay,
GitHub with a token, a Home Assistant; Linear only if the entry comes back). Recorded in this plan. This is the
first real evidence of how common 2026-07-28 is.

**Read on 2026-12-26 with a command-line request from a Mac, not from the app** (so it says how
servers answer, and nothing yet about the app's own code):

- Four public servers that need no sign-in answered `server/discover` with
  `supportedVersions: ["2026-07-28"]`. One of the four sent that answer framed as an event stream.
  All four also still answered the old `initialize` (with `2024-11-05`), two of them minting a
  session id. One of them, sent a modern `tools/list`, answered `resultType: complete`, `ttlMs: 0`
  and three tools.
- A fifth public server answered the probe with 400 and error `-32000` ("session id header is
  required"), then answered `initialize` and minted a session. That is the "older" row.
- Notion, Linear and GitHub answered 401 before anything else, with an empty or plain-text body.
  That is the "sign-in needed" row, and their era stays unknown until P2.

So the modern form is already common, a server can speak both, and the probe's answer can arrive
framed. **Still owed:** the same check made by the app itself, in the simulator, against a modern
server, an older one, the Plan OB test relay and a Home Assistant.

### P2 — Sign-in

Two parts, and the first can merge alone.

**P2a, the core (headless).** `MCPAuthDiscovery` (the 401, the well-known order, the checks),
`MCPAuthServerMetadata` (the order, the issuer match, S256, `https`), `MCPClientIdentity` (the
four ways, in order, bound to the issuer), `MCPAuthRequest` (the authorization address, the
redirect check, `state`, `iss`), `MCPTokenStore` (Keychain, redacted description),
`MCPTokenRefresher` on `SingleFlightRefresher`, sign-out, the new `PrivacyLog` events, and the
transport adding the header and refusing redirects.

**P2b, the edge (a phone).** The system sheet with the `https` callback; the associated domain
and its file on the public site; the Client ID Metadata Document on the public site; the
confirmation screen; the row states; Sign out; the line the assistant says.

**Headless:** a scripted sign-in server behind the network seam playing the whole flow, in the
manner of `InMemoryAgentRelay`:
- discovery from the header, from each well-known address, and from none;
- a `resource` on another host, an issuer that does not match, no S256, a cleartext endpoint, a
  metadata address on another host, a private-address sign-in server for a public server, a
  redirect during a metadata fetch, an oversized document: each refused with its own reason;
- each of the four identities chosen in order; a registration reused only at its own issuer;
- `state` wrong, `state` used twice, `iss` wrong, `iss` missing when the server says it sends it;
- the exchange; a refresh that replaces the token; two calls at once making one refresh; a dead
  credential; a network fault that keeps it; a 401 loop that stops after one retry; a 403 that
  asks for more and waits for the wearer;
- sign-out with and without a revocation address; tokens gone when the address changes or the
  server is removed;
- a token never sent to another server, never on a redirect, never in an address;
- **the log checks:** a full flow run with a known token, code, verifier and `state`, and none of
  the four appears in any `PrivacyLog` event, in `String(describing:)` or `dump` of any new type,
  in any error's description, or in the support report.

**Needs a server:** the same flow from the simulator against the Plan OB test relay (it has
discovery, registration, PKCE and tokens that replace themselves; the one-time code is typed by
hand). Asked of Plan OB's owner first; the test copy, not the live host.
**Needs a phone:** the sheet returning to the app; a saved password or passkey offered on the
real page; the confirmation screen and the rows at the largest text size and with VoiceOver;
Notion end to end (and Linear, if the entry comes back); a call made with the phone locked an
hour later, after a refresh.

#### As built: P2a (2026-12-26)

Written, then changed after an independent security review the same day. A Release build of the app
passed before those changes; the changes and all of the tests had not been compiled or run when
this note was written, and nothing has been tried against a server. Nothing in the app starts a
sign-in, so no wearer sees a change.

What exists, under `Services/MCP/Auth/`:

- finding where a server wants its callers to sign in, the sign-in server's metadata, the four
  identities in order, the authorization address with PKCE, `state` and `iss`, the exchange;
- `MCPTokenStore` (Keychain, one item per server), a renewal that runs once at a time, and
  sign-out; removing a server or changing its address deletes its tokens at once;
- the transport carries the token to the exact `https` address it was issued for, in place of a
  saved `Authorization` value, and follows no redirect with it. On a 401 it renews once and asks
  once more. `HTTPTransport.signInReading(for:)` says what a server last said about signing in;
- `MCPSignInCoordinator` plays the whole flow behind seams for the page and the confirmation;
- the `mcpSignIn` network route, data store entry and log event. The support report's redactor
  knows the tokens.

Choices to know about:

- Sign-out deletes the tokens on the phone first, then tells the sign-in server.
- The confirmation comes before the app registers itself, so declining sends nothing in its name.
- A client id the app registered earlier is used before the metadata document.
- "A different site" is said unless one host is the other or sits inside it, so
  `login.example.com` and `mcp.example.com` count as different. The app has no list of public
  suffixes to judge by.
- **For a server the wearer added, every sign-in address must be on the issuer's own host and
  port**: the page, the token address, registration and revocation. Otherwise a hostile server
  could show a real provider's page and take the code at its own token address. A provider that
  splits them over several hosts is refused until a catalogue entry lists those hosts.
- The page's address may not already set a name the app sets (`state`, `redirect_uri` and so on).
- A renewal that finishes after a sign-out, an erasure, a change of address or a new sign-in
  writes nothing. A Keychain that cannot be read does not end a sign-in.
- A whole sign-in request may take 30 s, besides the 15 s limit on waiting for the next bytes.
- What a refusal says is cut down before it is kept for a screen: an address on the server's own
  host, short scope names, a listed error word, and nothing that repeats a token or a saved header.
- A private sign-in address must match the server's port as well as its host, so a home server
  whose sign-in runs on another port is refused.
- A private address is recognised by how it is written, including an IPv4 address inside a NAT64
  one. A public name that points at a private
  address is not caught.
- A token that lives ten minutes or less is renewed halfway through, not five minutes before.
- A server's error text is dropped from a refusal when the request carried a token.
- The first request to each sign-in host asks the app's usual question about sending data to a
  service, and that question speaks of conversation content. P2b should look at the wording.

**What P2b must do because of this:**

- **Say who gets access.** A server can name a real provider as its own sign-in server. If that
  provider ignores `resource`, the token it issues is good for the wearer's account there, and the
  app sends it to the server that asked. Nothing in P2a can see this. The confirmation is the only
  guard for a hand-added server, so it must say that this server gets access to the account at the
  sign-in host, not only where the page is.
- **Compare the address.** `MCPServerConfig ==` compares `id` only. The check that the server is
  still the same one (`isUnchanged`) must compare the address too.
- Offer to try again after the provider's page fails, and call `forgetRegistration(issuer:)`
  first: a provider that has forgotten the app says so on its page, not to the app.

**Untested, and why:**

- Any real server or provider, and the system sheet: they need a server and a phone.
- The real Keychain: the tests check what the app asks it for, because an unsigned test build has
  no Keychain.
- The 30 s limit cutting off a slow answer: the tests check the setting, not a 30 s wait.
- A look-up of a public name that leads to a private address: the app does not do one.
- The whole support report: the tests check its redactor and that it is given the tokens.

**Owed after P2a:** P2b (below); the "Needs a server" run; a call made while the Keychain cannot be read (it
goes out with no token, and the server's refusal then reads as "sign-in needed"); the support report's line saying whether a server
is signed in (only its redaction is done); passing in the hosts and client id of a catalogue entry
(P3).

#### As built: P2b (2026-12-26, [#1607](https://github.com/straff2002/OpenGlasses/pull/1607))

Written. Nothing in it has been seen on a phone, and no real server has been signed in to.

What exists:

- `MCPSignInSheet`: the system sheet with the `https` callback, behind a one-method seam. It shares
  the browser's session (decision 9). Every failure comes out as one fixed word, because the system's
  own error can hold the page's address.
- `MCPSignInModel`: the only thing that can start a sign-in. The MCP Servers screen owns it, and only
  a tap calls it. `MCPSignInRouteGuardTests` reads the sources and fails if the client, the transport,
  the tool router or anything else names it, the sheet or the coordinator.
- `MCPSignInStatus`: a row's state and its one line, worked out from stored facts, and a sentence for
  every way a sign-in can fail.
- The confirmation, a second row under a server for its sign-in, and a screen with the date, the
  sign-in server, the access granted and Sign out.
- What the assistant is told when a call is refused for want of a sign-in, with the screen to go to:
  Settings › Connections › MCP Servers.
- `https://avenkin.com/oauth/mcp-client.json` (from `site/oauth/`), a plain page at the redirect's
  address (from `site/mcp/signed-in/`), the app under `webcredentials` in the site's association file,
  and `webcredentials:avenkin.com` in the entitlement. The site's checks fail a deploy that loses one
  of them.

Choices to know about:

- **Every server gets the confirmation**, one from the catalogue too: no entry lists its sign-in hosts
  until P3.
- **The confirmation says who gets access**: "If you sign in, *label* (`host`) gets access to your
  account at `sign-in host`." P2a asked for this.
- **What is asked for is what is shown.** For a server the wearer added, only scope names the
  confirmation can show are asked for: 32 names of up to 128 characters.
- **More access keeps the access there was.** The request names what the server asked for and what was
  granted before. The 2026-07-28 page gives this as the client's job; "Refresh" above does not say it.
- The system sheet opens once the confirmation has left the screen: iOS does not show one sheet while
  another is going away.
- After the page fails or is closed, the next tap registers the app again at that sign-in server. The
  app cannot tell a wearer who closed the page from a page that refused it.
- Signing out stops offering the server's tools at once, then reads its list again.
- **A server whose address is not `https` shows no sign-in row.** It cannot sign in, and keeps its
  pasted token; its row says why its tools could not be read, where the app knows.
- While the sign-in row says "Not signed in" or "Sign in again", the server's own row does not give a
  reason of its own, so a refusal is not said twice. If the server cannot be reached later, the row
  still speaks of the sign-in, and tapping it says that the server could not be reached.
- A plain "sign in" from a server no longer replaces "asks for more access" or "did not accept the
  sign-in": starting a sign-in and cancelling it used to lose the reason.
- For a server with a saved header, the assistant says that the token or key was not accepted. It does
  not speak of a sign-in.

**Untested, and why:** the sheet, its return to the app, a saved password on a real page, how the
sheet follows the confirmation, how the detail screen closes after Sign out, the largest text size and
VoiceOver: all need a phone. Any real server or provider: the owner's to run.

**Before a phone can try it:** the site's files must be deployed (they are when this merges), Apple's
copy of the association file must have caught up (Apple says within 24 hours), and the app must be
installed or updated after that. A build signed with another team or bundle id is not in the
association file, so a sign-in does not return to it.

**Owed:** the "Needs a server" and "Needs a phone" runs above;
the question about sending data to a service, which can come up before the confirmation and still
speaks of conversation content; and the three P2a leftovers above it (the unreadable Keychain, the
support report's line, the hosts and client id of an entry).

### P3 — The catalogue, one tap

- `mcp-catalog.json` version 2: `sign_in_hosts`, optional `client_id`.
- Notion becomes Install and sign in, only after P2b saw it work. Linear the same way if the
  entry comes back.
- The install screen drops the token field for those entries. `isAutomated` becomes true.
- Hints and notes rewritten once more for what is now true.

**Headless:** version 2 loads; a version 1 file still loads; an entry that signs in without
`sign_in_hosts` is rejected; metadata naming a host outside the pinned list is refused; the guard
test from P0 still passes; `makeServerConfig` puts no token in `headers` for a sign-in entry.
**Needs a phone:** install to first tool call for each switched entry, counted in taps.

#### As built (2026-12-28)

Written. **No sign-in to a real server has ever been made with Avenkin, Notion's included.** The owner
has no Notion account to try it with, and decided on 2026-12-28 to go on as if it works, since the app is
on TestFlight. What was read that day is Notion's public sign-in metadata: every address in it is on
`mcp.notion.com`, it takes S256, and it takes a client metadata document. That shows the entry's one host
is the right one. It does not show that Notion accepts Avenkin.

- `mcp-catalog.json` is version 2. Notion has `"kind": "oauth"` and `sign_in_hosts`. No entry needs a
  `client_id`; the loader and the sign-in take one.
- An entry that signs in is rejected without its hosts, with a host that is not a plain public name, or
  with an address that is not one fixed `https` address, whichever version the file says it is.
- **Install and sign in** adds the server and starts the sign-in with the same tap
  (`MCPSignInModel.install`), then goes back to the list, where the server's row says how it goes. There
  is no confirmation: the entry's hosts take its place, and any other host stops the sign-in before a page
  opens.
- A server at the same address is signed in to, and switched on, instead of being added a second time. Two
  servers with one name would offer the assistant every tool twice.
- A saved server says which entry it came from (`catalogueID`). That counts only while its address is
  exactly the entry's (`MCPCatalog.signInEntry(for:)`). A server whose address was edited gets the
  confirmation again, and so does one added by hand at an entry's address (decision 8).
- `isAutomated` is gone, since it would have been true for everything and nothing read it.
  `takesPastedToken` decides whether the install screen has a token field.
- Notion's note says how to use a Notion MCP token instead, by adding the server by hand. That is the way
  round if the sign-in does not work.

**Owed:** the "Needs a phone" run; the return to the list as the system sheet opens; the screens at the
largest text size and with VoiceOver; the new strings in every language.

### P4 — Answers that arrive as a stream

- `MCPEventStreamReader` on `consentedBytes` and `SSEEventParser.consume`, with the six points
  under "Streams". `HTTPTransport` uses it whenever the answer is a stream.
- A `ping` from an older server is answered, and any other request of its own is answered "method
  not found" (moved here from P1).
- `sse` leaves the picker; the saved-server line; `SSEUnavailableTransport` goes.
- **✅ Done in P0's pull request**, for an answer read in one piece: the answer in a stream is
  matched as a response (it has `result` or `error` and no `method`), so a server's own request
  with the same id is not taken for it (`SSEEventParser.isJSONRPCResponse`,
  `firstJSONRPCResponse`). Reading the stream as it arrives, and the limits, are still P4.

**Headless:** the reader fed byte by byte and in one piece gives the same events; the answer
found among notifications, after an empty opening event, and after a server request with the same
id; the stream closed by the client at the answer; a server that never hangs up; each limit; a
stream that ends with no answer; the idle limit. The existing `SSEEventParserTests` pass
unchanged. (P0's pull request changed one of them: the fixture of
`testJSONRPCResponseSkipsNonJSONData` gained a `result`, because a message with only an id is
not a response.)
**Needs a server:** one that answers every POST as a stream and one that sends progress first.
Notion is tried (and Linear, if the entry comes back); what each does is recorded here.

#### As built (2026-12-26)

Written. The reader and its tests were run by themselves on a Mac, also against a scripted
connection that never ends. The transport, the client, the screen and their tests had not been
compiled when this note was written, and nothing has been tried against a server or on a phone.

- `MCPEventStreamReader` turns bytes into events within the limits, and finds one request's answer.
  Plan BL can use either half.
- `HTTPTransport` reads an event stream with it and closes the stream at the answer. Any other answer
  is read whole, with no size limit, as before. All requests go out through one `send`.
- An error that names no request is taken as the answer. A response that names another request is
  used only if the stream ends with nothing better, as before: some servers number by themselves.
- On first contact, a stream with no answer leads to the older handshake, like any other server that
  does not know the question.
- A call whose stream gave no answer is told to the model as uncertain ("may or may not have taken
  effect"), for every tool: a server's word that a tool only reads is not relied on.
- A `ping` gets an empty result and any other request gets `-32601`, each as its own POST with the
  session, version header and token of the call. They go out beside the call, which neither waits for
  them nor fails with them. A server in the 2026-07-28 form is not answered: it may not ask.
- `sse` cannot be picked, so the picker is gone: there was one type left. A server saved with it loads,
  is sent nothing, and its row says so. Changing its address in the editor changes its type.

**The numbers.** From the design: 4 MB, 2,000 events, 120 s in all for a tool call. Chosen here: 120 s
without a byte, where the design said 30 s (below); one event may be as large as the whole answer (4 MB), because the answer is one
event; other requests have their own time limit in all (15 s, and 10 s for the first question); 16
replies per call, 15 s for each; an id longer than 256 characters is not answered. The total is
counted from when the request left, not from when the wearer was asked about sending it.

**The wait without a byte is 120 s, not the design's 30 s.** Before this phase a tool call that sent
nothing was given 120 s. A server may open its stream at once, work for a minute and only then answer,
and at 30 s that call would fail where it used to succeed, with the model told it may or may not have
happened. So the wait stays what it was, and for a tool call the 120 s in all is reached at the same
moment. Whether a shorter wait is safe is for the run against real servers to show.

**Owed:** the "Needs a server" run above. Home Assistant's
catalogue entry is repaired (2026-12-26, [#1598](https://github.com/straff2002/OpenGlasses/pull/1598)) and installs with the one-request type.
A server already saved from the old entry keeps the old type, is sent nothing, and its row shows the
line until its address is changed in the editor.

#### More entries (2026-12-31)

The owner asked for TickTick, Google Maps and any others worth having. About sixty hosted servers
were asked, from a Mac, what they need: their public metadata, and for the open ones their tool
list and at most one search. Nothing was signed in to and no app was registered anywhere.

**Added, under headings (`group` in the file, `MCPCatalog.groups` in the list):**

| Way in | Entries | What was seen |
|---|---|---|
| A token, pasted | TickTick, Airtable | Both services document it. |
| Install and sign in | Todoist, Granola, Fireflies, Cal.com, OpenStax | The sign-in page opened for Avenkin's published client id and refused a made-up one. Nobody signed in. |
| Nothing | Exa, Kiwi.com, trivago, Semantic Scholar, Microsoft Learn, DeepWiki | Each listed its tools with no account, and all but trivago answered one call. `ToolDefinitionScanner` passes every tool they have. |

The rule above, that an entry signs in only after that server has been seen to sign in from a phone,
is **not met** by the five. Merging them is the owner's decision to set it aside again.

**Left out, and why:**

- **ClickUp, Dropbox, Atlassian.** They take only the apps on their own lists. Avenkin has to ask.
- **Asana, HubSpot, Box.** They take only an app registered with them by hand.
- **Supabase, Miro, Coda.** Their sign-in expects a secret, which an app on a phone cannot keep.
- **TickTick's own sign-in.** It names its sign-in server with a final slash in one document and
  without it in the other, and `MCPAuthServerMetadata` asks for the same spelling. The check stays.
- **monday.com, Basecamp, HEY, Evernote, Readwise, Calendly, Zapier, IFTTT, Otter and others.** They
  may well work. Whether they take Avenkin shows only by registering or signing in.
- **Context7 and Parallel.** They work with no account, but the scanner marks them: Context7's
  descriptions read to it as a hidden instruction, and Parallel's `web_search` has our own tool's
  name. A one-tap entry should not arrive with a warning, and Exa and DeepWiki do the same jobs.
- **Anything that trades, pays or moves money, and tools for running websites and servers.**

#### Google Maps (2026-12-31)

The owner asked for the source links and notices, so that it could go in. Read the same day: Google's
attribution page for the Maps Experience agent tools and its service-specific terms. The rules go by
the server's address (`GoogleMapsAnswer.host`), so a server added by hand gets them too.

| What Google asks | What the app does |
|---|---|
| The sources directly after the answer, one tap away | `GoogleMapsUse` is saved with the reply and drawn first under it: "Google Maps", then **Sources (n)**, each with Google's title and link |
| "Google Maps" not translated, recased or wrapped | `GoogleMapsCredit` |
| A notice on the screen whenever it is used, or a spoken one the first time and every six months | Both: under the reply and as the last line of the lens card every time; spoken after the first reply and again after 150 days, counted only when heard to the end |
| A standing explanation in settings | On the MCP Servers screen while such a server is there |
| The assistant can say where an answer came from | A line on each of the server's tools, and a note with the reply when the conversation is replayed |
| A written record of a spoken conversation, with the sources | Only a turn that is saved may ask (`GoogleMapsTurn`). Live voice, private conversations, tasks that run by themselves, photo questions and conversations with history off are refused before anything is sent |
| Kept only in the wearer's own conversation, two years at most | Not passed to the memory of facts; refused while a job is open, because a job's record is handed on; the reply is deleted after 700 days with any summary written from it |

**Not covered by code:**

- **Google forbids models that train on what they are sent.** The app cannot see an account's terms
  with its AI provider. The entry says to check.
- **A later answer that draws on an earlier one** without asking Google Maps again has no sources of
  its own. The model still knows where the first came from.
- **The wearer asking for an answer to be saved elsewhere,** such as in a note. The model is told not
  to; nothing stops it.

**Owed:** a run with a real key (the owner's), on a phone and on glasses, spoken and typed.

### P5 — The pass on a phone

Everything above that says "needs a phone", in one sitting, with the glasses on for the spoken
lines. Then the strings go to the catalogue of translations in their own pull request, as usual.

Two things seen on build 858 during the Home Assistant check (2026-12-26), to look at here:

- The turn's diagnostic trace recorded the MCP tool call under the name "unrecognised tool".
- The approval card and the status line show the tool's raw qualified name
  (`home_assistant__intent__HassTurnOn`).

## Not in this plan

- **The developer-only local server** (`MCPGlassesServer`, `MCPServerSettingsView`, Plans E, BC
  and DO). Refused in Release builds. Not touched, its protocol version included.
- **Anything Plan OB owns:** the relay, its sign-in page, its tokens, the one-time code, the
  contract between phone and relay, Your agents. Two things read here are OB's to weigh: the
  relay answers 2025-11-25 at the newest, and it registers clients by request only, which the
  current revision deprecates. This plan only borrows the test relay as a server to sign in to.
- **Plan BL's stream** from its own peer.
- **Asking the wearer a question for a server, sampling, roots, resources, prompts, tasks, and
  change notices.** The client declares none of them.
- **Signing in with a code typed on another device, sign-in managed by an organisation, and
  machine-to-machine credentials.**
- **A catalogue fetched from the network.** (New entries were out of scope too, until 2026-12-31.)
- **The old HTTP+SSE connection** (decision 5).

## Decisions (all nine taken by the owner, 2026-12-26, as recommended)

1. **Speak 2026-07-28 first and fall back, or stay on 2025-11-25 until servers move?**
   *Decided: build both in P1 and try the modern form first.* It is the order the specification
   gives, a server that speaks only the new revision refuses the old handshake, and the cost is
   one refused request the first time an older server is met. No server was seen speaking
   2026-07-28, so P1's check reports back with numbers; a result that argues against this order
   is brought to the owner.
2. **Where the sign-in comes back to.** *Decided: an `https` address on a host the app is
   associated with.* Only Avenkin can receive it, and the sign-in page shows a host the wearer
   knows. It needs the associated domain added to the app and a file on that host. A redirect to
   the phone itself is not built unless the device pass shows a server needs it.
3. **The app's identity as a client.** *Decided: host the Client ID Metadata Document at
   `https://avenkin.com/oauth/mcp-client.json`, with registration by request as the fallback
   while servers still offer it.* The address does not change later: changing it signs every
   wearer out.
4. **GitHub.** *Decided: keep the pasted personal access token, said plainly.* Avenkin is not
   registered with GitHub as an app, and no second sign-in flow is built for one entry.
5. **The old HTTP+SSE connection.** *Decided: not built, and `sse` leaves the picker.* Both
   servers that needed it have moved.
6. **Coming back to a stream the server closed early (2025-11-25).** *Decided: not built unless
   the live check finds a server that needs it.*
7. **A stream that stays open.** *Decided: none.* The list is read again at launch, on a tap, on
   a failed call, and on return to the front when it is stale.
8. **May a hand-added server sign the wearer in, or only catalogue entries?** *Decided: yes,
   behind the confirmation screen.* A wearer's own server is the commonest case, and refusing it
   would push them back to pasting long-lived tokens.
9. **The sign-in sheet: share the browser's session, or start clean each time?** *Decided: share
   it.* The wearer is usually signed in to the service in Safari already, and iOS names the site
   before the sheet opens.
