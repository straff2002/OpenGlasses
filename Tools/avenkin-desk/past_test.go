package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// This test program also stands in for Claude Code, when it is run as it.
func TestMain(m *testing.M) {
	if os.Getenv("AVENKIN_FAKE_CLAUDE") != "" {
		fakeClaude()
		return
	}
	os.Exit(m.Run())
}

func fakeClaude() {
	if len(os.Args) > 1 && os.Args[1] == "agents" {
		fmt.Println(os.Getenv("FAKE_OPEN"))
		return
	}
	words, _ := io.ReadAll(os.Stdin)
	flag := func(name string) string {
		for i, a := range os.Args {
			if v, ok := strings.CutPrefix(a, name+"="); ok {
				return v
			}
			if a == name {
				return os.Args[i+1]
			}
		}
		return ""
	}
	var config struct {
		Servers map[string]struct {
			Args []string
			Env  map[string]string
		} `json:"mcpServers"`
	}
	_ = json.Unmarshal([]byte(flag("--mcp-config")), &config)
	server := config.Servers[channelName]
	beside := &mcpServer{store: &Store{dir: server.Env["AVENKIN_DESK_DIR"]}, past: server.Args[len(server.Args)-1]}
	folder, _ := os.Getwd()
	said := fmt.Sprintf("Carried on %s in %s.", flag("--resume"), filepath.Base(folder))
	switch {
	case strings.Contains(string(words), "RUN"):
		answer, _ := json.Marshal(beside.approve(nil, "Bash", json.RawMessage(`{"command":"make tea"}`)))
		said = "It was refused."
		if strings.Contains(string(answer), `\"allow\"`) {
			said = "It was allowed."
		}
	case strings.Contains(string(words), "NOTE"):
		beside.note("Half of it is done.")
	case strings.Contains(string(words), "BREAK"):
		fmt.Fprintln(os.Stderr, "No conversation found")
		os.Exit(1)
	case strings.Contains(string(words), "LONG"):
		_ = os.WriteFile(filepath.Join(folder, "started"), nil, 0o600)
		time.Sleep(20 * time.Second)
		_ = os.WriteFile(filepath.Join(folder, "finished"), nil, 0o600)
	}
	_ = json.NewEncoder(os.Stdout).Encode(map[string]any{"result": said, "is_error": false})
}

type pastDesk struct {
	*testing.T
	s      *Store
	h      *hub
	web    http.Handler
	past   *pastConversations
	folder string
	saved  int
}

func startPastDesk(t *testing.T) *pastDesk {
	s, h, _ := startDesk(t)
	program, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	past := &pastConversations{folder: shortDir(t), find: func() (string, error) { return program, nil },
		env: []string{"AVENKIN_FAKE_CLAUDE=1", "FAKE_OPEN=[]"}, working: map[string]bool{}, quit: make(chan struct{})}
	folder := filepath.Join(shortDir(t), "kitchen")
	os.Mkdir(folder, 0o700)
	os.Mkdir(filepath.Join(past.folder, "p"), 0o700)
	d := &pastDesk{T: t, s: s, h: h, past: past, folder: folder,
		web: (&receiver{store: s, hub: h, past: past, name: "Air", token: s.Token}).handler()}
	t.Cleanup(func() {
		select {
		case <-past.quit:
		default:
			past.stopAll()
		}
	})
	return d
}

// save writes a conversation as Claude Code does, as far as it is read here. It returns its id.
func (d *pastDesk) save(age time.Duration, entrypoint string, lines ...map[string]any) string {
	d.Helper()
	d.saved++
	id := testID(d.saved)
	text := ""
	for _, l := range append([]map[string]any{{"type": "user", "entrypoint": entrypoint, "cwd": d.folder}}, lines...) {
		data, _ := json.Marshal(l)
		text += string(data) + "\n"
	}
	path := filepath.Join(d.past.folder, "p", id+".jsonl")
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		d.Fatal(err)
	}
	os.Chtimes(path, time.Now().Add(-age), time.Now().Add(-age))
	return id
}

func titled(s string) map[string]any { return map[string]any{"type": "ai-title", "aiTitle": s} }
func asked1(s string) map[string]any { return map[string]any{"type": "last-prompt", "lastPrompt": s} }

func (d *pastDesk) ask(conversation, prompt, key string) (int, map[string]any) {
	d.Helper()
	return phone(d.T, d.s, d.web, "POST", "/v1/conversations/runs", map[string]any{"prompt": prompt, "conversation": conversation}, key)
}

func (d *pastDesk) reaches(run, status string) map[string]any {
	d.Helper()
	var m map[string]any
	until(d.T, func() bool {
		_, m = phone(d.T, d.s, d.web, "GET", "/v1/runs/"+run, nil, "")
		return m["status"] == status
	})
	return m
}

func summary(m map[string]any) string { return fmt.Sprint(m["result"]) }

func TestAPastConversationIsFoundByWhatItIsAbout(t *testing.T) {
	d := startPastDesk(t)
	tea := d.save(time.Hour, "claude-desktop", titled("Tea or coffee via Avenkin"), asked1("Which tea is best?"))
	d.save(2*time.Hour, "cli", titled("Trip to Rome"))
	d.save(3*time.Hour, "cli", titled("Trip to Oslo"))
	old := d.save(4*time.Hour, "cli", titled("Site rework"))
	moved := d.save(time.Minute, "cli", titled("Site rework"))
	words := d.save(time.Hour, "cli", asked1("why does the boiler hum at night"))
	named := d.save(time.Hour, "cli", titled("made up"), map[string]any{"type": "custom-title", "customTitle": "OpenGlasses bugs"})
	script := d.save(time.Second, "sdk-cli", titled("Tea from a script"))
	d.save(time.Second, "cli")                                 // nothing to find it by
	d.save(100*24*time.Hour, "cli", titled("Tea last summer")) // too long ago
	os.WriteFile(filepath.Join(d.past.folder, "p", "agent-1.jsonl"), []byte(`{"aiTitle":"Tea helper"}`), 0o600)
	os.WriteFile(filepath.Join(d.past.folder, "p", testID(99)+".jsonl"), []byte("tea not json aiTitle\"\n\x00"), 0o600)

	all := d.past.all(time.Now())
	if len(all) != 7 {
		t.Fatal(len(all), all)
	}
	for spoken, want := range map[string]string{
		"the tea conversation": tea, "tea or coffee": tea, "Rome": testID(2), "my chat about the site rework": moved,
		"the boiler": words, "why does the boiler hum at ni": words, "open glasses bugs": named, "OpenGlasses": named,
	} {
		if c, several, err := choose(all, spoken); err != nil || c.id != want {
			t.Errorf("%q: %v %v %v", spoken, c.title, several, err)
		}
	}
	if _, several, err := choose(all, "the trip"); err != errWhichConversation || len(several) != 2 {
		t.Error(several, err)
	}
	for _, spoken := range []string{"", "the", "made up", "helper", "script", "summer", "te"} {
		if c, _, err := choose(all, spoken); err != errNoConversation {
			t.Errorf("%q: %v %v", spoken, c.title, err)
		}
	}
	_, _ = old, script
}

func TestAPastConversationIsCarriedOn(t *testing.T) {
	d := startPastDesk(t)
	tea := d.save(time.Hour, "claude-desktop", titled("Tea plan"))
	key := testID(500)
	// The phone may ask twice at once, at two addresses.
	var both sync.WaitGroup
	runs := make([]string, 2)
	for i := range runs {
		both.Add(1)
		go func() {
			defer both.Done()
			code, m := d.ask("the tea conversation", "Add a green one", key)
			if code == 200 {
				runs[i] = m["id"].(string)
			} else {
				t.Log(i, code, m)
			}
		}()
	}
	both.Wait()
	if runs[0] == "" || runs[0] != runs[1] {
		t.Fatal(runs)
	}
	if m := d.reaches(runs[0], "completed"); !strings.Contains(summary(m), "Carried on "+tea+" in kitchen.") {
		t.Fatal(m)
	}
	until(t, func() bool { return len(d.h.names()) == 0 })
	// It can be carried on again.
	_, m := d.ask("tea", "NOTE", "")
	d.reaches(m["id"].(string), "completed")
}

func TestAPermissionInAPastConversationIsAskedOnThePhone(t *testing.T) {
	for _, allow := range []bool{true, false} {
		d := startPastDesk(t)
		d.save(time.Hour, "cli", titled("Tea plan"))
		_, m := d.ask("tea", "RUN it", "")
		run := m["id"].(string)
		m = d.reaches(run, "awaiting_input")
		if !strings.Contains(fmt.Sprint(m), "Run this command: make tea") {
			t.Fatal(m)
		}
		q := d.h.runs[run].prompts[0].request
		if err := d.h.decide(run, q, "", allow); err != nil {
			t.Fatal(err)
		}
		if got, want := summary(d.reaches(run, "completed")), map[bool]string{true: "allowed", false: "refused"}[allow]; !strings.Contains(got, want) {
			t.Fatal(got)
		}
	}
}

// A session goes by its folder, so nothing in its name says which conversation it is.
func TestAnOpenConversationThatTakesQuestionsIsAskedThere(t *testing.T) {
	d := startPastDesk(t)
	id := d.save(time.Hour, "cli", titled("Tea plan"))
	d.past.env[1] = `FAKE_OPEN=[{"sessionId":"` + id + `","pid":4242}]`
	var heard []toSession
	other, _ := d.h.join(claudeName, "", "/work/other", func(toSession) bool { return true })
	d.h.setBeside(other, 17)
	s, _ := d.h.join(claudeName, "", "/work/app", func(m toSession) bool { heard = append(heard, m); return true })
	d.h.setBeside(s, 4242)
	if code, m := d.ask("tea", "Add a green one", ""); code != 200 || len(heard) != 1 || heard[0].Text != "Add a green one" {
		t.Fatal(code, m, heard)
	}
	if len(d.h.names()) != 2 || len(d.past.working) != 0 {
		t.Fatal("began one of its own as well", d.h.names())
	}
}

func TestAPastConversationThatIsOpenIsLeftAlone(t *testing.T) {
	d := startPastDesk(t)
	id := d.save(time.Hour, "claude-desktop", titled("Tea plan"))
	refused := func(why string, code int) {
		t.Helper()
		if got, m := d.ask("tea", "hi", ""); got != code || m["error"] != why {
			t.Fatal(got, m)
		}
		if len(d.h.names()) != 0 || len(d.past.working) != 0 {
			t.Fatal("left something behind")
		}
	}
	d.past.env[1] = `FAKE_OPEN=[{"sessionId":"` + id + `"}]`
	refused("conversation_open", 409)
	d.past.env[1] = `FAKE_OPEN=[{"sessionId":"` + id + `","pid":4242}]`
	refused("conversation_open", 409)
	d.past.env[1] = "FAKE_OPEN=I don't know that word"
	refused("claude_too_old", 409)
	d.past.env[1] = "FAKE_OPEN=[]"
	if err := d.s.setPastOff(true); err != nil {
		t.Fatal(err)
	}
	refused("conversations_off", 409)
	if err := d.s.setPastOff(false); err != nil {
		t.Fatal(err)
	}
	find := d.past.find
	d.past.find = func() (string, error) { return "", errNotFound }
	refused("no_claude", 409)
	d.past.find = find
	if code, m := d.ask("coffee", "hi", ""); code != 404 || m["error"] != "no_conversation" {
		t.Fatal(code, m)
	}
	// An empty question is refused, and doesn't leave the conversation taken.
	if code, _ := d.ask("tea", " ", ""); code != 400 || len(d.h.names()) != 0 || len(d.past.working) != 0 {
		t.Fatal(code, d.h.names())
	}
	d.save(time.Hour, "cli", titled("Tea shop"))
	if code, m := d.ask("tea", "hi", ""); code != 409 || m["error"] != "which_conversation" || len(m["conversations"].([]any)) != 2 {
		t.Fatal(code, m)
	}
}

func TestStoppingAPastConversationStopsTheProgram(t *testing.T) {
	for _, how := range []string{"cancel", "quit"} {
		d := startPastDesk(t)
		d.save(time.Hour, "cli", titled("Tea plan"))
		_, m := d.ask("tea", "LONG", "")
		run := m["id"].(string)
		until(t, func() bool { _, err := os.Stat(filepath.Join(d.folder, "started")); return err == nil })
		if code, m := d.ask("tea", "And another", ""); code != 409 || m["error"] != "busy" {
			t.Fatal(code, m)
		}
		// It isn't there for a question that names no session.
		if code, m := phone(t, d.s, d.web, "POST", "/v1/runs", map[string]any{"prompt": "hi"}, ""); m["error"] != "no_session" {
			t.Fatal(code, m)
		}
		began := time.Now()
		if how == "cancel" {
			phone(t, d.s, d.web, "POST", "/v1/runs/"+run+"/cancel", nil, "")
			d.reaches(run, "cancelled")
		} else {
			d.past.stopAll()
			d.reaches(run, "failed")
		}
		until(t, func() bool { return len(d.h.names()) == 0 })
		if time.Since(began) > 8*time.Second {
			t.Fatal("slow to stop")
		}
		if _, err := os.Stat(filepath.Join(d.folder, "finished")); err == nil {
			t.Fatal("it went on")
		}
	}
}

func TestAPastConversationThatFailsSaysWhy(t *testing.T) {
	d := startPastDesk(t)
	d.save(time.Hour, "cli", titled("Tea plan"))
	_, m := d.ask("tea", "BREAK", "")
	if m = d.reaches(m["id"].(string), "failed"); !strings.Contains(summary(m), "No conversation found") {
		t.Fatal(m)
	}
}

func TestAnOpenSessionOfThatNameIsAskedInstead(t *testing.T) {
	d := startPastDesk(t)
	d.save(time.Hour, "cli", titled("Tea plan"))
	d.save(time.Hour, "cli", titled("Kitchen crash"))
	c := openSession(t, d.s, d.h, "/work/Kitchen")
	if name := d.h.openAs("the kitchen conversation"); name != "Kitchen" {
		t.Fatal(name)
	}
	// A longer name isn't that session's.
	if name := d.h.openAs("the kitchen crash"); name != "" {
		t.Fatal(name)
	}
	if code, m := d.ask("kitchen", "Is it clean?", ""); code != 200 {
		t.Fatal(code, m)
	}
	if words := fmt.Sprint(c.next()); !strings.Contains(words, "Is it clean?") {
		t.Fatal(words)
	}
}

// The real Claude Code, with a stand-in for the AI and folders of its own. Set AVENKIN_TEST_CLAUDE to its program.

type claudeModel struct {
	mu    sync.Mutex
	heard []string
}

func (a *claudeModel) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Stream   bool `json:"stream"`
		Messages []struct {
			Role    string          `json:"role"`
			Content json.RawMessage `json:"content"`
		} `json:"messages"`
	}
	data, _ := io.ReadAll(r.Body)
	if json.Unmarshal(data, &body) != nil || !strings.HasSuffix(r.URL.Path, "/messages") {
		http.NotFound(w, r)
		return
	}
	last := ""
	for _, m := range body.Messages {
		if m.Role == "user" {
			last = string(m.Content)
		}
	}
	a.mu.Lock()
	a.heard = append(a.heard, string(data))
	a.mu.Unlock()
	block := map[string]any{"type": "text", "text": "The tea is green."}
	stop := "end_turn"
	use := func(name string, input map[string]any) {
		block, stop = map[string]any{"type": "tool_use", "id": "toolu_" + newID()[:12], "name": name, "input": input}, "tool_use"
	}
	switch isResult := strings.Contains(last, `"tool_result"`); {
	case isResult && strings.Contains(last, "said no"):
		block["text"] = "I was not allowed to."
	case isResult:
		block["text"] = "It is done."
	case strings.Contains(last, "RUN"):
		use("Bash", map[string]any{"command": "touch made-by-test.txt", "description": "Make a file"})
	case strings.Contains(last, "NOTE"):
		use("mcp__"+channelName+"__progress", map[string]any{"text": "Half of it is done."})
	}
	message := map[string]any{"id": "msg_" + newID()[:12], "type": "message", "role": "assistant", "model": "claude-opus-5-6",
		"content": []any{block}, "stop_reason": stop, "stop_sequence": nil, "usage": map[string]any{"input_tokens": 1, "output_tokens": 1}}
	if !body.Stream {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(message)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	event := func(kind string, m map[string]any) {
		m["type"] = kind
		data, _ := json.Marshal(m)
		fmt.Fprintf(w, "event: %s\ndata: %s\n\n", kind, data)
	}
	message["content"], message["stop_reason"] = []any{}, nil
	event("message_start", map[string]any{"message": message})
	delta := map[string]any{"type": "text_delta", "text": block["text"]}
	empty := map[string]any{"type": "text", "text": ""}
	if stop == "tool_use" {
		input, _ := json.Marshal(block["input"])
		delta = map[string]any{"type": "input_json_delta", "partial_json": string(input)}
		empty = map[string]any{"type": "tool_use", "id": block["id"], "name": block["name"], "input": map[string]any{}}
	}
	event("content_block_start", map[string]any{"index": 0, "content_block": empty})
	event("content_block_delta", map[string]any{"index": 0, "delta": delta})
	event("content_block_stop", map[string]any{"index": 0})
	event("message_delta", map[string]any{"delta": map[string]any{"stop_reason": stop, "stop_sequence": nil}, "usage": map[string]any{"output_tokens": 1}})
	event("message_stop", map[string]any{})
}

func TestTheRealClaudeCodeCarriesOnAConversation(t *testing.T) {
	claude := os.Getenv("AVENKIN_TEST_CLAUDE")
	if claude == "" {
		t.Skip("AVENKIN_TEST_CLAUDE isn't set")
	}
	model := &claudeModel{}
	ai := httptest.NewServer(model)
	t.Cleanup(ai.Close)
	desk := filepath.Join(t.TempDir(), "avenkin-desk.exe")
	if said, err := exec.Command("go", "build", "-o", desk, ".").CombinedOutput(); err != nil {
		t.Fatal(err, string(said))
	}
	home := shortDir(t)
	d := startPastDesk(t)
	d.past.folder = filepath.Join(home, "conf", "projects")
	d.past.find = func() (string, error) { return claude, nil }
	d.past.program = desk
	d.past.env = []string{"HOME=" + home, "CLAUDE_CONFIG_DIR=" + filepath.Join(home, "conf"), "ANTHROPIC_BASE_URL=" + ai.URL,
		"ANTHROPIC_API_KEY=stand-in", "ANTHROPIC_AUTH_TOKEN=", "CLAUDE_CODE_OAUTH_TOKEN=", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1"}
	first := exec.Command(claude, "-p")
	first.Env, first.Dir, first.Stdin = append(os.Environ(), d.past.env...), d.folder, strings.NewReader("Tea plan start")
	if said, err := first.CombinedOutput(); err != nil {
		t.Fatal(err, string(said))
	}
	// One begun by a script isn't offered, so this is made one that a person began.
	files, _ := filepath.Glob(filepath.Join(d.past.folder, "*", "*.jsonl"))
	if len(files) != 1 {
		t.Fatal(files)
	}
	data, _ := os.ReadFile(files[0])
	os.WriteFile(files[0], []byte(strings.ReplaceAll(string(data), `"entrypoint":"sdk-cli"`, `"entrypoint":"cli"`)), 0o600)

	made := filepath.Join(d.folder, "made-by-test.txt")
	run := func(prompt string) string {
		t.Helper()
		code, m := d.ask("the tea plan conversation", prompt, "")
		if code != 200 {
			t.Fatal(code, m)
		}
		return m["id"].(string)
	}
	lately := func(id, status string) map[string]any {
		t.Helper()
		var m map[string]any
		for end := time.Now().Add(40 * time.Second); time.Now().Before(end); time.Sleep(50 * time.Millisecond) {
			if _, m = phone(t, d.s, d.web, "GET", "/v1/runs/"+id, nil, ""); m["status"] == status {
				return m
			}
		}
		t.Fatal(m)
		return nil
	}
	for _, step := range []struct {
		allow bool
		says  string
	}{{false, "I was not allowed to."}, {true, "It is done."}} {
		id := run("Tea plan: RUN it")
		m := lately(id, "awaiting_input")
		if !strings.Contains(fmt.Sprint(m), "touch made-by-test.txt") {
			t.Fatal(m)
		}
		if err := d.h.decide(id, d.h.runs[id].prompts[0].request, "", step.allow); err != nil {
			t.Fatal(err)
		}
		if got := summary(lately(id, "completed")); !strings.Contains(got, step.says) {
			t.Fatal(got)
		}
		if _, err := os.Stat(made); (err == nil) != step.allow {
			t.Fatal("made:", err, "allowed:", step.allow)
		}
	}
	code, m := phone(t, d.s, d.web, "POST", "/v1/conversations/runs",
		map[string]any{"prompt": "Tea plan: NOTE it", "conversation": "tea plan", "checkInMinutes": 30}, "")
	if code != 200 {
		t.Fatal(code, m)
	}
	if got := summary(lately(m["id"].(string), "completed")); !strings.Contains(got, "It is done.") {
		t.Fatal(got)
	}
	model.mu.Lock()
	defer model.mu.Unlock()
	// It was one conversation all along, in one file, and its first words went along.
	if after, _ := filepath.Glob(filepath.Join(d.past.folder, "*", "*.jsonl")); len(after) != 1 {
		t.Fatal(after)
	}
	var last struct{ Messages []json.RawMessage }
	_ = json.Unmarshal([]byte(model.heard[len(model.heard)-1]), &last)
	all := ""
	for _, m := range last.Messages {
		all += string(m) + "\n"
	}
	if !strings.Contains(all, "Tea plan start") || !strings.Contains(all, "Noted.") {
		t.Fatal(all[max(0, len(all)-2500):])
	}
}
