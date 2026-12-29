# Avenkin Desk

Receives pictures the Avenkin app sends to this computer over your own network, and lets a coding
agent you already use (Codex, Claude Code, or anything else that runs MCP tools) look at them. It also
passes questions from the phone to a Claude Code or Codex session you have open, and its answers back.
macOS, Windows and Linux. Plan [IC](../../docs/plans/IC-desk-coding-agent-bridge.md).

## Install

Downloads for Mac, Windows and Linux are at <https://avenkin.com/desk/>. To build it yourself:

## Build

Go 1.25 or later:

```bash
go build -o avenkin-desk .
```

For Windows, from any computer:

```bash
GOOS=windows GOARCH=amd64 go build -o avenkin-desk.exe .
```

## Package a release

On a Mac with the Developer ID certificate:

```bash
NOTARY_PROFILE=avenkin Scripts/package-avenkin-desk.sh 0.6.0
```

It makes the Mac disk image (signed, and checked by Apple when `NOTARY_PROFILE` names a profile), the
Windows zips, the Linux archives and `SHA256SUMS`, and publishes nothing. The website's page links to a
GitHub release called `desk-v<version>`, so publish that before the page that names it. It stops when this
computer's Go isn't the version CI tests with; `ALLOW_OTHER_GO=1` builds anyway.

## The icon

On a Mac (the app) and on Windows (`Avenkin Desk.exe`), opening it shows an icon in the menu bar or the
system tray, with a menu: whether your phone is connected or when it last was, each agent session that is open (click one to see its folder in Finder or
Explorer), Connect a Phone (the code to scan), Paired Phones (each one, when it was last here, and a way to
remove it), Connect an Agent, Show Pictures, Delete Pictures, the version and Quit. Connect an Agent runs the agent's own `mcp add` command. ChatGPT's
desktop app carries Codex inside it and shares its list of tools, so one item adds both. On Linux, and for
`avenkin-desk` typed at a prompt anywhere, it runs in the terminal.

## Use

1. Run `avenkin-desk` and leave it open. The first time, it shows a code.
2. In Avenkin, turn on Agent Mode and "Connect your own agents", then open Settings, Agentic
   Features, Your computer, and scan the code. It works once, for ten minutes. `avenkin-desk pair` shows a
   new one, for another phone or a tablet too.
3. Run `avenkin-desk agents` and run the line it prints for your agent, once.
4. Say "send this to my computer" to Avenkin, then ask the agent about the picture from your glasses.

## Phones

Each phone or tablet that scans a code gets a key of its own, and up to ten can be paired. `avenkin-desk phones`
lists them, and `avenkin-desk phones remove 2` removes the second. `avenkin-desk phones remove all` removes every
one, and `avenkin-desk pair --new` does that and shows a new code. The menu has the same under Paired Phones. A
phone that is removed is shut out at once.

A phone paired before 0.6.0 keeps working with its old code until the first phone pairs with a new one.

## Ask Claude Code from the phone

With `avenkin-desk` running, open Claude Code in your project's folder with:

```bash
avenkin-desk claude
```

Anything after `claude` goes to Claude Code. The phone can then ask that session a question, hear the
answer, and approve or deny what it asks to do while it works on it. The session's name is its folder's;
with several open, say which.

- It uses Claude Code's [channels](https://code.claude.com/docs/en/channels-reference), a research
  preview. Claude Code warns about development channels at each start, and only you can accept that. It
  may add "no MCP server configured with that name" for a session that is linked: Check the connection,
  in the app under Your computer, tells you which it is. A
  Team or Enterprise organisation has to turn channels on. They don't work through Bedrock, Google
  Cloud or Microsoft Foundry.
- It is set up for that session only; nothing is saved in Claude Code's settings. Three tools are allowed
  ahead: the one that sends your answer, the one that shows a picture you sent, and the one that asks you
  something.
- A prompt can be answered on the phone or in the terminal; the first answer counts. The phone's approval
  covers that one call.
- A question can lead the session to change things, under the permissions you set there.
- Cancelling denies a waiting prompt and tells Claude to stop. It can't interrupt a tool already running.

## Ask Codex from the phone

The same, with:

```bash
avenkin-desk codex
```

Anything after `codex` goes to Codex. Without a `codex` command, it uses the one inside ChatGPT's desktop
app. It can't join a session in ChatGPT's own window.

- It runs `codex app-server` for that session, opens Codex's usual screen on it with `codex --remote`, and
  joins the same server. Closing Codex stops the server. Nothing is saved in Codex's settings.
- The question appears in the conversation on the screen. If Codex is working, it is added to that work;
  cancelling then leaves the work going. Otherwise cancelling stops Codex.
- A prompt can be answered on the phone or in the terminal; the first answer counts. The phone's approval
  covers that one request.
- Some things Codex asks can't be answered from the phone. It says so, and they wait on the screen.
- `go test` tries this with Codex itself and a stand-in for the AI when `AVENKIN_TEST_CODEX` names Codex's
  program. It needs no account.

## Let an agent ask you

An agent with these tools can ask you something partway through its work, with `ask_user`. The phone
fetches the question, and your answer is the tool's result, so the agent carries on in the same
conversation. The tool is there however the agent was opened.

- The agent has to choose to ask. Telling it "ask me through Avenkin if you need anything" helps.
- Codex stops a tool after a minute. So without an answer the tool says "not yet" after 45 seconds, and
  the agent calls it again to keep waiting for the same question. In Claude Code, which allows half an
  hour, one call waits ten minutes.
- A question nobody is waiting for any more is dropped after two minutes, and at once when the agent is
  stopped. An answer is kept for ten minutes.
- A question is at most 400 characters, and five can wait. They are kept in memory only and never printed.
- `AVENKIN_TEST_SLOW=1` makes `go test` wait out Codex's own limit too.

## Use a conversation in a desktop app

A phone's question goes into a terminal session by itself. A conversation in a desktop app has no such way in,
so it has to be waiting. Tell it "wait for my phone and call this tea plan". It calls `wait_for_phone`, and then
"ask the tea plan on my computer to add a green tea" reaches it.

- Only conversations that are waiting, or working on a question, can be asked. They show in the menu.
- It is busy while it waits. Press stop in the app to end it.
- Claude Code, in its desktop app too, is asked again every 25 minutes and stops after 12 hours with no
  question. Other apps give a tool about a minute, so they return every 45 seconds and stop after 30 minutes.
- A permission the app asks for is answered on the computer, not the phone.

## Continue a past Claude Code conversation

Say "in my tea conversation on my computer, add a green one". Avenkin Desk looks through the titles of the
conversations Claude Code saved here in the last 90 days, from a terminal or its desktop app, and for one with no
title, what you last asked in it. It runs Claude Code on the one that fits, without a window, in the folder it
last worked in, and the answer goes to the phone and into that conversation. If several fit, the phone asks which.

- One that is open here and takes the phone's questions is asked where it is, whatever name it goes by in the menu.
- Any other that is open is left alone, because messages can be lost when two programs write to one conversation.
  Going to another conversation doesn't close it: type `/exit` in its terminal, or quit the desktop app.
  Don't open it while a question from the phone is being worked on.
- Claude Code asks for permission as usual, on the phone only, whatever mode you use yourself. Rules you made
  that always allow something still do. A prompt nobody answers in ten minutes is a no.
- It uses the account Claude Code is signed in to here, as typing the question would.
- Chats on claude.ai, and conversations a script began, aren't found. Codex conversations aren't either.
- To turn it off: Connect an Agent, then Let Your Phone Continue Past Claude Conversations. On Linux,
  `touch "$HOME/.config/Avenkin Desk/no-past-conversations"`.
- `AVENKIN_TEST_CLAUDE` set to Claude Code's program makes `go test` use it, with a stand-in for the AI.

## Check-ins

Ask for something that takes a while with "and check in every 30 minutes" (5 minutes to 4 hours). The agent
notes how it is going as it works, with the `progress` tool in Claude Code and in its own words in Codex.
When a check-in is due the phone gets the newest note as a message, such as "OpenGlasses, after 30 minutes:
Two of the three tests are fixed."

- This computer keeps the time. A phone that was out of reach gets one check-in, not all it missed, and then
  the answer, which is kept for a day.
- An agent that has said nothing is asked. After a minute and a half without a word, the check-in says there
  is no news. Claude Code sees that request only between its own steps, so it is told at the start as well.
- A question with check-ins is given up on after three hours without a word from the agent, not one. A
  prompt waiting for approval doesn't expire.

## Leave a message for the phone

With `avenkin-desk` running:

```bash
avenkin-desk tell "The build finished"
```

With no words it reads a pipe, so a script can send its last line. A message is at most 300 characters.
The phone keeps a request open while Avenkin is open or listening, and it is answered as soon as there is
something for it. This computer can't call the phone, so nothing arrives before that. The program holds 20 of them for a day, in
memory only: past 20 the oldest goes, and closing the program loses them. The command's answer says when
the phone last asked.

## What it does and doesn't do

- Listens only on private addresses (home network, Tailscale) and answers only those.
- HTTPS with its own certificate; the phone trusts that one certificate, from the code.
- The code works once, for ten minutes. The phone swaps it for its own key. This computer keeps only a hash of
  each, so neither the code nor a key can be read from its files.
- It says when a phone pairs. Whoever has a paired phone can send pictures here and give work to Claude Code and
  Codex, past conversations included, so remove one that is lost or isn't yours.
- Keeps the last 20 pictures, for a day, in a folder only your account can read. `avenkin-desk clear`
  deletes them.
- The agent gets two tools that read pictures and one that asks you a question. It can answer a question
  the phone asked. An agent you let run commands could run `avenkin-desk tell`, like any other program here.
- Questions and answers are kept in memory only, for an hour, and never printed. The agent keeps its
  own record of the session.
- The phone can start an agent in one way: Claude Code, on a past conversation asked for by name. This program
  sends nothing anywhere itself. An agent that looks at a picture passes it to
  its own service.
