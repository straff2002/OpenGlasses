package main

import (
	"net/http"
	"strings"
	"testing"
	"time"
)

func (a *app) call(tool string, arguments map[string]any) {
	a.id++
	a.write(map[string]any{"jsonrpc": "2.0", "id": a.id, "method": "tools/call",
		"params": map[string]any{"name": tool, "arguments": arguments}})
}

func asks(t *testing.T, s *Store, web http.Handler, prompt, project string) string {
	t.Helper()
	code, m := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": prompt, "project": project}, "")
	if code != 200 {
		t.Fatal(code, m)
	}
	return m["id"].(string)
}

func TestAConversationInADesktopAppTakesQuestionsFromThePhone(t *testing.T) {
	s, h, web := startDesk(t)
	tea, trip := openApp(t, s, "claude-code", 5*time.Second), openApp(t, s, "claude-ai", 5*time.Second)
	tea.call("wait_for_phone", map[string]any{"name": "Tea plan"})
	trip.call("wait_for_phone", map[string]any{"name": "Trip"})
	until(t, func() bool { return len(h.names()) == 2 })
	if open := h.openAgents(); open[0].line != "Claude Code in Tea plan" && open[1].line != "Claude Code in Tea plan" {
		t.Fatal(open)
	}
	// Two are waiting, so it has to be said which.
	if code, m := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "hi"}, ""); code != 409 || m["error"] != "which_session" {
		t.Fatal(code, m)
	}
	run := asks(t, s, web, "Add Christmas tea", "the tea plan")
	if words, ok := tea.hears(); !ok || !strings.Contains(words, "Add Christmas tea") || !strings.Contains(words, run) {
		t.Fatal(words)
	}
	// Longer at work than a conversation that has gone away would be kept.
	time.Sleep(500 * time.Millisecond)
	tea.call("reply", map[string]any{"run_id": run, "text": "It is first on the list now."})
	if words, ok := tea.hears(); !ok || !strings.Contains(words, "wait_for_phone") {
		t.Fatal(words)
	}
	if _, m := phone(t, s, web, "GET", "/v1/runs/"+run, nil, ""); m["result"].(map[string]any)["summary"] != "It is first on the list now." {
		t.Fatal(m)
	}
	// Not waiting again in time: it is no longer there to ask.
	until(t, func() bool { return len(h.names()) == 1 })
}

func TestAQuestionBetweenTwoWaitsIsKeptForTheNext(t *testing.T) {
	s, h, web := startDesk(t)
	a := openApp(t, s, "codex-mcp-client", 40*time.Millisecond)
	a.call("wait_for_phone", map[string]any{"name": "Site"})
	if words, ok := a.hears(); !ok || !strings.Contains(words, "Nothing from the user's phone yet") {
		t.Fatal(words)
	}
	asks(t, s, web, "Is it up?", "")
	a.call("wait_for_phone", map[string]any{"name": "Site"})
	if words, ok := a.hears(); !ok || !strings.Contains(words, "Is it up?") {
		t.Fatal(words)
	}
	if len(h.names()) != 1 {
		t.Fatal(h.names())
	}
}

func TestAQuestionNobodyTakesIsNotLeftHanging(t *testing.T) {
	s, h, web := startDesk(t)
	a := openApp(t, s, "claude-ai", 40*time.Millisecond)
	a.call("wait_for_phone", map[string]any{"name": "Trip"})
	a.hears()
	run := asks(t, s, web, "When do we leave?", "")
	until(t, func() bool {
		_, m := phone(t, s, web, "GET", "/v1/runs/"+run, nil, "")
		return m["status"] == "failed" && strings.Contains(m["result"].(map[string]any)["error"].(string), "stopped waiting")
	})
	until(t, func() bool { return len(h.names()) == 0 })
}

func TestStoppingTheWaitClosesTheSession(t *testing.T) {
	s, h, _ := startDesk(t)
	a := openApp(t, s, "claude-code", 5*time.Second)
	a.call("wait_for_phone", map[string]any{"name": "Trip"})
	until(t, func() bool { return len(h.names()) == 1 })
	a.write(map[string]any{"jsonrpc": "2.0", "method": "notifications/cancelled", "params": map[string]any{"requestId": a.id}})
	until(t, func() bool { return len(h.names()) == 0 })
	// And it can start again, by another name.
	a.call("wait_for_phone", map[string]any{"name": "Holiday"})
	until(t, func() bool { return len(h.names()) == 1 && h.names()[0] == "Holiday" })
	a.in.Close()
	until(t, func() bool { return len(h.names()) == 0 })
}

func TestAWaitNeedsANameAndTheProgram(t *testing.T) {
	s, _, _ := startDesk(t)
	a := openApp(t, s, "claude-code", time.Second)
	a.call("wait_for_phone", map[string]any{"name": " ? "})
	if words, ok := a.hears(); ok || !strings.Contains(words, "a name") {
		t.Fatal(words)
	}
	a.call("reply", map[string]any{"run_id": "x", "text": "hello"})
	if words, ok := a.hears(); ok {
		t.Fatal(words)
	}
	alone, err := openStore(shortDir(t))
	if err != nil {
		t.Fatal(err)
	}
	b := openApp(t, alone, "claude-code", time.Second)
	b.call("wait_for_phone", map[string]any{"name": "Trip"})
	if words, ok := b.hears(); ok || !strings.Contains(words, "isn't running") {
		t.Fatal(words)
	}
}
