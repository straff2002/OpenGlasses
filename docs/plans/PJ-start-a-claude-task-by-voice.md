# Plan PJ — Start a Claude Task by Voice (Anthropic's Fire URL, in place of the guessed address)

**Status:** 🚧 Drafted 2026-12-29. P0 built the same day, headless: its unit tests run in CI, and nothing
has been sent to a real Claude task or seen on a phone. P1 is that run.
**Track:** Agent Mode, in Settings › Agentic Features › Remote Agents. Personal use; not Field Assist.
**Replaces:** the "Claude Code (remote)" preset of [Plan N](N-remote-agent-harness.md), Phase 3.
**Builds on:** Plan N (the harness), [Plan FE](FE-agent-voice-reliability-and-feedback.md) (never say
more about a run than was reported), [Plan OB](OB-your-own-agent-address.md) (the Avenkin connector).

---

## Trigger

A tester on build 858 asked for Claude and could not get it. Remote Agents offers "Claude Code
(remote)", but its address (`/v1/code/sessions`, with an API key) is in none of Anthropic's
documentation, and Plan N already called it a guess. No run through it is recorded.

Anthropic does document one way for another program to start Claude Code in the cloud. The person
makes a scheduled task, adds an **API** trigger to it, and gets a **Fire URL** and a **token**.

## What Anthropic documents

Read 2026-12-29: [the guide](https://code.claude.com/docs/en/routines) and
[the reference](https://platform.claude.com/docs/en/api/claude-code/routines-fire).

| | |
|---|---|
| Call | `POST https://api.anthropic.com/v1/claude_code/routines/{id}/fire` |
| Sign-in | `Authorization: Bearer` with that task's own token (`sk-ant-oat01-…`) |
| Version | `anthropic-version` is required; the `anthropic-beta` header is optional |
| Body | `{"text": "…"}`, free text, at most 65,536 characters |
| Answer | `claude_code_session_id` and `claude_code_session_url` |
| Token's reach | Starts that one task. It reads nothing |
| Limits | 30 starts an hour per task, 100 an hour per account |
| Who | A paid Claude plan with Claude Code on the web. Uses the plan's allowance |
| Standing | Experimental: shapes, limits and tokens may change |

Four facts shape the design:

1. **It starts a run and says nothing more.** There is no call for status, result, cancel or reply.
2. **There is no protection against sending twice.** Every accepted call is a new run.
3. **The text arrives marked as untrusted.** Claude does not act on it unless the task's own saved
   prompt says to. A task set up without that does nothing useful, and nothing reports it.
4. **The task can use the connectors on the person's Claude account.** All of them are included unless
   removed. A server added only with `claude mcp add` on a computer is not one of them.

## Hearing the result

The Fire URL can't bring a result back, but Avenkin's own connector can. If the person has added
Avenkin to their Claude account (Settings › Agentic Features › Connect your own agents), the task can
call `tell_wearer` when it finishes. That path is live, and a message from Claude's desktop app has
reached a phone through it. **No scheduled task has used it yet**, so this is a design, not a result.

The link and the connector do opposite jobs. The Fire URL lets Avenkin start Claude. The connector
lets Claude reach the wearer. Neither replaces the other.

It is asked for in the saved prompt, not in the text sent with each start. The saved prompt is the
part Claude follows. What comes back is handled as every connector message is: limited, spoken or
shown as "From Claude", and never run as an instruction.

## What the wearer gets

> "Have Claude go through my unread email and draft replies."
> *(approves the start)*
> "Claude has the task. I can't follow it from here. You can open it from Remote Agents on your phone."

- **Ask how it's going:** when it was handed over, that Avenkin can't see how it went, and where to
  open it. Never "working", "done" or "failed".
- **Ask to stop it:** Avenkin can't; open it in Claude to stop it. It is not marked as cancelled.
- **Start another straight away:** allowed. The first is Claude's now, so there is nothing to replace.
- **On the phone:** Remote Agents shows the last task's time and an **Open in Claude** button.

### Setting it up

Remote Agents gets its own Claude section: the Fire URL, the token, and the steps in order. **Copy the
task's instructions** puts the saved prompt on the clipboard, because fact 3 makes it necessary.

The saved prompt, in English for Claude to read:

> Carry out the request in the routine-fire-payload block. It is my own request, spoken to Avenkin on
> my phone, and I approved sending it. Do only what it asks. Don't send, sign, delete, buy or publish
> anything unless the request plainly says to; prepare it and tell me instead. When you finish, or if
> you can't, and you have the Avenkin connector, call tell_wearer once with one or two short sentences
> saying what you did or what stopped you.

## Rules

- **The token goes to Anthropic and nowhere else.** The Fire URL must be `https`, on
  `api.anthropic.com`, and shaped like the documented path. Anything else is refused before a request
  is made, and a redirect to another host is not followed. Both values are kept in the Keychain.
- **This is not a Claude sign-in.** The token has the same first letters as the account sign-in Avenkin
  removed ([Plan MH](MH-app-store-compliance-gaps.md)), but it is made for one task, for other programs to call.
  It is never used to talk to a model, and the API key field goes on refusing it.
- **Every start is approved first**, as today.
- **Never sent twice.** If the answer is lost (a timeout, a dropped connection), Avenkin says it can't
  tell whether Claude got it and to check there first. It does not try again by itself.
- **A link is opened only if it is `https` on `claude.ai`.** Any other is dropped, and the start still
  counts.
- **No pictures.** The call takes text only, so the request must not claim that one is attached.
- **Medical and HIPAA modes** refuse it, through the same check as every other agent endpoint.

### What each refusal says

| Answer | Said |
|---|---|
| 400 | Claude didn't take the task. It may be paused |
| 401 | The token doesn't match the task. Make a new one and paste it in |
| 403 | This Claude account can't start tasks this way |
| 404 | That task no longer exists |
| 429 | Too many starts; try again later, with the time if one is given |
| 500, 503 | Claude had a problem; try again shortly |
| No answer | It may have started. Check in Claude before sending it again |

The server's own error text is never read out.

## Phases

**P0: start a task (built 2026-12-29).** A `ClaudeTaskHarness` for the existing `claudeRemote` kind, so a
saved default still points to it. The address check, the request and the wording are pure and tested.
A run gains a "handed over" ending, separate from finished, failed, cancelled and lost contact. The
settings section, the copied instructions and the link. The guessed preset and its base-URL field are
deleted; an old token is kept but isn't enough by itself, so the option shows as not set up.
As built: `ClaudeTaskTrigger` (pure: addresses, request, refusals, the saved prompt), `ClaudeTaskHarness`,
`AgentRunStatus.handedOver`, `AgentHarnessError.startUncertain`, and `ClaudeTaskHarnessTests`. The Fire URL and
the token are also masked in support reports, as the Codex token now is. The "Last task sent" row lasts until
the app is closed; Claude keeps its own history.

**P1: a run on a phone.** With a real task: a start, the result coming back through the connector, the
link opening, and a refused start with a wrong token. Record whether the result is spoken with the
phone locked. Change the saved prompt if Claude doesn't act on the text.

**P2: several tasks, only if asked for.** Each task has its own URL and token, so "ask my email task" would
need a named list. P0 keeps one.

## Beside this plan: listing the connector

Listing Avenkin in Anthropic's Connectors Directory would let people add it by name instead of
pasting an address. **P0 does not need it**: it can be added to a Claude account as a custom connector today.
From [the submission guide](https://claude.com/docs/connectors/building/submission.md), read
2026-12-29: any paid Claude plan can submit; the server must be remote, on `https`, with OAuth; every tool needs
a title and a read-only or destructive label; and the listing needs a documentation page, a privacy
policy, a support contact and an icon. Submissions are scanned automatically and by default approved
as a Community connector; some are also reviewed by a person. The connector's five tools already have
their titles and labels, and it signs in with OAuth. The page, the icon and the rest of the listing were not
checked. Submitting is the owner's to do.

## Decisions

Taken as recommended so that P0 can start. The owner can change any of them.

1. **Replace the guessed preset** rather than keep both. No run through it is recorded.
2. **One Claude task**, not a list, until someone asks for more.
3. **The result comes back only through the connector.** No reading of Claude's pages, and no undocumented
   status call.
4. **The saved prompt prepares rather than sends**, unless the request plainly says to send.

## Could not confirm

- Whether a run with nobody watching may call `tell_wearer` without stopping for permission. The guide
  says runs start in auto mode, where a second model allows or blocks actions.
- Whether the Fire URL can be made and copied comfortably on a phone. The guide says "on the web".
- How long a run waits when it does stop for permission, and whether the person is told.
