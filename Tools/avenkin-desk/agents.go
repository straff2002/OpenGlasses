package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// Adding this program's tool to an agent for the person, by running the agent's own command for it.

type agent struct {
	name, program string
	places        []string // where its program is when it isn't on the path an opened app is given
	forget, add   []string // arguments; this program and "mcp" follow add
	then          string
}

var errNotFound = errors.New("not found")

func claudeCode(home string) agent {
	return agent{name: "Claude Code", program: "claude",
		places: []string{filepath.Join(home, ".local", "bin", "claude"), filepath.Join(home, ".local", "bin", "claude.exe"),
			"/opt/homebrew/bin/claude", "/usr/local/bin/claude"},
		forget: []string{"mcp", "remove", "--scope", "user", "avenkin-desk"}, // it refuses to add one twice
		add:    []string{"mcp", "add", "--scope", "user", "avenkin-desk", "--"},
		then:   "Start a new Claude Code session, send a picture from Avenkin, and ask about the picture from your glasses."}
}

// ChatGPT's desktop app carries Codex inside it, and the two share one list of tools.
func chatGPTAndCodex() agent {
	return agent{name: "ChatGPT and Codex", program: "codex",
		places: []string{"/opt/homebrew/bin/codex", "/usr/local/bin/codex",
			"/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"},
		add:  []string{"mcp", "add", "avenkin-desk", "--"},
		then: "Restart ChatGPT or Codex, send a picture from Avenkin, and ask about the picture from your glasses."}
}

func (a agent) find() (string, error) {
	if path, err := exec.LookPath(a.program); err == nil {
		return path, nil
	}
	for _, path := range a.places {
		if info, err := os.Stat(path); err == nil && !info.IsDir() {
			return path, nil
		}
	}
	return "", errNotFound
}

// connect adds this program's tool, replacing one added before from another place.
func (a agent) connect(program string) error {
	path, err := a.find()
	if err != nil {
		return err
	}
	run := func(arguments []string) error {
		ctx, stop := context.WithTimeout(context.Background(), 30*time.Second)
		defer stop()
		c := exec.CommandContext(ctx, path, arguments...)
		withoutWindow(c)
		said, err := c.CombinedOutput()
		if err != nil {
			if words := strings.TrimSpace(string(said)); words != "" {
				return errors.New(words)
			}
		}
		return err
	}
	if a.forget != nil {
		_ = run(a.forget) // there may be none
	}
	return run(append(append([]string{}, a.add...), program, "mcp"))
}
