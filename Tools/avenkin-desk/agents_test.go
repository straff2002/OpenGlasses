package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestAnAgentIsAskedToAddThisProgram(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the stand-in agent is a shell script")
	}
	dir := t.TempDir()
	said, stand := filepath.Join(dir, "said"), filepath.Join(dir, "claude")
	// Forgetting fails, as it does the first time.
	script := "#!/bin/sh\nprintf '%s|' \"$@\" >> '" + said + "'\necho >> '" + said + "'\n[ \"$2\" = add ]\n"
	if err := os.WriteFile(stand, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", "/usr/bin:/bin")
	a := claudeCode("/nobody")
	a.places = []string{filepath.Join(dir, "missing"), stand}
	if err := a.connect(installed); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(said)
	want := "mcp|remove|--scope|user|avenkin-desk|\nmcp|add|--scope|user|avenkin-desk|--|" + installed + "|mcp|\n"
	if string(got) != want {
		t.Errorf("asked\n%s\nwant\n%s", got, want)
	}
	a.places = nil
	if err := a.connect(installed); !errors.Is(err, errNotFound) {
		t.Error(err)
	}
}

func TestClaudesDesktopAppKeepsItsOtherSettings(t *testing.T) {
	folder := t.TempDir()
	path := filepath.Join(folder, claudeDesktopFile)
	const before = `{"big":12345678901234567890,"mcpServers":{"other":{"command":"x","env":{"A":"<b>"}},"avenkin-desk":{"command":"old"}},"preferences":{"a":[1,2]}}`
	if err := os.WriteFile(path, []byte(before), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := addToClaudeDesktop(folder, installed); err != nil {
		t.Fatal(err)
	}
	after, _ := os.ReadFile(path)
	if !bytes.Contains(after, []byte("12345678901234567890")) {
		t.Error("a number was changed")
	}
	var got struct {
		Tools map[string]struct {
			Command string            `json:"command"`
			Args    []string          `json:"args"`
			Env     map[string]string `json:"env"`
		} `json:"mcpServers"`
		Preferences map[string][]int `json:"preferences"`
	}
	if err := json.Unmarshal(after, &got); err != nil {
		t.Fatal(err)
	}
	ours := got.Tools["avenkin-desk"]
	if ours.Command != installed || len(ours.Args) != 2 || ours.Args[0] != "mcp" || ours.Args[1] != "--small" ||
		got.Tools["other"].Env["A"] != "<b>" || len(got.Preferences["a"]) != 2 {
		t.Error(string(after))
	}
	if kept, _ := os.ReadFile(path + ".before-avenkin-desk"); string(kept) != before {
		t.Error("the copy isn't what was there")
	}

	for _, broken := range []string{`{"mcpServers":`, `{"mcpServers":[]}`, `[]`, `null`} {
		os.WriteFile(path, []byte(broken), 0o600)
		if addToClaudeDesktop(folder, installed) == nil {
			t.Errorf("%s was replaced", broken)
		}
		if now, _ := os.ReadFile(path); string(now) != broken {
			t.Errorf("%s became %s", broken, now)
		}
	}
	os.Remove(path)
	if err := addToClaudeDesktop(folder, installed); err != nil {
		t.Error("an app with no settings yet:", err)
	}
}

func TestClaudesDesktopAppIsFoundWhereWindowsPutsIt(t *testing.T) {
	settings, local := t.TempDir(), t.TempDir()
	if got := claudeDesktopFolder("windows", settings, local); got != "" {
		t.Error(got)
	}
	usual := filepath.Join(settings, "Claude")
	packaged := filepath.Join(local, "Packages", "Claude_abc", "LocalCache", "Roaming", "Claude")
	os.MkdirAll(usual, 0o700)
	if got := claudeDesktopFolder("windows", settings, local); got != usual {
		t.Error(got)
	}
	os.MkdirAll(packaged, 0o700)
	if got := claudeDesktopFolder("windows", settings, local); got != packaged {
		t.Error(got)
	}
	if got := claudeDesktopFolder("darwin", settings, local); got != usual {
		t.Error(got)
	}
}
