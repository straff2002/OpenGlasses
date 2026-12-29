package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"
)

func pairWith(h http.Handler, body any, change func(*http.Request)) (int, map[string]any) {
	data, _ := json.Marshal(body)
	req := httptest.NewRequest("POST", "/v1/pair", bytes.NewReader(data))
	req.RemoteAddr = "192.168.1.9:5000"
	if change != nil {
		change(req)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	var m map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &m)
	return w.Code, m
}

// calls says hello with a key, and returns what the answer was.
func calls(h http.Handler, key, owner string) int {
	req := httptest.NewRequest("GET", "/v1/hello", nil)
	req.RemoteAddr = "192.168.1.9:5000"
	req.Header.Set("Authorization", "Bearer "+key)
	req.Header.Set(ownerHeader, owner)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	return w.Code
}

// pairs makes a code and swaps it for a key, as a phone does.
func pairs(t *testing.T, s *Store, h http.Handler, owner, device string) string {
	t.Helper()
	secret, err := s.newCode()
	if err != nil {
		t.Fatal(err)
	}
	code, m := pairWith(h, map[string]any{"code": secret, "owner": owner, "device": device}, nil)
	if code != 200 || m["ok"] != true {
		t.Fatal(code, m)
	}
	return m["key"].(string)
}

func readyStore(t *testing.T) (*Store, http.Handler) {
	t.Helper()
	s := testStore(t)
	if first, upgraded, err := s.readyPhones(); err != nil || !first || upgraded {
		t.Fatal(first, upgraded, err)
	}
	return s, (&receiver{store: s, name: "Air", hub: newHub(time.Now)}).handler()
}

func TestACodeIsSwappedOnceForAKeyOfThePhonesOwn(t *testing.T) {
	s := testStore(t)
	if _, _, err := s.readyPhones(); err != nil {
		t.Fatal(err)
	}
	said := ""
	h := (&receiver{store: s, name: "Air", paired: func(name string) { said = name }}).handler()
	secret, _ := s.newCode()
	body := map[string]any{"code": secret, "owner": "Zoë\u202e"}

	for _, wrong := range []string{"", "nope", hashOf(secret), secret + "x"} {
		if code, m := pairWith(h, map[string]any{"code": wrong}, nil); code != 403 || m["error"] != "wrong_code" || m["ok"] != false {
			t.Fatal(wrong, code, m)
		}
	}
	code, m := pairWith(h, body, nil) // the wrong ones didn't cancel it
	key, _ := m["key"].(string)
	if code != 200 || m["ok"] != true || m["name"] != "Air" || !regexp.MustCompile(`^[0-9a-f]{16}\.[0-9A-Za-z_-]{43}$`).MatchString(key) {
		t.Fatal(code, m)
	}
	if said != "Zoë's phone" {
		t.Error(said)
	}
	if calls(h, key, "") != 200 {
		t.Error("the key doesn't work")
	}
	if code, m := pairWith(h, body, nil); code != 403 || m["error"] != "wrong_code" {
		t.Error("the code worked twice", code, m)
	}

	secret2, _ := s.newCode()
	_ = filepath.WalkDir(s.dir, func(path string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		data, _ := os.ReadFile(path)
		for _, hidden := range []string{key, key[17:], secret, secret2} {
			if bytes.Contains(data, []byte(hidden)) {
				t.Error("a secret is written in", path)
			}
		}
		return nil
	})
}

func TestACodeRunsOutAndANewOneReplacesIt(t *testing.T) {
	s, h := readyStore(t)
	now := time.Now()
	s.now = func() time.Time { return now }
	try := func(secret string) int { code, _ := pairWith(h, map[string]any{"code": secret}, nil); return code }

	late, _ := s.newCode()
	now = now.Add(codeLasts)
	if try(late) != 403 {
		t.Error("a code worked after ten minutes")
	}
	first, _ := s.newCode()
	second, _ := s.newCode()
	now = now.Add(codeLasts - time.Second)
	if try(first) != 403 || try(second) != 200 {
		t.Error("only the newest code may work, until its time is up")
	}
}

func TestACodeSentManyTimesAtOnceGivesOneKey(t *testing.T) {
	s, h := readyStore(t)
	secret, _ := s.newCode()
	var all sync.WaitGroup
	var mu sync.Mutex
	got := map[int]int{}
	for range 50 {
		all.Add(1)
		go func() {
			defer all.Done()
			code, _ := pairWith(h, map[string]any{"code": secret}, nil)
			mu.Lock()
			got[code]++
			mu.Unlock()
		}()
	}
	all.Wait()
	if got[200] != 1 || got[403] != 49 || len(s.phones()) != 1 {
		t.Fatal(got, len(s.phones()))
	}
}

func TestOnlyPairingAnswersWithoutAKey(t *testing.T) {
	s := testStore(t)
	r := &receiver{store: s, hub: newHub(time.Now)}
	h := r.handler()
	patterns := r.addresses().patterns
	if len(patterns) < 10 {
		t.Fatal("not every address is in the list", patterns)
	}
	call := func(method, path string) int {
		req := httptest.NewRequest(method, path, strings.NewReader("{}"))
		req.RemoteAddr = "192.168.1.9:5000"
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		return w.Code
	}
	for _, p := range patterns {
		method, path, _ := strings.Cut(strings.ReplaceAll(p, "{id}", "x"), " ")
		if open := call(method, path) != 401; open != (p == "POST /v1/pair") {
			t.Error(p, "answers without a key:", open)
		}
	}
	for _, near := range []string{"GET /v1/pair", "PUT /v1/pair", "POST /v1/pair/", "POST /v1//pair", "POST /v1/pair/../hello", "POST /v1%2Fpair", "POST /v1/%70air"} {
		method, path, _ := strings.Cut(near, " ")
		if code := call(method, path); code != 401 {
			t.Error(near, code)
		}
	}

	secret, _ := s.newCode()
	for name, change := range map[string]func(*http.Request){
		"a public address": func(r *http.Request) { r.RemoteAddr = "8.8.8.8:1" },
		"a web page":       func(r *http.Request) { r.Header.Set("Origin", "https://example.com") },
	} {
		if code, m := pairWith(h, map[string]any{"code": secret}, change); code != 403 || m["error"] != "not_allowed" {
			t.Error(name, code, m)
		}
	}
	if code, m := pairWith(h, "words", nil); code != 400 || m["error"] != "bad_request" {
		t.Error(code, m)
	}
	if code, _ := pairWith(h, map[string]any{"code": strings.Repeat("a", maxPairBytes)}, nil); code != 413 {
		t.Error("too large", code)
	}
	if len(s.phones()) != 0 {
		t.Error("somebody paired")
	}
}

func TestRemovingOnePhoneLeavesTheOther(t *testing.T) {
	s, h := readyStore(t)
	mine, theirs, third := pairs(t, s, h, "Zoë", "iPhone"), pairs(t, s, h, "Max", ""), pairs(t, s, h, "", "")
	if mine == theirs || calls(h, mine, "") != 200 || calls(h, theirs, "") != 200 {
		t.Fatal("two phones, two keys")
	}
	// A phone that is waiting for an answer as it is removed doesn't get one.
	req := httptest.NewRequest("GET", "/v1/messages", nil)
	req.RemoteAddr = "192.168.1.9:5000"
	req.Header.Set("Authorization", "Bearer "+mine)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	var now map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &now)
	req.URL.RawQuery = "wait=1&since=" + now["change"].(string)
	w = httptest.NewRecorder()
	waited := make(chan struct{})
	go func() { h.ServeHTTP(w, req); close(waited) }()
	time.Sleep(200 * time.Millisecond)
	if err := s.removePhone(mine[:16]); err != nil {
		t.Fatal(err)
	}
	if <-waited; w.Code != 401 {
		t.Error("a removed phone was still answered", w.Code, w.Body)
	}
	if calls(h, mine, "") != 401 || calls(h, theirs, "") != 200 {
		t.Error("the wrong one is shut out")
	}
	// Behind the receiver's back, as another program would.
	if err := os.Remove(s.phoneFile(theirs[:16] + ".json")); err != nil {
		t.Fatal(err)
	}
	if calls(h, theirs, "") != 401 || calls(h, third, "") != 200 {
		t.Error("the file is gone and the phone isn't")
	}
	s.phones()
	if _, err := os.Stat(s.phoneFile(theirs[:16] + ".heard")); !os.IsNotExist(err) {
		t.Error("a leftover file stays", err)
	}
}

func TestAKeyCannotNameAFileElsewhere(t *testing.T) {
	s, h := readyStore(t)
	good := pairs(t, s, h, "", "")
	secret := good[16:]
	ids := []string{"../x", "/", "..", "", "a\x00b", strings.ToUpper("abcdefabcdefabcd"), good[:15], good[:16] + "0", good[:16] + "\n", "../phones/" + good[:16]}
	for _, id := range ids {
		key := id + secret
		// Even with a record there that fits the key.
		record, _ := json.Marshal(pairedPhone{ID: id, Hash: hashOf(key)})
		if !strings.Contains(id, "\x00") && len(id) < 16 {
			_ = os.WriteFile(s.phoneFile(id+".json"), record, 0o600)
		}
		before := files(t, s.dir)
		if code := calls(h, key, "Zoë"); code != 401 {
			t.Errorf("%q: %d", id, code)
		}
		if after := files(t, s.dir); after != before {
			t.Errorf("%q changed the files:\n%s\n%s", id, before, after)
		}
	}
	for _, key := range []string{"", ".", good[:16], good[:16] + ".", good[17:], good + "x", nobodysHash} {
		if code := calls(h, key, ""); code != 401 {
			t.Errorf("%q: %d", key, code)
		}
	}
}

func TestAKeyIsOnlyReadFromItsOwnHeaderForm(t *testing.T) {
	s, h := readyStore(t)
	key := pairs(t, s, h, "", "")
	for _, header := range []string{key, "bearer " + key, "Basic " + key, "Bearer  " + key, " Bearer " + key} {
		req := httptest.NewRequest("GET", "/v1/hello", nil)
		req.RemoteAddr = "192.168.1.9:5000"
		req.Header.Set("Authorization", header)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		if w.Code != 401 {
			t.Errorf("%q: %d", header, w.Code)
		}
	}
	if code := calls(h, key, ""); code != 200 {
		t.Error(code)
	}
}

func files(t *testing.T, dir string) string {
	t.Helper()
	var list []string
	_ = filepath.WalkDir(dir, func(path string, d os.DirEntry, err error) error {
		if err == nil {
			list = append(list, path)
		}
		return nil
	})
	return strings.Join(list, "\n")
}

// oldStore is as a version before 0.6.0 left it, with a phone that was here at a time.
func oldStore(t *testing.T, heard time.Time) (*Store, string) {
	t.Helper()
	s, key := testStore(t), newSecret(32)
	for name, words := range map[string]string{"token": key + "\n", "phone": "Zoë"} {
		if err := os.WriteFile(s.path(name), []byte(words), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Chtimes(s.path("phone"), heard, heard); err != nil {
		t.Fatal(err)
	}
	return s, key
}

func TestAPhoneWithTheOldKeyWorksUntilOnePairsTheNewWay(t *testing.T) {
	heard := time.Now().Add(-48 * time.Hour).Truncate(time.Second)
	s, old := oldStore(t, heard)
	if first, upgraded, err := s.readyPhones(); err != nil || first || !upgraded {
		t.Fatal(first, upgraded, err)
	}
	if first, upgraded, err := s.readyPhones(); err != nil || first || upgraded {
		t.Fatal("it is said only once", first, upgraded, err)
	}
	for _, name := range []string{"token", "phone"} {
		if _, err := os.Stat(s.path(name)); !os.IsNotExist(err) {
			t.Error(name, "is still there")
		}
	}
	list := s.phones()
	if len(list) != 1 || !list[0].Old || list[0].owner != "Zoë" || !list[0].heard.Equal(heard) {
		t.Fatalf("%+v", list)
	}
	if got := pairedLine(list[0], time.Now()); got != "Phone paired with an old code" {
		t.Error(got)
	}
	h := (&receiver{store: s}).handler()
	if calls(h, old, "") != 200 || calls(h, old+"x", "") != 401 || calls(h, list[0].ID+"."+old, "") != 401 {
		t.Error("the old key, and only that, works for now")
	}
	key := pairs(t, s, h, "", "")
	if calls(h, old, "") != 401 || calls(h, key, "") != 200 || len(s.phones()) != 1 {
		t.Error("the old key outlived the new one")
	}
}

func TestAnUpgradeCutOffHalfWayMakesOnePhone(t *testing.T) {
	s, old := oldStore(t, time.Now())
	if _, _, err := s.readyPhones(); err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(s.path("token"), []byte(old), 0o600)
	if _, _, err := s.readyPhones(); err != nil || len(s.phones()) != 1 {
		t.Fatal(err, s.phones())
	}
}

func TestTheEleventhPhoneIsRefusedAndTheCodeStillWorks(t *testing.T) {
	s, h := readyStore(t)
	for range maxPhones {
		pairs(t, s, h, "", "")
	}
	secret, _ := s.newCode()
	body := map[string]any{"code": secret}
	if code, m := pairWith(h, body, nil); code != 403 || m["error"] != "too_many_phones" {
		t.Fatal(code, m)
	}
	if err := s.removePhone(s.phones()[3].ID); err != nil {
		t.Fatal(err)
	}
	if code, m := pairWith(h, body, nil); code != 200 {
		t.Fatal(code, m)
	}
}

func TestTheMenuSaysWhenEachPhoneWasHere(t *testing.T) {
	s, h := readyStore(t)
	at := time.Date(2026, 12, 29, 16, 34, 0, 0, time.Local)
	now := at
	s.now = func() time.Time { return now }
	top := func() string { says, _ := topLine(s.phones(), now); return says }
	if calls(h, "wrong", "") != 401 || top() != "Ready for your phone" {
		t.Fatal("a stranger counted as a phone:", top())
	}
	pad := pairs(t, s, h, "Zoë", "iPad")
	now = now.Add(time.Second)
	phone := pairs(t, s, h, "Zoë", "iPhone")
	if top() != "Zoë's iPhone connected" {
		t.Error(top())
	}
	now = now.Add(time.Hour)
	calls(h, pad, "Zo%C3%AB")
	if top() != "Zoë's iPad connected" {
		t.Error(top())
	}
	list := s.phones()
	if a, b := pairedLine(list[0], now), pairedLine(list[1], now); a != "Zoë's iPad connected" || b != "Zoë's iPhone, last here at 16:34" {
		t.Error(a, b)
	}
	if got := pairedWhen(list[0]); got != "Paired on 29 December at 16:34" {
		t.Error(got)
	}
	for _, c := range []struct{ owner, want string }{{"A%0AB", "A B's iPhone connected"}, {"%zz", "iPhone connected"}, {"", "iPhone connected"}} {
		now = now.Add(time.Second)
		if calls(h, phone, c.owner); top() != c.want {
			t.Errorf("%q: %q", c.owner, top())
		}
	}
	// Opened again: it still knows.
	again, err := openStore(s.dir)
	if err != nil || len(again.phones()) != 2 || again.phones()[0].owner != "Zoë" {
		t.Fatal(err)
	}
	if err := s.removeAllPhones(); err != nil {
		t.Fatal(err)
	}
	if calls(h, phone, ""); top() != "Ready for your phone" {
		t.Error("a phone that is shut out still shows:", top())
	}

	for after, want := range map[time.Duration]string{time.Minute: "Phone connected",
		time.Hour: "Phone, last here at 17:34", 24 * time.Hour: "Phone, last here on 29 December"} {
		heard := at
		if after == time.Hour {
			heard = at.Add(time.Hour)
		}
		if got, here := phoneLine("Phone", heard, heard.Add(after)); got != want || here != (after == time.Minute) {
			t.Error(got)
		}
	}
}

func TestADeviceIsCalledByItsOwnWord(t *testing.T) {
	s, h := readyStore(t)
	for i, c := range []struct{ owner, device, want string }{
		{"Zoë", "iPad", "Zoë's iPad"},
		{"", "iPad", "iPad"},
		{"Zoë", "", "Zoë's phone"},
		{"", " \u200b\n", "Phone"},
		{"", "i\u202ePa\x1bd\n Pro", "iPad Pro"},
		{"", strings.Repeat("é", 20), strings.Repeat("é", 20)},
		{"", strings.Repeat("é", 21), strings.Repeat("é", 20)},
	} {
		pairs(t, s, h, c.owner, c.device)
		if list := s.phones(); list[len(list)-1].name() != c.want || len(list) != i+1 {
			t.Errorf("%q %q: %q", c.owner, c.device, list[len(list)-1].name())
		}
	}
	for name, want := range map[string]string{"Phone": "A phone", "iPad": "An iPad", "Tablet": "A Tablet", "Zoë's iPad": "Zoë's iPad"} {
		title, message := pairedNotice(name)
		if title != "A phone was paired" || !strings.HasPrefix(message, want+" can now reach this computer.") {
			t.Error(title, message)
		}
	}
}

func TestTheMenusCodeIsAlwaysOneThatWorks(t *testing.T) {
	s, h := readyStore(t)
	now := time.Now()
	s.now = func() time.Time { return now }
	drawn, made := "", 0
	c := &shownCode{store: s, draw: func(code string) error { drawn = code; return nil },
		make: func() (oneTimeCode, error) {
			made++
			secret, err := s.newCode()
			return oneTimeCode{secret, secret}, err
		}}
	tick := func(moved bool, wantMade int, wantElsewhere bool) {
		t.Helper()
		elsewhere, err := c.refresh(moved)
		if err != nil || made != wantMade || elsewhere != wantElsewhere {
			t.Fatal(err, made, elsewhere)
		}
		if !elsewhere && !s.codeFits(drawn) {
			t.Fatal("the code in the menu doesn't work")
		}
	}
	tick(false, 1, false)
	now = now.Add(codeLasts - codeNearlyOver)
	tick(false, 1, false)
	now = now.Add(time.Second)
	tick(false, 2, false) // about to run out
	tick(true, 3, false)  // new addresses
	if code, _ := pairWith(h, map[string]any{"code": drawn}, nil); code != 200 {
		t.Fatal(code)
	}
	tick(false, 4, false) // used

	other, _ := s.newCode() // `avenkin-desk pair` in a terminal
	tick(true, 4, true)
	if !s.codeFits(other) {
		t.Fatal("the terminal's code was replaced")
	}
	if text, err := c.copy(); err != nil || made != 5 || text != drawn || !s.codeFits(text) {
		t.Fatal(text, err, made)
	}
	if _, _ = c.copy(); made != 5 {
		t.Error("a good code was replaced")
	}
	_, _ = s.newCode()
	tick(false, 5, true)
	now = now.Add(codeLasts)
	tick(false, 6, false) // the terminal's ran out
	c.forget()
	if _, live := s.pending(); live {
		t.Error("the menu's code outlives the menu")
	}
	other, _ = s.newCode()
	if c.forget(); !s.codeFits(other) {
		t.Error("closing the menu cancelled a code in a terminal")
	}
}

func TestPhonesAreListedAndRemovedAtAPrompt(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("AVENKIN_DESK_DIR", dir)
	command := func(args ...string) (string, error) {
		var out bytes.Buffer
		err := run(args, strings.NewReader(""), &out)
		return out.String(), err
	}
	if said, err := command("phones"); err != nil || said != "No phone is paired.\n" {
		t.Fatal(said, err)
	}
	s, _ := openStore(dir)
	h := (&receiver{store: s}).handler()
	pad, phone := pairs(t, s, h, "Zoë", "iPad"), pairs(t, s, h, "", "")
	said, err := command("phones")
	if lines := strings.Split(said, "\n"); err != nil || len(lines) != 3 ||
		!regexp.MustCompile(`^1\. Zoë's iPad, paired on \d+ \w+ \d{4} at \d\d:\d\d, connected$`).MatchString(lines[0]) ||
		!strings.HasPrefix(lines[1], "2. Phone, paired on ") {
		t.Fatal(said, err)
	}
	for _, args := range [][]string{{"phones", "remove", "3"}, {"phones", "remove", "0"}, {"phones", "remove", "x"}, {"phones", "remove"}, {"phones", "nope"}} {
		if _, err := command(args...); err == nil {
			t.Error(args)
		}
	}
	if said, err := command("phones", "remove", "1"); err != nil || !strings.HasPrefix(said, "Removed: Zoë's iPad, ") {
		t.Error(said, err)
	}
	if calls(h, pad, "") != 401 || calls(h, phone, "") != 200 {
		t.Error("the wrong one was removed")
	}
	if said, err := command("phones", "remove", "all"); err != nil || !strings.HasPrefix(said, "Removed: Phone, ") || calls(h, phone, "") != 401 {
		t.Error(said, err)
	}

	if len(ownAddresses()) == 0 {
		t.Skip("no network address to put in a code")
	}
	phone = pairs(t, s, h, "", "")
	said, err = command("pair")
	if err != nil || !strings.Contains(said, "This code works once, in the next ten minutes.") || !strings.Contains(said, "avenkin-desk://pair?") {
		t.Fatal(said, err)
	}
	first, _ := s.pending()
	if calls(h, phone, "") != 200 {
		t.Error("a new code shut out a paired phone")
	}
	if _, err = command("pair", "--new"); err != nil || calls(h, phone, "") != 401 || len(s.phones()) != 0 {
		t.Error("pair --new leaves a phone", err)
	}
	if second, live := s.pending(); !live || second.Hash == first.Hash {
		t.Error("pair --new shows no new code")
	}
}

func TestACommandSaysOnceThatTheOldCodeIsRetiring(t *testing.T) {
	s, _ := oldStore(t, time.Now())
	t.Setenv("AVENKIN_DESK_DIR", s.dir)
	for i := range 2 {
		var out bytes.Buffer
		if err := run([]string{"phones"}, strings.NewReader(""), &out); err != nil {
			t.Fatal(err)
		}
		if strings.Contains(out.String(), upgradeInTerminal) != (i == 0) || !strings.Contains(out.String(), "1. Zoë's phone, paired with an old code, connected") {
			t.Error(i, out.String())
		}
	}
	if err := run([]string{"phones", "remove", "all"}, strings.NewReader(""), io.Discard); err != nil || len(s.phones()) != 0 {
		t.Error(err)
	}
}
