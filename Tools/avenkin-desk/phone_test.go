package main

import (
	"testing"
	"time"
)

func TestTheMenuSaysWhenThePhoneWasHere(t *testing.T) {
	s := testStore(t)
	now := time.Now()
	s.now = func() time.Time { return now }
	token, _ := s.Token()
	h := (&receiver{store: s, token: s.Token}).handler()
	line := func() string { return phoneLine(s.phoneHeard(), now) }
	now = now.Add(time.Second)

	post(h, "wrong", "192.168.1.9:5000", map[string]any{}, nil)
	if got := line(); got != "Ready for your phone" {
		t.Fatal("a stranger counted as the phone:", got)
	}
	post(h, token, "192.168.1.9:5000", map[string]any{}, nil)
	if got := line(); got != "Phone connected" {
		t.Fatal(got)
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
		time.Hour: "Phone paired, last here at 16:34", 24 * time.Hour: "Phone paired, last here on 29 December"} {
		if got := phoneLine(at, at.Add(after)); got != want {
			t.Error(got)
		}
	}
}
