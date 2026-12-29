package main

import (
	"context"
	"testing"
	"time"
)

func TestAWaitingPhoneIsAnsweredAtOnce(t *testing.T) {
	s, h, web := startDesk(t)
	c := openSession(t, s, h, "/work/app")
	get := func(path string) (map[string]any, time.Duration) {
		began := time.Now()
		code, body := phone(t, s, web, "GET", path, nil, "")
		if code != 200 {
			t.Fatal(code, body)
		}
		return body, time.Since(began)
	}
	// With no change named, or no wait asked for, it doesn't wait.
	body, took := get("/v1/messages?wait=20")
	if took > time.Second {
		t.Fatal(took)
	}
	wait := func(path, change string, then func()) map[string]any {
		t.Helper()
		var happened time.Time
		// The test waits for what it started: a session that is still being answered isn't closed under it.
		done := make(chan struct{})
		go func() { defer close(done); time.Sleep(200 * time.Millisecond); happened = time.Now(); then() }()
		body, took := get(path + "?wait=20&since=" + change)
		answered := time.Now()
		<-done
		if late := answered.Sub(happened); took < 150*time.Millisecond || late > 300*time.Millisecond {
			t.Fatal("answered after", took, "which is late by", late)
		}
		return body
	}
	change := body["change"].(string)
	body = wait("/v1/messages", change, func() { h.leaveMessage("The build finished") })
	if got := texts(body); len(got) != 1 {
		t.Fatal(body)
	}
	// What is still waiting to be received is not news.
	change = body["change"].(string)
	if _, took := get("/v1/messages?wait=1&since=" + change); took < 900*time.Millisecond {
		t.Fatal("didn't wait", took)
	}
	body = wait("/v1/messages", change, func() { h.startAsk("Codex", "Which branch?", "") })
	if len(body["questions"].([]any)) != 1 {
		t.Fatal(body)
	}
	_, run := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "hi"}, "")
	c.next()
	path := "/v1/runs/" + run["id"].(string)
	body, _ = get(path)
	body = wait(path, body["change"].(string), func() { c.asksTo("abcde", "Bash", `{"command":"go test"}`) })
	if body["status"] != "awaiting_input" {
		t.Fatal(body)
	}
	if err := h.decide(run["id"].(string), "abcde", "", true); err != nil {
		t.Fatal(err)
	}
	c.next()
	body, _ = get(path)
	body = wait(path, body["change"].(string), func() { c.reply(run["id"].(string), "Hello.") })
	if body["status"] != "completed" {
		t.Fatal(body)
	}
}

func TestACheckInFallsDueWhileThePhoneWaits(t *testing.T) {
	h := newHub(time.Now)
	s, _ := h.join("Claude Code", "", "/work/app", func(toSession) bool { return true })
	v, _ := h.ask("", "hi", "", "", 5)
	if err := h.progress(s, v.ID, "Started."); err != nil {
		t.Fatal(err)
	}
	h.mu.Lock()
	since := h.change()
	h.runs[v.ID].checks.due = time.Now().Add(500 * time.Millisecond)
	h.mu.Unlock()
	if began := time.Now(); !h.hold(context.Background(), since, 20*time.Second) || time.Since(began) > 3*time.Second {
		t.Fatal(time.Since(began))
	}
	if list, _, _ := h.waiting(); len(list) != 1 {
		t.Fatal(list)
	}
}

func TestHangingUpAndQuittingEndTheWait(t *testing.T) {
	h := newHub(time.Now)
	h.startAsk("Codex", "Which branch?", "")
	ctx, hangUp := context.WithCancel(context.Background())
	go func() { time.Sleep(50 * time.Millisecond); hangUp() }()
	if h.hold(ctx, h.change(), 20*time.Second) {
		t.Fatal("a phone that hung up counts as told")
	}
	go func() { time.Sleep(50 * time.Millisecond); h.letGo() }()
	if began := time.Now(); !h.hold(context.Background(), h.change(), 20*time.Second) || time.Since(began) > time.Second {
		t.Fatal(time.Since(began))
	}
}
