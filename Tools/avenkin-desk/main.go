// avenkin-desk receives pictures the Avenkin app sends to this computer, lets a coding agent the
// person already uses look at them, passes the phone's questions to an open Claude Code or Codex session, and
// holds short messages for the phone.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"runtime"
	"strings"
	"syscall"
	"time"

	"rsc.io/qr"
)

// Set by the release build.
var programVersion = "dev"

const usage = `avenkin-desk receives pictures and questions from the Avenkin app on your phone.

  avenkin-desk              receive from the phone (leave it running)
  avenkin-desk claude       open Claude Code here, so the phone can ask it questions;
                            anything after "claude" goes to Claude Code
  avenkin-desk codex        the same with Codex
  avenkin-desk tell "..."   leave a short message for the phone to say; also reads a pipe
  avenkin-desk pair         show a code to scan in Avenkin; it works once, for ten minutes
  avenkin-desk pair --new   the same, after removing every phone paired before
  avenkin-desk phones       list the paired phones
  avenkin-desk phones remove 2     remove one, by its number in that list
  avenkin-desk phones remove all   remove every one
  avenkin-desk agents       how to let Codex or Claude Code see the pictures
  avenkin-desk clear        delete the pictures received
  avenkin-desk version

Options for receiving and pairing: --port N (8791 unless you change it)
`

func main() {
	if err := run(os.Args[1:], os.Stdin, os.Stdout); err != nil {
		fmt.Fprintln(os.Stderr, "avenkin-desk:", err)
		os.Exit(1)
	}
}

func run(args []string, in io.Reader, out io.Writer) error {
	if path, err := os.Executable(); err == nil && wantsIcon(path, args, in) {
		store, err := openStore(os.Getenv("AVENKIN_DESK_DIR"))
		if err != nil {
			return err
		}
		return showIcon(store, store.Port(), path)
	}
	command := "run"
	if len(args) > 0 && !strings.HasPrefix(args[0], "-") {
		command, args = args[0], args[1:]
	}
	if command == "claude" {
		store, err := openStore(os.Getenv("AVENKIN_DESK_DIR"))
		if err != nil {
			return err
		}
		return openClaude(store, args, out)
	}
	if command == "codex" {
		store, err := openStore(os.Getenv("AVENKIN_DESK_DIR"))
		if err != nil {
			return err
		}
		return openCodex(store, args, out)
	}
	if command == "tell" && !(len(args) == 1 && (args[0] == "-h" || args[0] == "--help")) {
		store, err := openStore(os.Getenv("AVENKIN_DESK_DIR"))
		if err != nil {
			return err
		}
		return tell(store, args, in, out)
	}
	if command == "phones" && !(len(args) == 1 && (args[0] == "-h" || args[0] == "--help")) {
		store, err := openStore(os.Getenv("AVENKIN_DESK_DIR"))
		if err != nil {
			return err
		}
		if err := readyForCommand(store, out); err != nil {
			return err
		}
		return phonesCommand(store, args, out)
	}
	flags := flag.NewFlagSet("avenkin-desk", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	port := flags.Int("port", 0, "")
	fresh := flags.Bool("new", false, "")
	folder := flags.String("folder", "", "")
	small := flags.Bool("small", false, "")
	past := flags.String("past", "", "")
	if err := flags.Parse(args); err != nil || flags.NArg() > 0 || *port < 0 || *port > 65535 {
		fmt.Fprint(out, usage)
		if err == flag.ErrHelp {
			return nil
		}
		return fmt.Errorf("that command wasn't understood")
	}
	store, err := openStore(os.Getenv("AVENKIN_DESK_DIR"))
	if err != nil {
		return err
	}
	// The code names the port, so one chosen for the receiver is kept for `pair` as well.
	if *port == 0 {
		*port = store.Port()
	} else if command == "run" || command == "pair" {
		if err := store.SetPort(*port); err != nil {
			return err
		}
	}
	switch command {
	case "run":
		return receive(store, *port, out)
	case "pair":
		said := out
		if *fresh {
			said = io.Discard // its words are about a phone that is about to be removed
		}
		if err := readyForCommand(store, said); err != nil {
			return err
		}
		if *fresh {
			// The code goes first, or a phone could still pair with it after the others are gone.
			if err := errors.Join(store.forgetCode(), store.removeAllPhones()); err != nil {
				return err
			}
			fmt.Fprintln(out, "Every phone paired before is removed.")
		}
		return showCode(store, *port, out)
	case "mcp":
		return serveMCP(store, *small, *past, in, out)
	case "channel":
		return serveChannel(store, *folder, in, out)
	case "agents":
		return showAgents(out)
	case "clear":
		if err := store.Clear(); err != nil {
			return err
		}
		fmt.Fprintln(out, "The pictures are deleted.")
		return nil
	case "version":
		fmt.Fprintln(out, programVersion)
		return nil
	case "help":
		fmt.Fprint(out, usage)
		return nil
	default:
		fmt.Fprint(out, usage)
		return fmt.Errorf("there is no command called %q", command)
	}
}

func computerName() string {
	name, err := os.Hostname()
	if err != nil || name == "" {
		return "Computer"
	}
	return spokenName(name)
}

// spokenName drops the network's part of a host name ("Air.localdomain"): the person says this name
// aloud to send a picture here.
func spokenName(host string) string {
	name, _, _ := strings.Cut(host, ".")
	if name == "" {
		return "Computer"
	}
	return name
}

func receive(store *Store, port int, out io.Writer) error {
	cert, err := store.Certificate()
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	r, done, err := newReceiver(store)
	if err != nil {
		return err
	}
	defer done()
	if r.upgraded {
		fmt.Fprintln(out, upgradeInTerminal)
	}
	if r.firstRun {
		if err := welcome(store, port, out); err != nil {
			return err
		}
	}
	r.received = func(p Picture) {
		fmt.Fprintf(out, "%s  A picture arrived.\n", p.Received.Local().Format("15:04:05"))
	}
	r.paired = func(name string) {
		fmt.Fprintf(out, "%s  %s can now reach this computer. If that wasn't you, run avenkin-desk phones to remove it.\n",
			time.Now().Format("15:04:05"), aPhone(name))
	}
	return r.serve(ctx, cert, port, ownAddresses, func(hosts []string) {
		if len(hosts) == 0 {
			fmt.Fprintln(out, "No home network or Tailscale address yet. Waiting for one.")
			return
		}
		fmt.Fprintf(out, "Ready at %s. Leave this open; press Ctrl-C to stop.\n", strings.Join(hosts, " and "))
	})
}

// welcome is what the first run prints: how to add an agent, then the code, which stays in view.
func welcome(store *Store, port int, out io.Writer) error {
	if err := showAgents(out); err != nil {
		return err
	}
	fmt.Fprintln(out)
	return showCode(store, port, out)
}

// newReceiver is ready to serve the phone and any Claude Code session. Call done when finished with it.
func newReceiver(store *Store) (r *receiver, done func(), err error) {
	link, err := store.openLink()
	if err != nil {
		return nil, nil, err
	}
	// After the link, so that a copy that is already running keeps its phones as they are.
	firstRun, upgraded, err := store.readyPhones()
	if err != nil {
		link.Close()
		return nil, nil, err
	}
	hub := newHub(time.Now)
	go hub.serveLink(link)
	past := newPastConversations()
	return &receiver{store: store, hub: hub, past: past, name: computerName(), firstRun: firstRun, upgraded: upgraded},
		func() { past.stopAll(); link.Close() }, nil
}

// readyForCommand is what a command about phones does first.
func readyForCommand(store *Store, out io.Writer) error {
	_, upgraded, err := store.readyPhones()
	if upgraded {
		fmt.Fprintln(out, upgradeInTerminal)
	}
	return err
}

func showCode(store *Store, port int, out io.Writer) error {
	code, err := makeCode(store, port)
	if err != nil {
		return err
	}
	drawing, err := drawCode(code.text)
	if err != nil {
		return err
	}
	fmt.Fprintf(out, "%s\nIn Avenkin, open Settings, Agentic Features, Your computer, and scan this.\n"+
		"Or paste this into the same screen:\n%s\n"+
		"This code works once, in the next ten minutes. Whoever scans it can send pictures to this\n"+
		"computer and give work to Claude Code and Codex here, past conversations included.\n\n", drawing, code.text)
	return nil
}

// drawCode prints two rows of the code per line of text, dark on light whatever the terminal's
// colours are, with the clear border a scanner needs.
func drawCode(code string) (string, error) {
	c, err := qr.Encode(code, qr.L)
	if err != nil {
		return "", err
	}
	const border = 3
	var b strings.Builder
	for y := -border; y < c.Size+border; y += 2 {
		b.WriteString("\x1b[30;107m")
		for x := -border; x < c.Size+border; x++ {
			switch top, bottom := c.Black(x, y), c.Black(x, y+1); {
			case top && bottom:
				b.WriteRune('█')
			case top:
				b.WriteRune('▀')
			case bottom:
				b.WriteRune('▄')
			default:
				b.WriteRune(' ')
			}
		}
		b.WriteString("\x1b[0m\n")
	}
	return b.String(), nil
}

func showAgents(out io.Writer) error {
	path, err := os.Executable()
	if err != nil {
		return err
	}
	codex, claude := agentLines(path)
	fmt.Fprintf(out, `Run the line for the agent you use, once. It adds a tool that can look at the
pictures you sent, and nothing else.

  Codex:        %[1]s
  Claude Code:  %[2]s

Then send a picture from Avenkin and ask the agent about it, for example
"look at the picture from my glasses and tell me what this error means".
The picture then goes to that agent's own service, like anything else you give it.

To ask questions from the phone, and approve what the agent asks to do, open it in your
project's folder with one of these:

  %[3]s claude
  %[3]s codex
`, codex, claude, typed(path, runtime.GOOS))
	return nil
}

// agentLines add this program's tool to an agent.
func agentLines(program string) (codex, claude string) {
	return `codex mcp add avenkin-desk -- "` + program + `" mcp`,
		`claude mcp add --scope user avenkin-desk -- "` + program + `" mcp`
}

// typed is a program's path as a person types it at a prompt. PowerShell prints a quoted path back
// instead of running it unless "&" comes first, so quotes are used only where a space needs them.
func typed(path, system string) string {
	switch {
	case !strings.Contains(path, " "):
		return path
	case system == "windows":
		return `& "` + path + `"`
	default:
		return `"` + path + `"`
	}
}
