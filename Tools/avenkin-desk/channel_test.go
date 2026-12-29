package main

import (
	"bufio"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"
)

// claude stands in for Claude Code: it starts the channel the way Claude Code does and reads what
// arrives. Shapes are those of https://code.claude.com/docs/en/channels-reference.
type claude struct {
	t   *testing.T
	in  io.WriteCloser
	got chan map[string]any
}

// shortDir is for sockets, whose paths may be no longer than about a hundred bytes.
func shortDir(t *testing.T) string {
	dir, err := os.MkdirTemp("", "ad")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	return dir
}

func startDesk(t *testing.T) (*Store, *hub, http.Handler) {
	t.Helper()
	s, err := openStore(shortDir(t))
	if err != nil {
		t.Fatal(err)
	}
	l, err := s.openLink()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	h := newHub(time.Now)
	go h.serveLink(l)
	return s, h, (&receiver{store: s, hub: h, name: "Air"}).handler()
}

func openSession(t *testing.T, s *Store, h *hub, folder string) *claude {
	t.Helper()
	before := len(h.names())
	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	go func() { _ = serveChannel(s, folder, inR, outW); outW.Close() }()
	c := &claude{t: t, in: inW, got: make(chan map[string]any, 20)}
	go func() {
		lines := bufio.NewScanner(outR)
		lines.Buffer(nil, 1<<20)
		for lines.Scan() {
			var m map[string]any
			if json.Unmarshal(lines.Bytes(), &m) == nil {
				c.got <- m
			}
		}
		close(c.got)
	}()
	t.Cleanup(func() { inW.Close() })
	c.write(map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": map[string]any{"protocolVersion": "2025-06-18"}})
	hello := c.next()["result"].(map[string]any)
	extra := hello["capabilities"].(map[string]any)["experimental"].(map[string]any)
	if extra["claude/channel"] == nil || extra["claude/channel/permission"] == nil {
		t.Fatal(hello)
	}
	c.write(map[string]any{"jsonrpc": "2.0", "method": "notifications/initialized"})
	until(t, func() bool { return len(h.names()) == before+1 })
	return c
}

func until(t *testing.T, done func() bool) {
	t.Helper()
	for end := time.Now().Add(8 * time.Second); time.Now().Before(end); time.Sleep(5 * time.Millisecond) {
		if done() {
			return
		}
	}
	t.Fatal("never happened")
}

func (c *claude) write(m map[string]any) {
	data, _ := json.Marshal(m)
	if _, err := c.in.Write(append(data, '\n')); err != nil {
		c.t.Fatal(err)
	}
}

func (c *claude) next() map[string]any {
	c.t.Helper()
	select {
	case m := <-c.got:
		return m
	case <-time.After(5 * time.Second):
		c.t.Fatal("nothing arrived")
		return nil
	}
}

func (c *claude) asksTo(id, tool, input string) {
	c.write(map[string]any{"jsonrpc": "2.0", "method": "notifications/claude/channel/permission_request",
		"params": map[string]any{"request_id": id, "tool_name": tool, "description": "Tidy up", "input_preview": input}})
}

func (c *claude) reply(run, words string) (string, bool) {
	c.t.Helper()
	c.write(map[string]any{"jsonrpc": "2.0", "id": 9, "method": "tools/call",
		"params": map[string]any{"name": "reply", "arguments": map[string]any{"run_id": run, "text": words}}})
	// A test that has already failed has closed the session: say so, and leave its own message to be read.
	r, ok := c.next()["result"].(map[string]any)
	if !ok {
		c.t.Error("no answer to reply: the session had closed")
		return "", false
	}
	return r["content"].([]any)[0].(map[string]any)["text"].(string), r["isError"] != true
}

var (
	keysMu sync.Mutex
	keys   = map[*Store]string{}
)

// keyOf is the key of a phone paired with this store, the same one each time.
func keyOf(t *testing.T, s *Store) string {
	t.Helper()
	keysMu.Lock()
	defer keysMu.Unlock()
	if keys[s] == "" {
		if _, _, err := s.readyPhones(); err != nil {
			t.Fatal(err)
		}
		key, err := s.addPhone("", "")
		if err != nil {
			t.Fatal(err)
		}
		keys[s] = key
	}
	return keys[s]
}

func phone(t *testing.T, s *Store, h http.Handler, method, path string, body any, key string) (int, map[string]any) {
	t.Helper()
	token := keyOf(t, s)
	data, _ := json.Marshal(body)
	r := httptest.NewRequest(method, path, strings.NewReader(string(data)))
	r.RemoteAddr = "192.168.1.9:5000"
	r.Header.Set("Authorization", "Bearer "+token)
	if key != "" {
		r.Header.Set("Idempotency-Key", key)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	var m map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &m); err != nil {
		t.Fatal(err, w.Body.String())
	}
	return w.Code, m
}

func TestAQuestionReachesTheSessionAndTheAnswerComesBack(t *testing.T) {
	s, h, web := startDesk(t)
	if code, m := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "hi"}, ""); code != 409 || m["error"] != "no_session" {
		t.Fatal(code, m)
	}
	c := openSession(t, s, h, "/work/OpenGlasses")
	ask := map[string]any{"prompt": "Do the tests\u202e pass?", "project": "open glasses", "image": testJPEG(t)}
	_, m := phone(t, s, web, "POST", "/v1/runs", ask, testID(7))
	run := m["id"].(string)
	if m["status"] != "running" || m["session"] != "OpenGlasses" {
		t.Fatal(m)
	}
	event := c.next()
	params := event["params"].(map[string]any)
	meta := params["meta"].(map[string]any)
	if event["method"] != "notifications/claude/channel" || params["content"] != "Do the tests pass?" ||
		meta["run_id"] != run || meta["picture_id"] != testID(7) {
		t.Fatal(event)
	}
	// The phone retrying is the same question, and a second one waits its turn.
	if _, again := phone(t, s, web, "POST", "/v1/runs", ask, testID(7)); again["id"] != run {
		t.Error(again)
	}
	if code, m := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "and?"}, testID(8)); code != 409 || m["error"] != "busy" {
		t.Error(code, m)
	}
	if words, ok := c.reply("wrong", "All pass."); ok || !strings.Contains(words, "no longer open") {
		t.Error(words)
	}
	if words, ok := c.reply(run, strings.Repeat("a", maxAnswerRunes+1)); ok || !strings.Contains(words, "shorter") {
		t.Error("a long answer would be cut off on the phone", words)
	}
	if words, ok := c.reply(run, "All pass."); !ok {
		t.Error(words)
	}
	if _, m = phone(t, s, web, "GET", "/v1/runs/"+run, nil, ""); m["status"] != "completed" ||
		m["result"].(map[string]any)["summary"] != "All pass." {
		t.Error(m)
	}
	if _, ok := c.reply(run, "Again."); ok {
		t.Error("answered twice")
	}
}

func TestAPromptIsApprovedByItsOwnIDOnly(t *testing.T) {
	s, h, web := startDesk(t)
	c := openSession(t, s, h, "/work/app")
	c.asksTo("aaaaa", "Bash", `{"command":"ls"}`) // from work at the desk: stays there
	_, m := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "run the tests"}, "")
	run := m["id"].(string)
	c.next()
	c.asksTo("lllll", "Bash", `{"command":"ls"}`) // not an id Claude Code makes
	c.asksTo("abcde", "Bash", `{"command":"go test ./...","description":"Tidy up"}`)
	var q map[string]any
	until(t, func() bool {
		_, m = phone(t, s, web, "GET", "/v1/runs/"+run, nil, "")
		q, _ = m["question"].(map[string]any)
		return q != nil
	})
	if m["status"] != "awaiting_input" || q["id"] != "abcde" || q["kind"] != "approval" ||
		q["prompt"] != "Run this command: go test ./..." || q["needsScreen"] != false {
		t.Fatal(m)
	}
	path := "/v1/runs/" + run + "/answer"
	for _, body := range []map[string]any{
		{"decision": "approve", "questionId": "aaaaa", "replyId": "r0"},
		{"decision": "approve", "replyId": "r0"},
	} {
		if code, m := phone(t, s, web, "POST", path, body, ""); code != 409 || m["error"] != "settled" {
			t.Error(code, m)
		}
	}
	if code, _ := phone(t, s, web, "POST", path, map[string]any{"decision": "text", "questionId": "abcde", "text": "yes"}, ""); code != 400 {
		t.Error("words are not an approval")
	}
	yes := map[string]any{"decision": "approve", "questionId": "abcde", "replyId": "r1"}
	for range 2 { // the second is the phone retrying
		if code, m := phone(t, s, web, "POST", path, yes, ""); code != 200 {
			t.Error(code, m)
		}
	}
	verdict := c.next()
	if verdict["method"] != "notifications/claude/channel/permission" ||
		!reflect.DeepEqual(verdict["params"], map[string]any{"request_id": "abcde", "behavior": "allow"}) {
		t.Error(verdict)
	}
	if _, m = phone(t, s, web, "GET", "/v1/runs/"+run, nil, ""); m["status"] != "running" || m["question"] != nil {
		t.Error(m)
	}
	c.asksTo("bcdef", "Bash", `{"command":"rm x"}`)
	until(t, func() bool { v, _ := h.look(run); return v.Status == "awaiting_input" })
	if code, _ := phone(t, s, web, "POST", "/v1/runs/"+run+"/cancel", nil, ""); code != 200 {
		t.Error(code)
	}
	if v := c.next(); v["params"].(map[string]any)["behavior"] != "deny" {
		t.Error("only one verdict may have been sent for the first prompt", v)
	}
	if v := c.next(); v["params"].(map[string]any)["meta"].(map[string]any)["cancelled"] != "true" {
		t.Error(v)
	}
	if _, m = phone(t, s, web, "GET", "/v1/runs/"+run, nil, ""); m["status"] != "cancelled" {
		t.Error(m)
	}
}

func TestSeveralSessionsAreNeverGuessedBetween(t *testing.T) {
	s, h, web := startDesk(t)
	openSession(t, s, h, "/a/site")
	c := openSession(t, s, h, "/b/site")
	openSession(t, s, h, "/b/api")
	if got := h.names(); !reflect.DeepEqual(got, []string{"api", "site", "site 2"}) {
		t.Fatal(got)
	}
	for _, project := range []string{"", "other"} {
		code, m := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "hi", "project": project}, "")
		if code != 409 || m["error"] != "which_session" || len(m["sessions"].([]any)) != 3 {
			t.Error(project, code, m)
		}
	}
	_, m := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "hi", "project": "Site 2", "image": nil}, "")
	run := m["id"].(string)
	c.next()
	c.in.Close()
	until(t, func() bool { return len(h.names()) == 2 })
	if _, m = phone(t, s, web, "GET", "/v1/runs/"+run, nil, ""); m["status"] != "failed" {
		t.Error(m)
	}
}

func TestTheLinkIsPrivateAndComesBack(t *testing.T) {
	s, err := openStore(shortDir(t))
	if err != nil {
		t.Fatal(err)
	}
	os.WriteFile(s.linkPath(), nil, 0o644) // left behind by a program that was killed
	l, err := s.openLink()
	if err != nil {
		t.Fatal(err)
	}
	// Windows has no such modes: there the person's own folder keeps others out.
	if info, _ := os.Stat(s.linkPath()); runtime.GOOS != "windows" && info.Mode().Perm() != 0o600 {
		t.Error(info.Mode())
	}
	if _, err := s.openLink(); err == nil {
		t.Error("two programs on one link")
	}
	l.Close()

	// A session opened before the program runs says so, then joins once it does.
	h := newHub(time.Now)
	inR, inW := io.Pipe()
	defer inW.Close()
	outR, outW := io.Pipe()
	go serveChannel(s, "/work/app", inR, outW)
	go io.Copy(io.Discard, outR)
	io.WriteString(inW, `{"jsonrpc":"2.0","method":"notifications/initialized"}`+"\n")
	time.Sleep(50 * time.Millisecond)
	if l, err = s.openLink(); err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	go h.serveLink(l)
	until(t, func() bool { return len(h.names()) == 1 })

	alone := &channel{waiting: map[int]chan toSession{}}
	if r := alone.reply("x", "hi"); r["isError"] != true {
		t.Error("Claude has to hear that nothing was sent", r)
	}
}

func TestQuietQuestionsAndPromptsEnd(t *testing.T) {
	now := time.Now()
	h := newHub(func() time.Time { return now })
	s, _ := h.join("Claude Code", "", "/work/app", func(toSession) bool { return true })
	v, err := h.ask("", "hi", "", "", 0)
	if err != nil {
		t.Fatal(err)
	}
	h.prompted(s, "abcde", approval{Spoken: "x"})
	h.prompted(s, "abcde", approval{Spoken: "x"})
	now = now.Add(keepPromptFor + time.Second)
	if v, _ = h.look(v.ID); v.Status != "running" || v.Question != nil {
		t.Error(v)
	}
	if h.decide(v.ID, "abcde", "", true) != errSettled {
		t.Error("an expired prompt was approved")
	}
	now = now.Add(quietRunLimit + time.Second)
	if v, _ = h.look(v.ID); v.Status != "failed" {
		t.Error(v)
	}
	now = now.Add(keepRunFor + time.Second)
	if _, err = h.look(v.ID); err != errNoRun {
		t.Error("kept too long")
	}
	for _, words := range []string{"", " \u200b", strings.Repeat("a", maxPromptRunes+1)} {
		if _, err := h.ask("", words, "", "", 0); err != errBadQuestion {
			t.Error(len(words), err)
		}
	}
}

func TestOnlyWhatWasHeardWholeIsApprovedByEar(t *testing.T) {
	long := strings.Repeat("a", 200)
	for _, c := range []struct {
		tool, input, spoken string
		screen              bool
	}{
		{"Bash", `{"command":"go test ./..."}`, "Run this command: go test ./...", false},
		{"Bash", `{"command":"git push","description":"List files"}`, "Run this command: git push", false},
		{"Bash", `{"command":"git push","dangerouslyDisableSandbox":true}`, "Run this command: git push", true},
		{"Bash", `{"command":"ls; rm -rf ~"}`, "Run this command: ls; rm -rf ~", true},
		{"Bash", `{"command":"ls\nrm x"}`, "Run this command: ls\nrm x", true},
		{"Bash", `{"command":"cat a > b"}`, "Run this command: cat a > b", true},
		{"Bash", `{"command":"echo $HOME"}`, "Run this command: echo $HOME", true},
		{"Bash", `{"command":"rm \u202etxt.a"}`, "Run this command: rm txt.a", true},
		{"Bash", `{"command":"` + long + `"}`, "Run a command that is too long to read out.", true},
		{"Bash", `{"command":"echo ⋯ 90 code points elided ⋯ x"}`, "Run this command: echo ⋯ 90 code points elided ⋯ x", true},
		{"Bash", `{"command":"echo ⋯ 9`, "Use the tool Bash.", true},
		{"Write", `{"file_path":"/w/a.txt","content":"hi"}`, "Write the file /w/a.txt.", true},
		{"Edit", `{"file_path":"/w/a.txt","new_string":"hi"}`, "Change the file /w/a.txt.", true},
		{"mcp__mail__send_all", `{}`, "Use the tool mail send all.", false},
		{"WebFetch", `{"url":"https://example.com"}`, "Use the tool WebFetch with url: https://example.com", false},
		{"mcp__mail__send", `{"to":"a","body":"b"}`, "Use the tool mail send.", true},
		// Marks a voice drops, and letters that aren't what they look like.
		{"Bash", `{"command":"rm -rf ~"}`, "Run this command: rm -rf ~", true},
		{"Bash", `{"command":"rm -rf /tmp/a?"}`, "Run this command: rm -rf /tmp/a?", true},
		{"Bash", `{"command":"rm -rf /tmp/[a-z]"}`, "Run this command: rm -rf /tmp/[a-z]", true},
		{"Bash", `{"command":"(rm -rf build)"}`, "Run this command: (rm -rf build)", true},
		{"Bash", `{"command":"echo hi # and more"}`, "Run this command: echo hi # and more", true},
		{"Bash", `{"command":"rm -rf ~/Documents !"}`, "Run this command: rm -rf ~/Documents !", true},
		{"Bash", `{"command":"cat /etc/p\u0430sswd"}`, "Run this command: cat /etc/p\u0430sswd", true},
		{"Bash", `{"command":"python3 -c 'import os'"}`, "Run this command: python3 -c 'import os'", true},
		{"Bash", `{"command":"rm -rf build"}`, "Run this command: rm -rf build", false},
		{"Bash", `{"command":"git status"}`, "Run this command: git status", false},
		{"Bash", `{"command":"npm run test:unit"}`, "Run this command: npm run test:unit", false},
		{"Bash", `{"command":"ls -la /tmp/x.txt"}`, "Run this command: ls -la /tmp/x.txt", false},
		{"mcp__mail__send", `{"description":"all of them"}`, "Use the tool mail send with description (the agent's words): all of them", false},
		{"", `null`, "Use the tool unnamed.", true},
	} {
		a := describe(c.tool, "It only lists files", c.input)
		if a.Spoken != c.spoken || a.NeedsScreen != c.screen {
			t.Errorf("%s %s\n got %q %v", c.tool, c.input, a.Spoken, a.NeedsScreen)
		}
		if strings.Contains(a.Spoken, "only lists") || !strings.Contains(a.Detail, "The agent says: It only lists files") {
			t.Error("the agent's words must be marked as its own", a)
		}
	}
	if a := describe("Bash", "", `{"command":"`+long+`","timeout":5}`); !strings.Contains(a.Detail, long) || !strings.Contains(a.Detail, "timeout: 5") {
		t.Error("the screen shows all of it", a)
	}
	if a := describe("Write", "", `{"file_path":"a","content":"`+strings.Repeat("b", maxDetailRunes)+`"}`); !a.NeedsScreen || !strings.Contains(a.Detail, "left out") {
		t.Error("a cut has to be said")
	}
}

func TestClaudeCodeIsOpenedForThisSessionOnly(t *testing.T) {
	args, err := claudeArguments("/bin/avenkin-desk", `/w/my "app"`, []string{"--continue"})
	if err != nil {
		t.Fatal(err)
	}
	all := strings.Join(args, "\n")
	if !strings.Contains(all, `"channel","--folder","/w/my \"app\""`) || args[len(args)-1] != "--continue" ||
		!strings.Contains(all, "--allowedTools=mcp__avenkin__reply,mcp__avenkin__glasses_picture,mcp__avenkin__ask_user,mcp__avenkin__progress\n") {
		t.Error(all)
	}
	for _, never := range []string{"skip-permissions", "bypass", "Bash"} {
		if strings.Contains(all, never) {
			t.Error(never)
		}
	}
}
