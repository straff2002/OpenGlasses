package main

import (
	"strings"
	"testing"
	"time"
)

// checkInDesk is a hub with a clock the test moves, and one session whose messages it keeps.
type checkInDesk struct {
	*testing.T
	now  time.Time
	hub  *hub
	s    *session
	sent []toSession
}

func newCheckInDesk(t *testing.T) *checkInDesk {
	d := &checkInDesk{T: t, now: time.Now()}
	d.hub = newHub(func() time.Time { return d.now })
	d.s, _ = d.hub.join("Claude Code", "", "/work/app", func(m toSession) bool { d.sent = append(d.sent, m); return true })
	return d
}

func (d *checkInDesk) ask(minutes int) view {
	d.Helper()
	v, err := d.hub.ask("", "fix the tests", "", "", minutes)
	if err != nil {
		d.Fatal(err)
	}
	return v
}

// after moves the clock and is what the phone then fetches.
func (d *checkInDesk) after(wait time.Duration) []string {
	d.now = d.now.Add(wait)
	list, _, _ := d.hub.waiting()
	said := []string{}
	for _, m := range list {
		said = append(said, m["text"].(string))
	}
	return said
}

func (d *checkInDesk) hears(wait time.Duration, want ...string) {
	d.Helper()
	if got := d.after(wait); strings.Join(got, "|") != strings.Join(want, "|") {
		d.Fatalf("heard %q, not %q", got, want)
	}
}

func (d *checkInDesk) phoneHasThem() {
	list, _, _ := d.hub.waiting()
	for _, m := range list {
		d.hub.received([]string{m["id"].(string)})
	}
}

func (d *checkInDesk) says(run, words string) {
	d.Helper()
	if err := d.hub.progress(d.s, run, words); err != nil {
		d.Fatal(err)
	}
}

func TestACheckInPassesOnTheAgentsNewestWord(t *testing.T) {
	d := newCheckInDesk(t)
	v := d.ask(30)
	if v.CheckIns != 30 || d.sent[0].Minutes != 30 {
		t.Fatal(v, d.sent)
	}
	d.says(v.ID, "I found three failing tests.")
	d.hears(25 * time.Minute)
	d.says(v.ID, "Two of the three are fixed.")
	d.hears(5*time.Minute, "app, after 30 minutes: Two of the three are fixed.")
	d.phoneHasThem()
	// The next is due 30 minutes on, and says how old the word is.
	d.says(v.ID, "All three are fixed.")
	d.hears(29 * time.Minute)
	d.hears(time.Minute, "app, after 1 hour. 30 minutes ago it said: All three are fixed.")
	if len(d.sent) != 1 {
		t.Error("the agent was asked although it had spoken", d.sent)
	}
}

func TestAnAgentThatSaidNothingIsAskedFirst(t *testing.T) {
	d := newCheckInDesk(t)
	v := d.ask(30)
	d.hears(30 * time.Minute)
	if last := d.sent[len(d.sent)-1]; last.Type != "checkin" || last.Run != v.ID {
		t.Fatal(d.sent)
	}
	d.hears(30 * time.Second)
	if len(d.sent) != 2 {
		t.Fatal("asked twice", d.sent)
	}
	d.hears(time.Minute, "app, after 31 minutes: no news yet.")
	d.phoneHasThem()
	d.hears(30 * time.Minute)
	d.says(v.ID, "Nearly there.")
	d.hears(30*time.Second, "app, after 1 hour 2 minutes: Nearly there.")
	d.phoneHasThem()
	d.hears(30 * time.Minute)
	d.hears(2*time.Minute, "app, after 1 hour 34 minutes: no news since the last check-in.")
}

func TestAPhoneOutOfReachFindsOneCheckInAndThenTheAnswer(t *testing.T) {
	d := newCheckInDesk(t)
	v := d.ask(30)
	for range 6 {
		d.now = d.now.Add(29 * time.Minute)
		d.says(v.ID, "Still going.")
	}
	d.hears(0, "app, after 2 hours 54 minutes: Still going.")
	d.says(v.ID, "One left.")
	d.hears(31*time.Minute, "app, after 3 hours 25 minutes. 31 minutes ago it said: One left.")
	if err := d.hub.answered(d.s, v.ID, "All fixed."); err != nil {
		t.Fatal(err)
	}
	// The answer takes the check-in's place, and waits for a phone that comes back the same day.
	d.hears(20 * time.Hour)
	_, _, runs := d.hub.waiting()
	if len(runs) != 1 || runs[0]["id"] != v.ID || runs[0]["text"] != "fix the tests" || runs[0]["checkInMinutes"] != 30 {
		t.Fatal(runs)
	}
	for range 2 {
		if v, err := d.hub.look(v.ID); err != nil || v.Result["summary"] != "All fixed." {
			t.Fatal(v, err)
		}
	}
	if _, _, runs := d.hub.waiting(); len(runs) != 0 {
		t.Fatal("offered again", runs)
	}
	d.now = d.now.Add(keepRunFor + time.Second)
	if _, err := d.hub.look(v.ID); err != errNoRun {
		t.Fatal("kept too long")
	}
}

func TestALongTaskIsNotGivenUpOnWhileItWaitsOrTalks(t *testing.T) {
	d := newCheckInDesk(t)
	v := d.ask(60)
	d.hub.prompted(d.s, "abcde", approval{Spoken: "Run this command: go test"})
	d.hears(5*time.Hour, "app, after 5 hours: it is waiting for you to approve something.")
	if v, _ := d.hub.look(v.ID); v.Status != "awaiting_input" {
		t.Fatal(v)
	}
	if err := d.hub.decide(v.ID, "abcde", "", true); err != nil {
		t.Fatal(err)
	}
	d.phoneHasThem()
	d.now = d.now.Add(3*time.Hour + time.Second)
	if v, _ := d.hub.look(v.ID); v.Status != "failed" || !strings.Contains(v.Result["error"].(string), "for 3 hours") {
		t.Fatal(v)
	}
}

func TestStoppingEndsTheCheckIns(t *testing.T) {
	d := newCheckInDesk(t)
	v := d.ask(5)
	d.says(v.ID, "Started.")
	d.after(5 * time.Minute)
	if err := d.hub.cancel(v.ID); err != nil {
		t.Fatal(err)
	}
	d.hears(time.Hour)
	if _, _, runs := d.hub.waiting(); len(runs) != 0 {
		t.Fatal(runs)
	}
	if d.hub.progress(d.s, v.ID, "Still here.") == nil {
		t.Error("an update was taken for a question that is over")
	}
}

func TestCheckInsNobodyAskedForOrThatCannotBe(t *testing.T) {
	d := newCheckInDesk(t)
	for _, minutes := range []int{-1, 1, 4, 241, 1 << 62} {
		if _, err := d.hub.ask("", "hi", "", "", minutes); err != errBadCheckIn {
			t.Error(minutes, err)
		}
	}
	v := d.ask(0)
	if v.CheckIns != 0 || d.hub.progress(d.s, v.ID, "Started.") == nil {
		t.Error("check-ins that weren't asked for")
	}
	d.hears(50 * time.Minute)
	if _, _, runs := d.hub.waiting(); len(runs) != 0 {
		t.Error(runs)
	}
	d = newCheckInDesk(t)
	v = d.ask(5)
	for _, words := range []string{"", " \u200b", strings.Repeat("a", maxProgressRunes+1)} {
		if d.hub.progress(d.s, v.ID, words) == nil {
			t.Error(len(words))
		}
	}
}

// The longest name, times and note still fit what the phone shows and says.
func TestTheLongestCheckInFits(t *testing.T) {
	d := &checkInDesk{T: t, now: time.Now()}
	d.hub = newHub(func() time.Time { return d.now })
	d.s, _ = d.hub.join("Claude Code", "", "/work/"+strings.Repeat("n", 80), func(toSession) bool { return true })
	v := d.ask(5)
	d.now = d.now.Add(22 * time.Hour)
	d.says(v.ID, strings.Repeat("a", maxProgressRunes))
	if got := d.after(59 * time.Minute); len(got) != 1 || len([]rune(got[0])) > maxMessageRunes {
		t.Fatal(got)
	}
}

func TestClaudeCodeIsToldAboutCheckInsAndGivesThem(t *testing.T) {
	s, h, web := startDesk(t)
	c := openSession(t, s, h, "/work/app")
	code, run := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "fix the tests", "checkInMinutes": 30}, "")
	if code != 200 || run["checkInMinutes"] != 30.0 {
		t.Fatal(code, run)
	}
	meta := c.next()["params"].(map[string]any)["meta"].(map[string]any)
	if meta["check_in_minutes"] != "30" || meta["run_id"] != run["id"] {
		t.Fatal(meta)
	}
	c.write(map[string]any{"jsonrpc": "2.0", "id": 9, "method": "tools/call",
		"params": map[string]any{"name": "progress", "arguments": map[string]any{"run_id": run["id"], "text": "One is fixed."}}})
	if r := c.next()["result"].(map[string]any); r["isError"] == true {
		t.Fatal(r)
	}
	_, body := phone(t, s, web, "GET", "/v1/messages", nil, "")
	if runs := body["runs"].([]any); len(runs) != 1 || runs[0].(map[string]any)["session"] != "app" {
		t.Fatal(body)
	}
	if words, ok := c.reply(run["id"].(string), "All fixed."); !ok {
		t.Fatal(words)
	}
	if code, body := phone(t, s, web, "POST", "/v1/runs", map[string]any{"prompt": "hi", "checkInMinutes": 2}, ""); code != 400 || body["error"] != "bad_check_in" {
		t.Fatal(code, body)
	}
}

func TestCodexSaysHowItIsGoing(t *testing.T) {
	d := startCodex(t)
	note := func(run string) string {
		d.hub.mu.Lock()
		defer d.hub.mu.Unlock()
		return d.hub.runs[run].checks.note
	}
	d.model.held = make(chan struct{})
	run := d.ask("SLOW STEP", map[string]any{"checkInMinutes": 30})
	until(t, func() bool { d.model.mu.Lock(); defer d.model.mu.Unlock(); return len(d.model.heard) > 0 })
	// Due with nothing said: Codex is asked in the middle of its work.
	d.hub.mu.Lock()
	d.hub.runs[run].checks.due = time.Now()
	d.hub.checkIn()
	d.hub.mu.Unlock()
	time.Sleep(500 * time.Millisecond)
	close(d.model.held)
	if m := d.reaches(run, "completed"); m["result"].(map[string]any)["summary"] != "There are two files." {
		t.Fatal(m)
	}
	if got := note(run); got == "" {
		t.Error("nothing was heard while it worked")
	}
	d.model.mu.Lock()
	defer d.model.mu.Unlock()
	all := strings.Join(d.model.heard, "\n")
	if !strings.Contains(all, "how it goes while you work") || !strings.Contains(all, "due to hear how this is going") {
		t.Error(all)
	}
}
