package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
)

// These run Codex itself, with a stand-in for the AI, so no account is needed or used. Set
// AVENKIN_TEST_CODEX to Codex's program to run them; CI does.

// slowTests also waits out Codex's own time limit for a tool.
var slowTests = os.Getenv("AVENKIN_TEST_SLOW") != ""

var stillOpen = regexp.MustCompile(`question_id \\+"([0-9a-f]{32})`)

type model struct {
	mu     sync.Mutex
	heard  []string // what the person said, turn by turn
	images int
	// results is what the tools it called gave back.
	results []string
	held    chan struct{} // when set, an answer waits for it
}

func (m *model) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != "POST" {
		io.WriteString(w, `{"models":[],"data":[]}`)
		return
	}
	var body struct {
		Input []json.RawMessage `json:"input"`
		Tools []struct {
			Name string `json:"name"`
		} `json:"tools"`
	}
	json.NewDecoder(r.Body).Decode(&body)
	var last struct {
		Type    string `json:"type"`
		Content []struct {
			Type string `json:"type"`
			Text string `json:"text"`
		} `json:"content"`
		Output json.RawMessage `json:"output"`
	}
	if len(body.Input) > 0 {
		json.Unmarshal(body.Input[len(body.Input)-1], &last)
	}
	said := ""
	m.mu.Lock()
	for _, c := range last.Content {
		said += c.Text
		if c.Type == "input_image" {
			m.images++
		}
	}
	m.heard = append(m.heard, said)
	if len(last.Output) > 0 {
		m.results = append(m.results, string(last.Output))
	}
	held := m.held
	m.mu.Unlock()
	if held != nil && strings.Contains(said, "SLOW") {
		<-held
	}
	item := map[string]any{"type": "message", "role": "assistant", "id": newID(), "phase": "final_answer",
		"content": []any{map[string]any{"type": "output_text", "text": "There are two files."}}}
	items := []map[string]any{}
	if strings.Contains(said, "STEP") {
		items = append(items, map[string]any{"type": "message", "role": "assistant", "id": newID(), "phase": "commentary",
			"content": []any{map[string]any{"type": "output_text", "text": "I have read the first file."}}})
	}
	if _, command, asks := strings.Cut(said, "RUN<"); asks {
		command, _, _ = strings.Cut(command, ">")
		name, key := "shell_command", "command"
		for _, t := range body.Tools {
			if t.Name == "exec_command" {
				name, key = "exec_command", "cmd"
			}
		}
		arguments, _ := json.Marshal(map[string]any{key: command, "sandbox_permissions": "require_escalated", "justification": "Tidy up"})
		item = map[string]any{"type": "function_call", "id": newID(), "call_id": newID(), "name": name, "arguments": string(arguments)}
	}
	arguments := map[string]any{}
	if _, question, asks := strings.Cut(said, "ASK<"); asks {
		arguments["question"], _, _ = strings.Cut(question, ">")
	} else if id := stillOpen.FindSubmatch(last.Output); id != nil {
		arguments["question_id"] = string(id[1])
	}
	if len(arguments) > 0 {
		data, _ := json.Marshal(arguments)
		item = map[string]any{"type": "function_call", "id": newID(), "call_id": newID(), "name": "ask_user",
			"namespace": "mcp__avenkin_desk", "arguments": string(data)}
	}
	w.Header().Set("Content-Type", "text/event-stream")
	events := []map[string]any{{"type": "response.created", "response": map[string]any{"id": "r"}}}
	for i, item := range append(items, item) {
		events = append(events, map[string]any{"type": "response.output_item.done", "output_index": i, "item": item})
	}
	events = append(events, map[string]any{"type": "response.completed", "response": map[string]any{"id": "r", "usage": map[string]any{"input_tokens": 1, "output_tokens": 1, "total_tokens": 2}}})
	for _, e := range events {
		data, _ := json.Marshal(e)
		fmt.Fprintf(w, "event: %s\ndata: %s\n\n", e["type"], data)
	}
}

type codexDesk struct {
	*testing.T
	model  *model
	store  *Store
	web    http.Handler
	hub    *hub
	screen *codexBridge // stands in for Codex's own screen: the same connection, with no phone
	thread string
	folder string
}

func startCodex(t *testing.T) *codexDesk {
	t.Helper()
	codex := os.Getenv("AVENKIN_TEST_CODEX")
	if codex == "" {
		t.Skip("AVENKIN_TEST_CODEX isn't set")
	}
	m := &model{}
	ai := httptest.NewServer(m)
	t.Cleanup(ai.Close)
	store, h, web := startDesk(t)
	program := filepath.Join(t.TempDir(), "avenkin-desk.exe")
	if said, err := exec.Command("go", "build", "-o", program, ".").CombinedOutput(); err != nil {
		t.Fatal(err, string(said))
	}
	home := shortDir(t)
	folder := filepath.Join(home, "my app")
	os.Mkdir(folder, 0o700)
	os.WriteFile(filepath.Join(home, "config.toml"), []byte(`model = "fake"
model_provider = "fake"
approval_policy = "on-request"
sandbox_mode = "read-only"
[analytics]
enabled = false
[model_providers.fake]
name = "fake"
base_url = "`+ai.URL+`/v1"
wire_api = "responses"
[mcp_servers.avenkin-desk]
command = '`+program+`'
args = ["mcp"]
env = { AVENKIN_DESK_DIR = '`+store.dir+`' }
`), 0o600)
	t.Setenv("CODEX_HOME", home)
	server, err := startCodexServer(codex, folder, store.path("codex-1"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(server.stop)
	d := &codexDesk{T: t, model: m, store: store, web: web, hub: h, folder: folder}
	join := func() *codexBridge {
		ws, err := server.connect()
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { ws.CloseNow() })
		b := newCodexBridge(store, folder, ws)
		if err := b.start(); err != nil {
			t.Fatal(err)
		}
		return b
	}
	d.screen = join()
	bridge := join()
	d.newConversation()
	stop := make(chan struct{})
	t.Cleanup(func() { close(stop); bridge.drop() })
	go bridge.stayLinked(stop)
	until(t, func() bool { return len(h.names()) == 1 })
	return d
}

func (d *codexDesk) newConversation() {
	d.Helper()
	result, err := d.screen.call("thread/start", map[string]any{"cwd": d.folder})
	if err != nil {
		d.Fatal(err)
	}
	var r struct {
		Thread struct{ ID string }
	}
	json.Unmarshal(result, &r)
	d.thread = r.Thread.ID
}

func (d *codexDesk) ask(text string, more map[string]any) string {
	d.Helper()
	body := map[string]any{"prompt": text}
	for k, v := range more {
		body[k] = v
	}
	code, m := phone(d.T, d.store, d.web, "POST", "/v1/runs", body, "")
	if code != 200 && code != 201 && code != 202 {
		d.Fatal(code, m)
	}
	return m["id"].(string)
}

func (d *codexDesk) reaches(run, status string) map[string]any {
	d.Helper()
	var m map[string]any
	for end := time.Now().Add(15 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
		if _, m = phone(d.T, d.store, d.web, "GET", "/v1/runs/"+run, nil, ""); m["status"] == status {
			return m
		}
	}
	d.Fatalf("never %s: %v", status, m)
	return nil
}

func decideAs(d *codexDesk, run, question string, allow bool) {
	d.Helper()
	answer := "deny"
	if allow {
		answer = "approve"
	}
	if code, m := phone(d.T, d.store, d.web, "POST", "/v1/runs/"+run+"/answer",
		map[string]any{"questionId": question, "decision": answer}, ""); code != 200 {
		d.Fatal(code, m)
	}
}

func stopRun(d *codexDesk, run string) {
	d.Helper()
	if code, m := phone(d.T, d.store, d.web, "POST", "/v1/runs/"+run+"/cancel", nil, ""); code != 200 {
		d.Fatal(code, m)
	}
}

func (d *codexDesk) made() string {
	return filepath.Join(d.folder, "made")
}

func (d *codexDesk) command() string {
	if runtime.GOOS == "windows" {
		return "New-Item made"
	}
	return "touch made"
}

func TestCodexAnswersThePhone(t *testing.T) {
	d := startCodex(t)
	m := d.reaches(d.ask("How many files?", nil), "completed")
	if m["result"].(map[string]any)["summary"] != "There are two files." || m["session"] != "my app" {
		t.Error(m)
	}
	// A second one, in a conversation that has been spoken in, and then in a new one.
	d.reaches(d.ask("And now?", nil), "completed")
	d.newConversation()
	d.reaches(d.ask("In the new one?", nil), "completed")
	d.model.mu.Lock()
	defer d.model.mu.Unlock()
	if all := strings.Join(d.model.heard, "\n"); !strings.Contains(all, "How many files?") || !strings.Contains(all, "read aloud") {
		t.Error(all)
	}
}

func TestCodexAsksThePhoneFirst(t *testing.T) {
	d := startCodex(t)
	for _, allow := range []bool{false, true} {
		run := d.ask("RUN<"+d.command()+">", nil)
		q := d.reaches(run, "awaiting_input")["question"].(map[string]any)
		if !strings.Contains(q["prompt"].(string), d.command()) || !strings.Contains(q["detail"].(string), "The agent says: Tidy up") {
			t.Error(q)
		}
		if _, err := os.Stat(d.made()); err == nil {
			t.Fatal("it ran before anyone said yes")
		}
		decideAs(d, run, q["id"].(string), allow)
		d.reaches(run, "completed")
		if _, err := os.Stat(d.made()); (err == nil) != allow {
			t.Errorf("allowed %v, and the file: %v", allow, err)
		}
	}
}

func TestAnAnswerInCodexSettlesItOnThePhone(t *testing.T) {
	d := startCodex(t)
	run := d.ask("RUN<"+d.command()+">", nil)
	q := d.reaches(run, "awaiting_input")["question"].(map[string]any)
	key := strings.TrimPrefix(q["id"].(string), "codex-")
	if err := d.screen.write(map[string]any{"id": json.RawMessage(key), "result": map[string]any{"decision": "accept"}}); err != nil {
		t.Fatal(err)
	}
	if m := d.reaches(run, "completed"); m["question"] != nil {
		t.Error(m)
	}
}

func TestCodexIsStoppedFromThePhone(t *testing.T) {
	d := startCodex(t)
	d.model.held = make(chan struct{})
	defer close(d.model.held)
	run := d.ask("SLOW", nil)
	until(t, func() bool { d.model.mu.Lock(); defer d.model.mu.Unlock(); return len(d.model.heard) > 0 })
	stopRun(d, run)
	d.reaches(run, "cancelled")
	until(t, func() bool {
		result, err := d.screen.call("thread/turns/list", map[string]any{"threadId": d.thread, "limit": 1, "sortDirection": "desc"})
		return err == nil && strings.Contains(string(result), `"interrupted"`)
	})
}

func TestCodexWorkAlreadyGoingIsAddedToAndNotStopped(t *testing.T) {
	d := startCodex(t)
	d.model.held = make(chan struct{})
	if _, err := d.screen.call("turn/start", map[string]any{"threadId": d.thread, "input": codexText("SLOW work at the desk")}); err != nil {
		t.Fatal(err)
	}
	until(t, func() bool { d.model.mu.Lock(); defer d.model.mu.Unlock(); return len(d.model.heard) > 0 })
	run := d.ask("How is it going?", nil)
	time.Sleep(500 * time.Millisecond)
	close(d.model.held)
	d.reaches(run, "completed")
	result, _ := d.screen.call("thread/turns/list", map[string]any{"threadId": d.thread, "limit": 5, "sortDirection": "desc"})
	if strings.Contains(string(result), `"interrupted"`) || strings.Count(string(result), `"completed"`) != 1 {
		t.Error(string(result))
	}
}

func TestCodexSeesThePictureAskedAbout(t *testing.T) {
	d := startCodex(t)
	d.reaches(d.ask("What is this?", map[string]any{"image": testJPEG(t)}), "completed")
	d.model.mu.Lock()
	defer d.model.mu.Unlock()
	if d.model.images == 0 {
		t.Error("no picture reached it")
	}
}

func TestACodexThatCannotBeJoinedSaysWhy(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the stand-in is a shell script")
	}
	old := filepath.Join(t.TempDir(), "codex")
	os.WriteFile(old, []byte("#!/bin/sh\necho 'error: unexpected argument --listen' >&2\nexit 2\n"), 0o755)
	s, err := startCodexServer(old, t.TempDir(), filepath.Join(shortDir(t), "c"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.stop()
	if _, err := s.connect(); err == nil || !strings.Contains(err.Error(), "updating") || !strings.Contains(err.Error(), "--listen") {
		t.Error(err)
	}
}

func TestTheShellIsTakenOffACommandOnlyWhenItIsPlain(t *testing.T) {
	for command, want := range map[string]string{
		`/bin/zsh -lc 'git push'`:       `git push`,
		`bash -lc ls`:                   `ls`,
		`/bin/sh -c 'echo '\''hi'\'''`:  `echo 'hi'`,
		`/bin/zsh -lc 'ls' && rm -rf x`: `/bin/zsh -lc 'ls' && rm -rf x`,
		`/bin/zsh -lc 'ls' 'rm'`:        `/bin/zsh -lc 'ls' 'rm'`,
		`/bin/zsh -lc "echo $HOME"`:     `/bin/zsh -lc "echo $HOME"`,
		`/tmp/evil/zsh -lc 'ls'`:        `/tmp/evil/zsh -lc 'ls'`,
		`python3 -c 'print(1)'`:         `python3 -c 'print(1)'`,
	} {
		if got := innerCommand(command); got != want {
			t.Errorf("%s became %s", command, got)
		}
	}
}

func TestALongAnswerIsCutAtASentence(t *testing.T) {
	long := strings.Repeat("This is a sentence. ", 60)
	got := spokenAnswer(long)
	if len([]rune(got)) > maxAnswerRunes || !strings.HasSuffix(got, "This is a sentence. The rest is on your computer.") {
		t.Error(got)
	}
	if got := spokenAnswer(strings.Repeat("x", 2000)); len([]rune(got)) > maxAnswerRunes {
		t.Error(len(got))
	}
	if spokenAnswer(" Short. ") != "Short." {
		t.Error("a short answer was changed")
	}
}

// What Codex asks, as the phone hears it. The shapes are Codex's own, from a recorded session.
func TestWhatCodexAsksIsPutInWords(t *testing.T) {
	b := &codexBridge{joined: joined{folder: "/w/app"}, asked: map[string]codexRequest{}, files: map[string][]codexChange{
		"c1": {{Path: "/w/app/a.go", Diff: "+x"}, {Path: "/etc/hosts", Diff: "+y"}}}}
	for _, c := range []struct {
		method, params, spoken, detail string
		screen                         bool
	}{
		{"item/commandExecution/requestApproval", `{"command":"/bin/zsh -lc 'git push'","cwd":"/w/app"}`, "Run this command: git push", "", false},
		{"item/commandExecution/requestApproval", `{"command":"/bin/zsh -lc 'git push'","cwd":"/w/other"}`, "Run this command: git push", "folder: /w/other", true},
		{"item/commandExecution/requestApproval", `{"command":"ls","cwd":"/w/app","additionalPermissions":{"network":true}}`, "Run this command: ls", "permissions:", true},
		{"item/commandExecution/requestApproval", `{"networkApprovalContext":{"host":"example.com","protocol":"https"}}`, "Use the tool network with address: https example.com", "", false},
		{"item/fileChange/requestApproval", `{"itemId":"c1"}`, "Change the file a.go and 1 more.", "/etc/hosts", true},
		{"item/permissions/requestApproval", `{"permissions":{"network":{"enabled":true}}}`, "Use the tool more permissions.", `{"network":{"enabled":true}}`, true},
	} {
		got := b.approval(codexMessage{ID: json.RawMessage("4"), Method: c.method, Params: json.RawMessage(c.params)})
		if len(got) != 1 {
			t.Fatal(c.params, got)
		}
		a := describe(got[0].Tool, got[0].Says, got[0].Input)
		if a.Spoken != c.spoken || a.NeedsScreen != c.screen || !strings.Contains(a.Detail, c.detail) {
			t.Errorf("%s\n said %q, screen %v\n%s", c.params, a.Spoken, a.NeedsScreen, a.Detail)
		}
	}
}

func TestChangesThePhoneCannotShowAreNotOfferedToIt(t *testing.T) {
	silent := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if c, err := websocket.Accept(w, r, nil); err == nil {
			c.Read(context.Background())
		}
	}))
	defer silent.Close()
	ws, _, err := websocket.Dial(context.Background(), silent.URL, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ws.CloseNow()
	b := &codexBridge{ws: ws, run: "r", calls: map[string]chan codexMessage{}, asked: map[string]codexRequest{}, files: map[string][]codexChange{}}
	got := b.approval(codexMessage{ID: json.RawMessage("4"), Method: "item/fileChange/requestApproval", Params: json.RawMessage(`{"itemId":"c9"}`)})
	if len(got) != 1 || got[0].Type != "reply" || !strings.Contains(got[0].Text, "on your computer") || len(b.asked) != 0 {
		t.Error(got)
	}
}
