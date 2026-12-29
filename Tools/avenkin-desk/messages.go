package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"time"
)

// `avenkin-desk tell`: a script or a person on this computer leaves a short message for the phone.
// The running program holds it until the phone fetches it. The phone can't be called from here.

const (
	maxMessageRunes = 300
	maxMessages     = 20
	keepMessageFor  = 24 * time.Hour
)

type message struct {
	ID   string
	Text string
	At   time.Time
	Run  string // the question a check-in is about
}

// leaveMessage keeps a message for the phone, and returns what to tell whoever sent it. The oldest makes
// room when too many wait: what a script said last is what the person wants to hear.
func (h *hub) leaveMessage(text string) (string, error) {
	text = cleanBlock(text)
	if text == "" {
		return "", errors.New("there was nothing to send")
	}
	if n := len([]rune(text)); n > maxMessageRunes {
		return "", fmt.Errorf("a message is read aloud and may be at most %d characters; this one has %d", maxMessageRunes, n)
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.dropOldMessages()
	h.keepMessage(message{ID: newID(), Text: text, At: h.now()})
	if h.fetched.IsZero() {
		return "Waiting for your phone, which hasn't asked for messages since avenkin-desk started.", nil
	}
	return fmt.Sprintf("Waiting for your phone, which last asked for messages %s.", age(h.now().Sub(h.fetched))), nil
}

func (h *hub) keepMessage(m message) {
	h.messages = append(h.messages, m)
	if extra := len(h.messages) - maxMessages; extra > 0 {
		h.messages = h.messages[extra:]
	}
	h.changed()
}

// waiting is what the phone hasn't said it has, oldest first, the questions not yet answered, and the
// phone's own questions that have check-ins.
func (h *hub) waiting() (messages, questions, runs []map[string]any) {
	messages, questions, runs, _ = h.waitingNow()
	return
}

func (h *hub) waitingNow() (messages, questions, runs []map[string]any, change string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.dropOldMessages()
	h.tidy()
	h.checkIn()
	h.fetched = h.now()
	list := []map[string]any{}
	for _, m := range h.messages {
		// An age, not a time: the two clocks may differ.
		list = append(list, map[string]any{"id": m.ID, "text": m.Text,
			"ageSeconds": max(0, int(h.now().Sub(m.At).Seconds()))})
	}
	return list, h.openAsks(), h.followed(), h.change()
}

// received forgets the messages the phone has. One it doesn't name is offered again.
func (h *hub) received(ids []string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	has := map[string]bool{}
	for _, id := range ids {
		has[id] = true
	}
	var left []message
	for _, m := range h.messages {
		if !has[m.ID] {
			left = append(left, m)
		}
	}
	h.messages = left
}

func (h *hub) dropOldMessages() {
	for len(h.messages) > 0 && h.now().Sub(h.messages[0].At) > keepMessageFor {
		h.messages = h.messages[1:]
	}
}

func (r *receiver) messageRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/messages", func(w http.ResponseWriter, req *http.Request) {
		if !r.held(req) {
			return
		}
		messages, questions, runs, change := r.hub.waitingNow()
		answer(w, http.StatusOK, map[string]any{"ok": true, "messages": messages, "questions": questions, "runs": runs, "change": change})
	})
	mux.HandleFunc("POST /v1/messages/received", func(w http.ResponseWriter, req *http.Request) {
		var body struct {
			IDs []string `json:"ids"`
		}
		if !read(w, req, 16<<10, &body) {
			return
		}
		r.hub.received(body.IDs)
		answer(w, http.StatusOK, map[string]any{"ok": true})
	})
}

// tell hands a message to the program left running. With no words it reads them from a pipe.
func tell(store *Store, words []string, in io.Reader, out io.Writer) error {
	text := strings.Join(words, " ")
	if len(words) == 0 {
		if f, ok := in.(*os.File); ok {
			if info, err := f.Stat(); err == nil && info.Mode()&os.ModeCharDevice != 0 {
				return errors.New(`say what to send, for example: avenkin-desk tell "The build finished"`)
			}
		}
		// Enough to see that it is too long.
		data, err := io.ReadAll(io.LimitReader(in, 64<<10))
		if err != nil {
			return err
		}
		text = string(data)
	}
	c, err := net.DialTimeout("unix", store.linkPath(), 2*time.Second)
	if err != nil {
		return errors.New("avenkin-desk isn't running here. Open it in another window, then send this again")
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(5 * time.Second))
	if err := json.NewEncoder(c).Encode(fromSession{Type: "tell", Text: text}); err != nil {
		return err
	}
	var reply toSession
	if newLines(c).next(&reply) != nil || reply.Type != "told" {
		return errors.New("the avenkin-desk that is running is an older version. Stop it and open it again")
	}
	if reply.Problem != "" {
		return errors.New(reply.Problem)
	}
	fmt.Fprintln(out, reply.Text)
	return nil
}
