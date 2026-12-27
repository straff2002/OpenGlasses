// avenkin-desk receives pictures the Avenkin app sends to this computer, and lets a coding agent
// the person already uses look at them.
package main

import (
	"context"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"

	"rsc.io/qr"
)

// Set by the release build.
var programVersion = "dev"

const usage = `avenkin-desk receives pictures from the Avenkin app on your phone.

  avenkin-desk              receive pictures (leave it running)
  avenkin-desk pair         show the code to scan in Avenkin
  avenkin-desk pair --new   make a new code; a phone paired before stops working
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
	command := "run"
	if len(args) > 0 && !strings.HasPrefix(args[0], "-") {
		command, args = args[0], args[1:]
	}
	flags := flag.NewFlagSet("avenkin-desk", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	port := flags.Int("port", 0, "")
	fresh := flags.Bool("new", false, "")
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
		if *fresh {
			if _, err := store.NewToken(); err != nil {
				return err
			}
		}
		return showCode(store, *port, out)
	case "mcp":
		return serveMCP(store, in, out)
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
	_, statErr := os.Stat(store.path("token"))
	if _, err := store.Token(); err != nil {
		return err
	}
	if os.IsNotExist(statErr) {
		if err := showCode(store, port, out); err != nil {
			return err
		}
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	r := &receiver{store: store, name: computerName(), token: store.Token, received: func(p Picture) {
		fmt.Fprintf(out, "%s  A picture arrived.\n", p.Received.Local().Format("15:04:05"))
	}}
	return r.serve(ctx, cert, port, ownAddresses, func(hosts []string) {
		if len(hosts) == 0 {
			fmt.Fprintln(out, "No home network or Tailscale address yet. Waiting for one.")
			return
		}
		fmt.Fprintf(out, "Ready for pictures at %s. Leave this open; press Ctrl-C to stop.\n", strings.Join(hosts, " and "))
	})
}

func showCode(store *Store, port int, out io.Writer) error {
	cert, err := store.Certificate()
	if err != nil {
		return err
	}
	token, err := store.Token()
	if err != nil {
		return err
	}
	var hosts []string
	for _, a := range ownAddresses() {
		hosts = append(hosts, net.JoinHostPort(a.String(), strconv.Itoa(port)))
	}
	if len(hosts) == 0 {
		return fmt.Errorf("this computer has no home network or Tailscale address for a phone to reach")
	}
	code := pairingCode(computerName(), hosts, fingerprint(cert), token)
	drawing, err := drawCode(code)
	if err != nil {
		return err
	}
	fmt.Fprintf(out, "%s\nIn Avenkin, open Settings, Agentic Features, Your computer, and scan this.\n"+
		"Or paste this into the same screen:\n%s\n"+
		"Anyone with this code can send pictures to this computer, so don't share it.\n\n", drawing, code)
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
	fmt.Fprintf(out, `Run the line for the agent you use, once. It adds a tool that can look at the
pictures you sent, and nothing else.

  Codex:        codex mcp add avenkin-desk -- "%[1]s" mcp
  Claude Code:  claude mcp add --scope user avenkin-desk -- "%[1]s" mcp

Then send a picture from Avenkin and ask the agent about it, for example
"look at the picture from my glasses and tell me what this error means".
The picture then goes to that agent's own service, like anything else you give it.
`, path)
	return nil
}
