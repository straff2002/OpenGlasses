package main

import (
	"net/http/httptest"
	"testing"
	"time"
)

func TestTheMenuSaysWhenThePhoneWasHere(t *testing.T) {
	s := testStore(t)
	now := time.Now()
	s.now = func() time.Time { return now }
	token, _ := s.Token()
	h := (&receiver{store: s, token: s.Token}).handler()
	line := func() string { says, _ := phoneLine(s.phoneOwner(), s.phoneHeard(), now); return says }
	now = now.Add(time.Second)

	post(h, "wrong", "192.168.1.9:5000", map[string]any{}, nil)
	if got := line(); got != "Ready for your phone" {
		t.Fatal("a stranger counted as the phone:", got)
	}
	post(h, token, "192.168.1.9:5000", map[string]any{}, nil)
	if got := line(); got != "Phone connected" {
		t.Fatal(got)
	}
	call := func(owner string) {
		req := httptest.NewRequest("GET", "/v1/hello", nil)
		req.RemoteAddr = "192.168.1.9:5000"
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set(ownerHeader, owner)
		h.ServeHTTP(httptest.NewRecorder(), req)
	}
	for owner, want := range map[string]string{"Zo%C3%AB": "Zoë's phone connected", "A%0AB": "A B's phone connected",
		"%zz": "Phone connected", "": "Phone connected"} {
		if call(owner); line() != want {
			t.Errorf("%q: %q", owner, line())
		}
	}
	// Opened again: it still knows.
	again, err := openStore(s.dir)
	if err != nil || again.phoneHeard().IsZero() {
		t.Fatal(err)
	}
	if _, err := s.NewToken(); err != nil {
		t.Fatal(err)
	}
	post(h, token, "192.168.1.9:5000", map[string]any{}, nil)
	if got := line(); got != "Ready for your phone" {
		t.Fatal("a phone that is shut out still shows:", got)
	}

	at := time.Date(2026, 12, 29, 16, 34, 0, 0, time.Local)
	for after, want := range map[time.Duration]string{time.Minute: "Phone connected",
		time.Hour: "Phone, last here at 16:34", 24 * time.Hour: "Phone, last here on 29 December"} {
		if got, here := phoneLine("", at, at.Add(after)); got != want || here != (after == time.Minute) {
			t.Error(got)
		}
	}
}
