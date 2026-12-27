# Avenkin Desk

Receives pictures the Avenkin app sends to this computer over your own network, and lets a coding
agent you already use (Codex, Claude Code, or anything else that runs MCP tools) look at them.
macOS, Windows and Linux. Plan [IC](../../docs/plans/IC-desk-coding-agent-bridge.md).

## Build

Go 1.25 or later:

```bash
go build -o avenkin-desk .
```

For Windows, from any computer:

```bash
GOOS=windows GOARCH=amd64 go build -o avenkin-desk.exe .
```

## Use

1. Run `avenkin-desk` and leave it open. The first time, it shows a code.
2. In Avenkin, turn on Agent Mode and "Connect your own agents", then open Settings, Agentic
   Features, Your computer, and scan the code. `avenkin-desk pair` shows it again.
3. Run `avenkin-desk agents` and run the line it prints for your agent, once.
4. Say "send this to my computer" to Avenkin, then ask the agent about the picture from your glasses.

## What it does and doesn't do

- Listens only on private addresses (home network, Tailscale) and answers only those.
- HTTPS with its own certificate; the phone trusts that one certificate, from the code.
- Keeps the last 20 pictures, for a day, in a folder only your account can read. `avenkin-desk clear`
  deletes them.
- The agent gets two tools that read pictures. It can't reach the phone or the glasses.
- Starts no agent and sends nothing anywhere itself. An agent that looks at a picture passes it to
  its own service.
