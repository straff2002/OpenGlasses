package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

// app stands in for one an agent runs in: it starts `avenkin-desk mcp` and calls ask_user.
type app struct {
	*claude
	id int
}

func openApp(t *testing.T, s *Store, name string, wait time.Duration) *app {
	t.Helper()
	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	server := newMCP(s, outW)
	server.wait = wait
	server.waiter = &waiter{mcp: server, keep: 300 * time.Millisecond}
	go func() { _ = server.serve(inR, nil); outW.Close() }()
	c := &claude{t: t, in: inW, got: make(chan map[string]any, 20)}
	go func() {
		for lines := bufio.NewScanner(outR); lines.Scan(); {
			var m map[string]any
			if json.Unmarshal(lines.Bytes(), &m) == nil {
				c.got <- m
			}
		}
	}()
	t.Cleanup(func() { inW.Close() })
	c.write(map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize",
		"params": map[string]any{"protocolVersion": "2025-06-18", "clientInfo": map[string]any{"name": name}}})
	c.next()
	return &app{claude: c, id: 1}
}

func (a *app) ask(arguments map[string]any) {
	a.id++
	a.write(map[string]any{"jsonrpc": "2.0", "id": a.id, "method": "tools/call",
		"params": map[string]any{"name": "ask_user", "arguments": arguments}})
}

func (a *app) hears() (string, bool) {
	a.t.Helper()
	r := a.next()["result"].(map[string]any)
	return r["content"].([]any)[0].(map[string]any)["text"].(string), r["isError"] != true
}

func questions(t *testing.T, s *Store, h http.Handler) []map[string]any {
	t.Helper()
	_, body := phone(t, s, h, "GET", "/v1/messages", nil, "")
	var list []map[string]any
	for _, q := range body["questions"].([]any) {
		list = append(list, q.(map[string]any))
	}
	return list
}

// asked waits for one question to be open and returns it.
func asked(t *testing.T, s *Store, h http.Handler) map[string]any {
	t.Helper()
	var list []map[string]any
	until(t, func() bool { list = questions(t, s, h); return len(list) == 1 })
	return list[0]
}

func answerIt(t *testing.T, s *Store, h http.Handler, q map[string]any, body map[string]any) int {
	t.Helper()
	code, _ := phone(t, s, h, "POST", fmt.Sprintf("/v1/questions/%s/answer", q["id"]), body, "")
	return code
}

func TestAnAgentAsksAndGetsTheAnswer(t *testing.T) {
	s, _, h := startDesk(t)
	for name, says := range map[string]string{"claude-code": "Claude Code", "codex-mcp-client": "Codex", "claude-ai": "Claude", "": "An agent"} {
		a := openApp(t, s, name, 0)
		a.ask(map[string]any{"question": "Which branch\u202e should I use?"})
		q := asked(t, s, h)
		if q["from"] != says || q["text"] != "Which branch should I use?" {
			t.Fatal(q)
		}
		// It can do other work meanwhile.
		a.write(map[string]any{"jsonrpc": "2.0", "id": 99, "method": "ping"})
		if m := a.next(); m["id"] != 99.0 {
			t.Fatal(m)
		}
		if code := answerIt(t, s, h, q, map[string]any{"text": "  "}); code != 400 {
			t.Fatal(code)
		}
		for range 2 { // the phone may not hear that the first one arrived
			if code := answerIt(t, s, h, q, map[string]any{"text": "The main one"}); code != 200 {
				t.Fatal(code)
			}
		}
		if words, ok := a.hears(); !ok || !strings.HasPrefix(words, "The user answered: The main one\n") {
			t.Fatal(words)
		}
		if code := answerIt(t, s, h, q, map[string]any{"text": "Another"}); code != 409 {
			t.Fatal(code)
		}
		if list := questions(t, s, h); len(list) != 0 {
			t.Fatal(list)
		}
	}
}

func TestAnAgentKeepsWaitingForTheSameQuestion(t *testing.T) {
	s, _, h := startDesk(t)
	a := openApp(t, s, "codex", time.Second)
	a.ask(map[string]any{"question": "Ship it?"})
	words, ok := a.hears()
	if !ok || !strings.Contains(words, "hasn't collected") {
		t.Fatal(words)
	}
	q := asked(t, s, h)
	if !strings.Contains(words, fmt.Sprintf("%q", q["id"])) {
		t.Fatal(words)
	}
	// By its id, and by the same words from an agent that lost the id.
	a.ask(map[string]any{"question_id": q["id"]})
	if words, _ := a.hears(); !strings.Contains(words, "has the question") {
		t.Fatal(words)
	}
	a.ask(map[string]any{"question": "Ship it?"})
	a.hears()
	// Answered between two calls: the next one has it at once.
	if code := answerIt(t, s, h, asked(t, s, h), map[string]any{"declined": true}); code != 200 {
		t.Fatal(code)
	}
	a.ask(map[string]any{"question_id": q["id"]})
	if words, ok := a.hears(); !ok || !strings.Contains(words, "chose not to answer") {
		t.Fatal(words)
	}
	// The same words later are a new question.
	a.ask(map[string]any{"question": "Ship it?"})
	if again := asked(t, s, h); again["id"] == q["id"] {
		t.Fatal(again)
	}
}

func TestAQuestionGoesWithTheAgentThatAskedIt(t *testing.T) {
	s, _, h := startDesk(t)
	a := openApp(t, s, "claude-code", 0)
	a.ask(map[string]any{"question": "Shall I go on?"})
	q := asked(t, s, h)
	a.write(map[string]any{"jsonrpc": "2.0", "method": "notifications/cancelled", "params": map[string]any{"requestId": a.id}})
	until(t, func() bool { return len(questions(t, s, h)) == 0 })
	if code := answerIt(t, s, h, q, map[string]any{"text": "Yes"}); code != 404 {
		t.Fatal(code)
	}
	a.write(map[string]any{"jsonrpc": "2.0", "id": 99, "method": "ping"})
	if m := a.next(); m["id"] != 99.0 {
		t.Fatal("a cancelled call was answered", m)
	}
	a.ask(map[string]any{"question": "Shall I go on?"})
	asked(t, s, h)
	a.in.Close()
	until(t, func() bool { return len(questions(t, s, h)) == 0 })
}

func TestWhatCannotBeAskedIsSaid(t *testing.T) {
	s, hub, _ := startDesk(t)
	a := openApp(t, s, "codex", time.Second)
	for want, arguments := range map[string]map[string]any{
		"no question":      {"question": " \u200b"},
		"this one has 401": {"question": strings.Repeat("é", 401)},
		"no longer open":   {"question_id": "gone"},
	} {
		a.ask(arguments)
		if words, ok := a.hears(); ok || !strings.Contains(words, want) {
			t.Fatal(words)
		}
	}
	for i := range maxAsks {
		if _, err := hub.startAsk("Codex", fmt.Sprint("Question ", i), ""); err != nil {
			t.Fatal(err)
		}
	}
	a.ask(map[string]any{"question": "One more?"})
	if words, ok := a.hears(); ok || !strings.Contains(words, "too many") {
		t.Fatal(words)
	}
	alone, err := openStore(shortDir(t))
	if err != nil {
		t.Fatal(err)
	}
	b := openApp(t, alone, "codex", time.Second)
	b.ask(map[string]any{"question": "Anyone?"})
	if words, ok := b.hears(); ok || !strings.Contains(words, "isn't running") {
		t.Fatal(words)
	}
}

func TestQuestionsNobodyWaitsForGo(t *testing.T) {
	now := time.Now()
	h := newHub(func() time.Time { return now })
	left, _ := h.startAsk("Codex", "Left?", "")
	h.endCall(left, false)
	answered, _ := h.startAsk("Codex", "Answered?", "")
	if err := h.answerAsk(answered.id, "Yes", false); err != nil {
		t.Fatal(err)
	}
	held, _ := h.startAsk("Codex", "Held?", "")
	now = now.Add(keepAskFor + time.Second)
	if _, list, _ := h.waiting(); len(list) != 1 || list[0]["id"] != held.id {
		t.Fatal(list)
	}
	if again, err := h.startAsk("Codex", "", answered.id); err != nil || again != answered {
		t.Fatal(err)
	}
	now = now.Add(keepAnswerFor)
	if _, list, _ := h.waiting(); len(list) != 1 || len(h.asks) != 1 {
		t.Fatal(list, len(h.asks))
	}
}

// Codex itself, with the tool set up the way Connect an Agent does it.
func TestCodexAsksThroughAvenkin(t *testing.T) {
	d := startCodex(t)
	run := d.ask("ASK<Which branch?>", nil)
	q := asked(t, d.store, d.web)
	if q["from"] != "Codex" || q["text"] != "Which branch?" {
		t.Fatal(q)
	}
	if slowTests {
		time.Sleep(100 * time.Second) // past Codex's own limit for one call
		if now := asked(t, d.store, d.web); now["id"] != q["id"] {
			t.Fatal("it was asked as another question", now)
		}
	}
	if code := answerIt(t, d.store, d.web, q, map[string]any{"text": "The main one"}); code != 200 {
		t.Fatal(code)
	}
	d.reaches(run, "completed")
	d.model.mu.Lock()
	defer d.model.mu.Unlock()
	if all := strings.Join(d.model.results, "\n"); !strings.Contains(all, "The user answered: The main one") ||
		slowTests && !strings.Contains(all, "No answer yet") {
		t.Fatal(all)
	}
}
