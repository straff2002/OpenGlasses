package main

import (
	"errors"
	"fmt"
	"time"
)

// Check-ins: a question asked with "and check in every 30 minutes". The agent says what it has done as it
// goes; this program keeps the time and leaves the newest word for the phone when a check-in is due.
//
// Nothing runs on a timer. A check-in can only reach the phone when the phone calls, so whether one is due
// is settled then, and after three hours out of reach there is one waiting, not six.

const (
	minCheckIn = 5 // minutes
	maxCheckIn = 240
	// The phone shows and says 300 characters, with the session's name and the times in front of the note.
	maxProgressRunes = 200
	// From this age on, a check-in says how old the agent's word is.
	oldNote = 10 * time.Minute
	// How long the agent has to answer "how is it going?" before the check-in says there is no news.
	checkInGrace = 90 * time.Second
	// How a question with check-ins ended is kept this long for a phone that is out of reach.
	keepUnheardFor = 24 * time.Hour
)

var errBadCheckIn = errors.New("bad_check_in")

// checkIns is what a question keeps for its check-ins.
type checkIns struct {
	every   time.Duration
	text    string // the question, for a phone that was restarted meanwhile
	started time.Time
	due     time.Time
	// note is what the agent said last; empty once a check-in has passed it on.
	note   string
	noteAt time.Time
	asked  time.Time // when the agent was asked how it is going, for the check-in now due
	// heard is that the phone has read how the question ended.
	heard bool
}

func newCheckIns(minutes int, text string, now time.Time) (*checkIns, error) {
	if minutes == 0 {
		return nil, nil
	}
	if minutes < minCheckIn || minutes > maxCheckIn {
		return nil, errBadCheckIn
	}
	every := time.Duration(minutes) * time.Minute
	return &checkIns{every: every, text: text, started: now, due: now.Add(every)}, nil
}

// quietLimit is how long the agent may say nothing before the question is given up: longer than usual,
// since the person expects this one to take a while.
func (c *checkIns) quietLimit() time.Duration { return max(3*time.Hour, 2*c.every) }

// progress is the agent's word on how it is going. The error is for the agent to read.
func (h *hub) progress(s *session, run, text string) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	if s.run == nil || s.run.id != run {
		return errors.New("that question is no longer open, so the person won't hear this")
	}
	if s.run.checks == nil {
		return errors.New("the user didn't ask for check-ins on this one. Answer with reply when you have the answer")
	}
	text = cleanBlock(text)
	if text == "" {
		return errors.New("the update was empty")
	}
	if r := []rune(text); len(r) > maxProgressRunes {
		return fmt.Errorf("an update is spoken aloud and may be at most %d characters. Send a shorter one", maxProgressRunes)
	}
	s.run.checks.note, s.run.checks.noteAt = text, h.now()
	s.run.touched = h.now()
	return nil
}

// checkIn leaves a message for each check-in that is due. The caller holds the lock.
func (h *hub) checkIn() {
	now := h.now()
	for _, s := range h.sessions {
		q := s.run
		if q == nil || q.checks == nil || now.Before(q.checks.due) {
			continue
		}
		c := q.checks
		news := ": " + c.note
		if now.Sub(c.noteAt) >= oldNote {
			news = fmt.Sprintf(". %s it said: %s", age(now.Sub(c.noteAt)), c.note)
		}
		switch {
		case len(q.prompts) > 0:
			news = ": it is waiting for you to approve something."
		case c.note == "" && c.asked.IsZero():
			c.asked = now
			s.send(toSession{Type: "checkin", Run: q.id})
			continue
		case c.note == "" && now.Sub(c.asked) < checkInGrace:
			continue
		case c.note == "":
			news = ": no news since the last check-in."
			if c.due.Equal(c.started.Add(c.every)) {
				news = ": no news yet."
			}
		}
		h.dropCheckIns(q.id)
		h.keepMessage(message{ID: newID(), Run: q.id, At: now,
			Text: fmt.Sprintf("%s, after %s%s", q.session, length(now.Sub(c.started)), news)})
		c.note, c.asked, c.due = "", time.Time{}, now.Add(c.every)
	}
}

// dropCheckIns forgets a check-in the phone hasn't had: a newer one, or the answer, takes its place.
func (h *hub) dropCheckIns(run string) {
	var left []message
	for _, m := range h.messages {
		if m.Run != run {
			left = append(left, m)
		}
	}
	h.messages = left
}

// followed are the questions with check-ins that are open, or ended without the phone reading how. A phone
// that lost touch, or was restarted, takes them up again from this.
func (h *hub) followed() []map[string]any {
	list := []map[string]any{}
	for _, q := range h.runs {
		if q.checks != nil && !(q.over() && q.checks.heard) {
			list = append(list, map[string]any{"id": q.id, "session": q.session, "text": q.checks.text,
				"checkInMinutes": int(q.checks.every.Minutes()),
				"ageSeconds":     max(0, int(h.now().Sub(q.checks.started).Seconds()))})
		}
	}
	return list
}

// length is a time as it is said: "35 minutes", "1 hour", "2 hours 10 minutes".
func length(d time.Duration) string {
	count := func(n int, unit string) string {
		if n == 1 {
			return "1 " + unit
		}
		return fmt.Sprintf("%d %ss", n, unit)
	}
	hours, minutes := int(d.Hours()), int(d.Minutes())%60
	switch {
	case hours == 0:
		return count(minutes, "minute")
	case minutes == 0:
		return count(hours, "hour")
	}
	return count(hours, "hour") + " " + count(minutes, "minute")
}
