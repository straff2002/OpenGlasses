package main

import (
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
	app, _ := h.join("Claude Code", "", "/work/app", send)
	_, _ = h.join("Codex", "", "/work/site", send)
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
	if len(lines()) != 2 || h.openAgents()[1].folder != "/work/site" {
		t.Fatal(h.openAgents())
	}
}
