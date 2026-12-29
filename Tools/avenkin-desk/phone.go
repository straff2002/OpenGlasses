package main

import (
	"net/url"
	"os"
	"time"
)

// When the paired phone was last heard from, for the menu. The phone calls when it has something to say
// and to fetch what waits for it; nothing stays open between, so this is all there is to know.

const (
	// The phone asks for messages every half minute while Avenkin is in use.
	phoneIsHere   = 90 * time.Second
	notePhoneEach = 5 * time.Second

	// The name its owner gave themselves in Avenkin, when they gave one. Written as in a web address, so
	// any alphabet fits.
	ownerHeader = "Avenkin-Owner"
)

// heardPhone notes a call that had the phone's key, and whose phone it is. The time is the file's own, so
// it outlasts a restart.
func (s *Store) heardPhone(owner string) {
	if name, err := url.PathUnescape(owner); err == nil {
		owner = cleanLine(name, maxNameRunes)
	} else {
		owner = ""
	}
	if s.now().Sub(s.phoneHeard()) < notePhoneEach && owner == s.phoneOwner() {
		return
	}
	path := s.path("phone")
	if err := writePrivate(path, []byte(owner)); err == nil {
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

func (s *Store) phoneOwner() string {
	name, _ := os.ReadFile(s.path("phone"))
	return string(name)
}

// phoneLine is what the menu says of the phone, and whether it is here now.
func phoneLine(owner string, heard, now time.Time) (string, bool) {
	heard, now = heard.Local(), now.Local()
	phone := "Phone"
	if owner != "" {
		phone = owner + "'s phone"
	}
	switch {
	case heard.IsZero():
		return "Ready for your phone", false
	case now.Sub(heard) < phoneIsHere:
		return phone + " connected", true
	case heard.Format(time.DateOnly) == now.Format(time.DateOnly):
		return phone + ", last here at " + heard.Format("15:04"), false
	}
	return phone + ", last here on " + heard.Format("2 January"), false
}
