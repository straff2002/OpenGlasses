package main

import (
	"os"
	"time"
)

// When the paired phone was last heard from, for the menu. The phone calls when it has something to say
// and to fetch what waits for it; nothing stays open between, so this is all there is to know.

const (
	// The phone asks for messages every half minute while Avenkin is in use.
	phoneIsHere   = 90 * time.Second
	notePhoneEach = 5 * time.Second
)

// heardPhone notes a call that had the phone's key. The time is the file's own, so it outlasts a restart.
func (s *Store) heardPhone() {
	if s.now().Sub(s.phoneHeard()) < notePhoneEach {
		return
	}
	path := s.path("phone")
	if err := writePrivate(path, nil); err == nil {
		_ = os.Chtimes(path, s.now(), s.now())
	}
}

// phoneHeard is zero when no phone has called with the key there is now: a new key forgets the last one.
func (s *Store) phoneHeard() time.Time {
	heard, err := os.Stat(s.path("phone"))
	if err != nil {
		return time.Time{}
	}
	return heard.ModTime()
}

func phoneLine(heard, now time.Time) string {
	heard, now = heard.Local(), now.Local()
	switch {
	case heard.IsZero():
		return "Ready for your phone"
	case now.Sub(heard) < phoneIsHere:
		return "Phone connected"
	case heard.Format(time.DateOnly) == now.Format(time.DateOnly):
		return "Phone paired, last here at " + heard.Format("15:04")
	}
	return "Phone paired, last here on " + heard.Format("2 January")
}
