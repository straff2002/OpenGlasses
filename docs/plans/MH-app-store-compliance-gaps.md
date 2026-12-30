# Plan MH — App Store Compliance Gaps (a third-party checklist read against the store build)

> **Changed by Plan [NO](NO-one-report-screen.md) P2 (written 2026-12-01, merged 2026-12-02):** *Report
> this reply* opens the Send a Report screen on that one reply. Its conversation and technical details
> can be chosen instead, never the day. It's still never offered in a private conversation. The review
> notes change in draft PR 1320, merged with the release that has P2.
>
> **P3 (built 2026-12-02)** removed `SupportReportRequest`.
> `ReportScreenRequest.reply` is the request now. See NO's *P3 as built*.

**Status:** 🚧 P0 built 2026-11-18 (headless): the System Boot Time required-reason API is declared,
with a guard test that reads the sources, and the three paywalls state an eligible introductory
offer ("1 week free, then $4.99/month"). P1 built 2026-11-19 (headless): **Report this reply** on
every stored assistant reply opens the support report scoped to that one turn
(`ReportedReplyScope`), never offered in a private conversation; `support.html` publishes the route
and the review notes carry the four lines. Owed: the catalog sync for P0's and P1's strings, and the
P4 device pass. P3's Claude sign-in was removed from every build 2026-12-21 (decision 5). P2 and P4 not
started; P2's copyright line now uses the legal name, SKUNKWORKS NZ
LIMITED. Decision 4 taken as recommended; decision 1 taken 2026-11-25 (convert the developer
membership to an Organization for the company; requested, not yet complete); 3 decisions open.
**Track:** the App Store build. Written for the phone-only variant; since 2026-12-29 (owner) the App Store
version is the glasses build without Meta's experimental features, and every item here applies to it.
**Builds on:**
- `reports/app-store-2026.10/submission-checklist.md` (private),
  the evidence still owed against the exact archive. This plan adds to that list and does not
  replace it.
- Roadmap W04.5 `PrivacyManifestReconciliationTests`, which now also checks required-reason APIs.
- The support report (`SupportReporting`, `SupportReportViews`), which P1 reuses.

---

## Trigger

The owner, 2026-11-18: look up a published App Store compliance checklist and review Avenkin
against it. The checklist has 93 items in 10 sections. Most are already met or already listed in
`submission-checklist.md`. The review found eight gaps. This plan fixes two of them in code now and
sequences the other six.

## The eight findings, and where each goes

| # | Finding | Guideline | Phase |
|---|---|---|---|
| 1 | `ProcessInfo.systemUptime` is used in 10 files, but the manifest does not declare System Boot Time (ITMS-91053) | 5.1 / manifest | **P0 ✅** |
| 2 | The paywalls never state a trial's length or the price after it | 3.1.2 | **P0 ✅** |
| 3 | There is no way to report an AI reply, and no published route for content complaints | 1.2, 4.7 | P1 |
| 4 | `HomeKit` and `CarPlay` are used as search keywords | 2.3.7 | P2 |
| 5 | The copyright names SKUNKWORKS NZ LIMITED while the developer membership is still an Individual one (conversion to an Organization for the company requested 2026-11-25), and the EU DSA trader status is not filed | 5.x / DSA | P2 (decision 1) |
| 6 | The Shared Location and Dating declarations (due 12 Jan 2027) and the new age-rating questionnaire are not done | 2026–27 | P2 |
| 7 | The review notes do not justify the `*.ts.net` plain-HTTP exception | 2.5 / ATS | P1 (notes) |
| 8 | There is no 5.2.2 evidence that a third-party app may use Claude subscription OAuth (`ClaudeOAuth`) | 5.2.2 | **P3 ✅** removed 2026-12-21 (decision 5) |

## P0 — the manifest and the trial line (built)

- `PrivacyInfo.xcprivacy` declares `NSPrivacyAccessedAPICategorySystemBootTime` with reason `35F9.1`
  (elapsed time between in-app events, timers). `systemUptime` is the monotonic clock for camera
  stall recovery, job recording, the bounded HTTP client, My Day, Scan Assist and recipe-regex
  timeouts. It is never sent anywhere.
- `PrivacyManifestReconciliationTests.testEveryRequiredReasonAPIInTheSourcesIsDeclared` scans each
  target's sources (the app, the activity widget, the watch app, the watch widget) for the boot-time,
  disk-space and active-keyboard symbols. It fails when a symbol is used without its category
  declared in that target's manifest. The gap went unnoticed because the old test only checked a
  fixed list.
- `SubscriptionOfferTerms` turns a StoreKit introductory offer into one sentence for each payment
  mode: a free trial, pay as you go, or pay up front. `StoreKitService.introOfferEligibleIds` holds
  the products this account can still take an offer on, rechecked after loading and after a
  purchase. `offerTerms(for:)` returns nil when there is no offer or the account is not eligible,
  so a paywall never promises a trial StoreKit would not give. My Manuals, Field Assist and Medical
  Compliance show the line next to the price. The general "eligible subscribers" note stays.
- `SubscriptionOfferTermsTests` pins the wording.
- **Owed:** catalog sync for the new strings (on their own commit, as usual), and checking the line
  on a device in sandbox (P4).

## P1 — report a reply (headless app work, then site and notes)

- A **Report this reply** action on an assistant reply's context menu (`MessageBubble`). It opens
  the existing support report composer, scoped to that one turn: the question, the reply, the model
  and provider, and the build identity. It does not include the rest of the conversation unless the
  wearer adds it. The wearer reviews the report before sending, as with every support report.
- A pure `ReportedReplyScope` decides what goes in. A headless test proves that the report carries
  the turn and nothing else by default, and that a private conversation (Plan LU) still masks what
  it masks.
- `support.html`: a "Reporting an AI reply" section that gives the in-app route and the email, and
  says reports are read and acted on. This is the published complaint route that 1.2 asks for.
- Review notes: one line each on how to report a reply, on provider-side moderation (each provider's
  own filters apply), on the `ts.net` exception (Tailscale's WireGuard tunnel, used only for the
  wearer's own servers), and on skill packs and MCP not being executable app code. The notes are at
  3,767 of 4,000 bytes, so make room by trimming the Field Assist paragraph.
- **Not in scope:** blocking users or removing other people's content. There is no social feature.

### As built (P1, 2026-11-19)

Decision 4 taken as recommended: the report goes by email, through the existing support report
composer.

- **`ReportedReplyScope`** (pure, `Services/Diagnostics/`). Given a thread's messages and the
  reported message id, `turn(in:reportedId:isPrivate:)` returns the turn: the nearest user message
  before the reply (the question) and every assistant message from it up to and including the
  reported one. Pinned boundaries: a tool round's interim line belongs with the reply; anything the
  assistant said **after** the reported reply does not; the first reply of a thread is a turn with no
  question; system messages are never part of a turn. An unknown id, the wearer's own message, an
  app instruction or an empty reply returns nil. `traces(_:threadId:for:)` keeps the turn records
  filed against the thread after the message before the turn and no later than the reply;
  `answeredBy` names the provider and model from the newest of them ("not recorded on this phone"
  when turn records have aged out or were off).
- **A new export scope, not a parallel path.** `JobTranscriptExport.Scope.reply(threadId:messageId:)`
  runs through the same `JobTranscriptExporter.document` as every support report, so the masking
  pass (`DiagnosticsRedactor`, configured secrets, `redactionHits` on the sheet), the phone section
  and the build identity (`AppBuildIdentity`) apply unchanged. The file's own preamble says what is
  not in it; the heading is "Reported reply" with an "Answered by:" line, never the thread's title
  (it is made from the conversation's first words). The app's events and debug lines are cut to a
  minute either side of the turn, narrower than a conversation's five.
- **`SupportReportRequest.reportedReply`** opens with the troubleshooting layer, the reason line
  "Reporting the AI reply from 14:32. Add what was wrong with it before you send.", and
  `widerThreadId`: the sheet's "What to send" switch offers **This reply** (the default) or **The
  whole conversation**, the existing conversation scope. The day is not offered. The wearer reads
  the whole file before Mail or the share sheet sends it, as with every support report.
- **Call sites.** `MessageBubble` takes `onReport` beside `onEdit`/`onRegenerate`; the bubble shows
  **Report this reply** in its context menu (and as a VoiceOver action) for an assistant message
  only, whatever is passed. The Chat tab's thread, the Voice tab's conversation
  (`ConversationThreadMessages`) and a finished job's read-only transcript pass it through
  `AppState.replyReportRequest(threadId:message:)` and present the sheet from their own view, so it
  comes up over a conversation that is itself in a sheet.
- **Private conversations (Plan LU): the action is absent.** LU's row for the support report is
  `.skip`, because there is no thread to export, so the safe choice is no action rather than a
  thinner report. `offersReport` consults `PrivateConversationPolicy.rule(for: .supportReport)`;
  `replyReportRequest` passes the controller's and the gate's state, so no reply is offered for
  report while a private conversation is open; the private page's bubbles are given no `onReport`,
  and their messages exist in no stored thread, so a report asked for by id finds nothing.
- **Tests.** `ReportedReplyScopeTests`: the report carries the turn and nothing else (no other line,
  no other turn's model, no system prompt, no thread title) and keeps the build identity; masking
  still applies; the first reply; the tool-round boundary; record selection; `answeredBy`; unknown
  ids; the wearer's own message; the request's defaults; the private behaviour; and a scrape that
  every `onReport` comes through `replyReportRequest` and the private page passes none.
  `PrivateConversationSinkGuardTests` gains the two consult sites.
- **Site and notes.** `support.html` § "Reporting an AI reply" gives the in-app route, the Settings ›
  Advanced & Support route and the email, and says reports are read and acted on. The review notes
  gain a "Reporting and connections" block (report route, provider-side filters, the `ts.net`
  exception, packs and MCP not being app code) with the Field Assist paragraph trimmed to fit
  (3,995 of 4,000 bytes); the detailed draft carries the fuller versions; the submission checklist
  gains "file a report from a reply".
- **Owed:** catalog sync for the new strings (on its own commit, as usual), and filing a report from
  a reply on a device (P4).

## P2 — store metadata and declarations (owner, App Store Connect)

- **Keywords:** replace `HomeKit` and `CarPlay` with generic terms ("smart home", "car"). The
  description can keep saying the app works with them.
- **Copyright and seller:** the copyright line is "2026 SKUNKWORKS NZ LIMITED", the company's legal
  name. Once Apple completes the conversion (decision 1), the company is the seller and the line
  matches it; check the seller name App Store Connect shows before the first submission.
- **EU DSA trader status:** file it for the company once the conversion is complete, with the
  company's address and contact details. Filing it while the membership is still an Individual one
  would publish a personal address and phone number on EU storefronts.
- **Shared Location and Dating/Relationships declarations**, due 12 Jan 2027. The recommended
  answer to both is "no": the app never shares a wearer's location with another user. A job sent to
  an expert carries a site address, but the wearer sends it through Messages, Mail or the share
  sheet.
- **Age-rating questionnaire:** answer it for an AI chatbot with web search, plus the first-aid,
  triage and medication tools. Record the answers in `submission-checklist.md`.
- **Social media capability declaration:** "no".

## P3 — evidence for third-party sign-in (owner)

- **Claude account sign-in: removed from every build, 2026-12-21.** The evidence is negative.
  Anthropic's [Claude Code legal page](https://code.claude.com/docs/en/legal-and-compliance) says
  other developers may not offer a Claude.ai sign-in in their apps, or send requests on a Free, Pro
  or Max plan's credentials. The app also used Claude Code's own client id, so its sign-in page told
  people to paste the code into Claude Code. `ClaudeOAuth`, `ClaudeOAuthService` and the bearer route
  are gone, and Claude takes an API key only. `RetiredClaudeSignInCleanup` deletes the stored tokens
  at the first launch, and a Claude model with no key then says the sign-in is gone and asks for a
  key. A pasted subscription token is refused where keys are typed. One saved in the key field
  before the removal, which used to be sent as a sign-in, is never sent: the turn ends saying to
  create a key, and the model's settings show the same notice. `RetiredClaudeSignInCleanupTests`
  fails if the client id, the sign-in pages or the token's beta header come back.
- **ChatGPT account sign-in: allowed by OpenAI, but not the way the app does it (terms read
  2026-12-29).** `ChatGPTOAuth` signs in with Codex's client id. OpenAI's
  [app-server page](https://learn.chatgpt.com/docs/app-server) says that sign-in was never permitted
  for commercial or hosted services; only local or open-source apps already built on it may carry on.
  The permitted route is [Sign in with ChatGPT](https://developers.openai.com/siwc/request-client-id)
  with a client id of our own. For commercial apps it is open to selected partners, through an
  interest form. Its [terms](https://openai.com/policies/sign-in-with-chatgpt-terms) also want people
  to be able to use their ChatGPT plan without paying us for it, which has to be read against our
  paid tiers.
- **xAI account sign-in: no permission found, and no refusal (2026-12-29).** `XAIOAuth` uses the
  public client id of xAI's own command-line tool. xAI invites subscribers to use their plan in
  several named third-party tools and keeps its own sign-in registration for selected partners. Its
  terms were not found to say anything about another app using that client id. xAI's pages refuse
  automated reading, so a person should read them before anything rests on this.
- **Owner's decision, 2026-12-29: ChatGPT sign-in stays on personal phones, and not on a phone a company
  manages.** It is offered openly, as before, with OpenAI's position above known; the owner accepts that
  OpenAI may object or switch it off, and it comes out if they do (`ChatGPTOAuth.isOffered` is the one
  switch). While a company profile is in force, no screen offers the sign-in and no turn uses one; a
  sign-in made before is kept, unused, until the company leaves the phone.
- **Companies reach ChatGPT with an OpenAI API key.** Pin an OpenAI model and seal the key to every phone,
  or let people choose: `openai` joins `aiChoices` and asks for the key. `chatgpt` in `aiChoices` is
  retired: older profiles that name it still verify, and phones do not show it. Grok's sign-in is unchanged.
- **Next, owner:** send OpenAI's interest form for a client id of our own, and ask xAI in writing.
- Google sign-in connects a service; it is not an app account, so the Sign in with Apple rule does
  not apply. Check that signing out of Google deletes its tokens from the Keychain.

## P4 — device pass

On the exact archive to be submitted, with a sandbox account:
- Check the trial line on each paywall for an account that is eligible, then confirm it disappears
  once the offer has been used.
- File a report from a reply.
- Watch for any ITMS-91053 email after the upload.

## Decisions

1. **Seller entity.** Stay an Individual (the copyright names the account holder, and the trader
   address is a personal one) or move to an Organisation account for SKUNKWORKS NZ LIMITED before
   launch. *Recommendation:* decide before the first public release; an Organisation account needs
   a D-U-N-S number and takes weeks. **Taken 2026-11-25: move to an Organization.** The owner asked
   Apple to convert the existing Individual membership to an Organization membership for SKUNKWORKS
   NZ LIMITED, using the company's D-U-N-S record; Apple's lookup confirmed that legal name. Until
   Apple completes the conversion the seller is still the Individual account; afterwards it is the
   company. The repository's copy already uses the legal name.
2. **Replacement keywords.** *Recommendation:* "smart home,car".
3. **Shared Location answer.** *Recommendation:* no.
4. **Report destination.** The email in `support.html`, or a form on avenkin.com.
   *Recommendation:* email, through the existing report composer. **Taken as recommended
   2026-11-19 (P1).**
5. **Claude subscription OAuth in the store build.** Keep it with written evidence, or compile it
   out. *Recommendation:* compile it out of the store build unless the evidence is in hand.
   **Taken 2026-12-21: removed from every build**, because the published terms rule it out (P3).
6. **Trial wording when eligibility is unknown** (StoreKit has not answered yet). *Recommendation:*
   show nothing, as built, rather than "may include a free trial".

## Non-goals

- Treating a third-party checklist as Apple's word. Where they differ, Apple's guidelines win.
- Re-running the items `submission-checklist.md` already owns.
