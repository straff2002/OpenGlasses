package main

import (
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
