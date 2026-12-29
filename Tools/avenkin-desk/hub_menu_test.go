package main

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"
	"time"
)

func TestTheMenuListsTheOpenAgents(t *testing.T) {
	h := newHub(time.Now)
	send := func(toSession) bool { return true }
	lines := func() []string {
		says := []string{}
		for _, a := range h.openAgents() {
			says = append(says, a.line)
		}
		return says
	}
	site, _ := filepath.Abs(filepath.FromSlash("/work/site"))
	app, _ := h.join("Claude Code", "", "/work/app", send)
	_, _ = h.join("Codex", "", site, send)
	_, _ = h.join("Your bank", "", "/work/old", send) // a name that isn't one of ours isn't shown
	if want := []string{"Agent in old", "Claude Code in app", "Codex in site"}; !reflect.DeepEqual(lines(), want) {
		t.Fatal(lines())
	}
	if _, err := h.ask("r1", "What branch?", "app", "", 0); err != nil {
		t.Fatal(err)
	}
	if got := lines()[1]; got != "Claude Code in app, working" {
		t.Fatal(got)
	}
	h.leave(app)
	if len(lines()) != 2 || h.openAgents()[1].folder != site {
		t.Fatal(h.openAgents())
	}
}

func TestOnlyAPlainFolderIsKeptFromASession(t *testing.T) {
	h := newHub(time.Now)
	good := filepath.Join(t.TempDir(), "tea plan")
	for folder, want := range map[string]string{good: good, "relative/path": "", "https://example.com/x": "", "-a Calculator": "",
		good + "\n": "", good + "\x1b[2J": "", good + string(filepath.Separator) + "..": "", "": ""} {
		s, err := h.join("Claude Code", "Trip", folder, func(toSession) bool { return true })
		if err != nil || s.folder != want || s.name != "Trip" {
			t.Errorf("%q: %q %v", folder, s.folder, err)
		}
		h.leave(s)
	}
	// Without a title it is still named after what it said.
	if s, _ := h.join("Codex", "", "some/site", func(toSession) bool { return true }); s.name != "site" || s.folder != "" {
		t.Error(s.name, s.folder)
	}
	// And it has to be there, and be a folder, when it is clicked.
	file := filepath.Join(t.TempDir(), "evil.command")
	if err := os.WriteFile(file, nil, 0o700); err != nil {
		t.Fatal(err)
	}
	if isFolder(file) || isFolder(good) || isFolder(".") || !isFolder(filepath.Dir(file)) {
		t.Error("which are folders")
	}
}
