package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"time"
)

// The ask_user tool: an agent on this computer asks the person something partway through its work, and
// what they say to Avenkin is the tool's result. The question waits here until the phone fetches it with
// the messages. In memory only and never printed.

const (
	maxAskRunes  = 400
	maxReplyText = 2000
	maxAsks      = 5
	// An agent that stopped asking has this long to ask again before the question goes.
	keepAskFor = 2 * time.Minute
	// An answer the agent hasn't collected, or may not have received, is kept this long.
	keepAnswerFor = 10 * time.Minute

	// Codex and the desktop apps give a tool about a minute, so the tool answers "not yet" before that
	// and is called again. Claude Code waits half an hour.
	shortWait = 45 * time.Second
	longWait  = 10 * time.Minute
)

var errNoAsk = errors.New("no_question")

type ask struct {
	id, who, text string
	at            time.Time
	fetched       bool

	// calls is how many of the agent's calls are waiting now; left is when the last of them ended.
	calls int
	left  time.Time

	done      chan struct{} // closed once it is answered
	answer    string
	declined  bool
	doneAt    time.Time
	collected bool
}

func (a *ask) over() bool { return !a.doneAt.IsZero() }

// startAsk adds a call to a question: the one named, the same words from the same agent, or a new one.
func (h *hub) startAsk(who, text, id string) (*ask, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.dropOldAsks()
	text = cleanBlock(text)
	for _, a := range h.asks {
		if a.id == id || (id == "" && !a.collected && a.who == who && a.text == text) {
			a.calls++
			return a, nil
		}
	}
	switch n := len([]rune(text)); {
	case id != "":
		return nil, errors.New("that question is no longer open. Ask it again if you still need the answer")
	case text == "":
		return nil, errors.New("there was no question")
	case n > maxAskRunes:
		return nil, fmt.Errorf("a question is read aloud and may be at most %d characters; this one has %d", maxAskRunes, n)
	}
	open := 0
	for _, a := range h.asks {
		if !a.over() {
			open++
		}
	}
	if open >= maxAsks {
		return nil, errors.New("too many questions are already waiting for the user")
	}
	a := &ask{id: newID(), who: who, text: text, at: h.now(), calls: 1, done: make(chan struct{})}
	h.asks = append(h.asks, a)
	h.changed()
	return a, nil
}

// endCall is one call finishing. An agent that gave up takes the question with it.
func (h *hub) endCall(a *ask, gaveUp bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	a.calls--
	a.left = h.now()
	if gaveUp && a.calls == 0 && !a.over() {
		h.removeAsk(a)
	}
}

func (h *hub) removeAsk(gone *ask) {
	var left []*ask
	for _, a := range h.asks {
		if a != gone {
			left = append(left, a)
		}
	}
	h.asks = left
	h.changed()
}

func (h *hub) dropOldAsks() {
	for _, a := range append([]*ask(nil), h.asks...) {
		if a.over() && h.now().Sub(a.doneAt) > keepAnswerFor ||
			!a.over() && a.calls == 0 && h.now().Sub(a.left) > keepAskFor {
			h.removeAsk(a)
		}
	}
}

// openAsks is what the person hasn't answered, oldest first. Called with the lock held.
func (h *hub) openAsks() []map[string]any {
	h.dropOldAsks()
	list := []map[string]any{}
	for _, a := range h.asks {
		if !a.over() {
			a.fetched = true
			list = append(list, map[string]any{"id": a.id, "from": a.who, "text": a.text,
				"ageSeconds": max(0, int(h.now().Sub(a.at).Seconds()))})
		}
	}
	return list
}

// answerAsk takes the person's words, or that they would rather not say. A repeat of the same is fine.
func (h *hub) answerAsk(id, words string, declined bool) error {
	words = cleanBlock(words)
	if r := []rune(words); len(r) > maxReplyText {
		words = string(r[:maxReplyText])
	}
	if words == "" && !declined {
		return errBadQuestion
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.dropOldAsks()
	for _, a := range h.asks {
		if a.id != id {
			continue
		}
		if a.over() {
			if a.answer == words && a.declined == declined {
				return nil
			}
			return errSettled
		}
		a.answer, a.declined, a.doneAt = words, declined, h.now()
		close(a.done)
		h.changed()
		return nil
	}
	return errNoAsk
}

func (r *receiver) askRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/questions/{id}/answer", func(w http.ResponseWriter, req *http.Request) {
		var body struct {
			Text     string `json:"text"`
			Declined bool   `json:"declined"`
		}
		if !read(w, req, 16<<10, &body) {
			return
		}
		switch err := r.hub.answerAsk(req.PathValue("id"), body.Text, body.Declined); {
		case err == nil:
			answer(w, http.StatusOK, map[string]any{"ok": true})
		case errors.Is(err, errNoAsk):
			answer(w, http.StatusNotFound, map[string]any{"error": err.Error()})
		case errors.Is(err, errSettled):
			answer(w, http.StatusConflict, map[string]any{"error": err.Error()})
		default:
			answer(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		}
	})
}

// serveAsk is one call of the tool. The process beside the agent hangs up when the agent gives up.
func (h *hub) serveAsk(c net.Conn, lines lineReader, m fromSession) {
	say := func(reply toSession) bool {
		_ = c.SetWriteDeadline(time.Now().Add(10 * time.Second))
		return json.NewEncoder(c).Encode(reply) == nil
	}
	who := cleanLine(m.Tool, maxNameRunes)
	if who == "" {
		who = "An agent"
	}
	a, err := h.startAsk(who, m.Text, m.Request)
	if err != nil {
		say(toSession{Type: "asked", Problem: err.Error()})
		return
	}
	_ = c.SetReadDeadline(time.Time{})
	hungUp := make(chan struct{})
	go func() {
		var ignored fromSession
		_ = lines.next(&ignored)
		close(hungUp)
	}()
	wait := time.NewTimer(min(max(time.Duration(m.Wait)*time.Second, 0), longWait))
	defer wait.Stop()
	select {
	case <-hungUp:
		h.endCall(a, true)
	case <-a.done:
		if say(toSession{Type: "answered", Request: a.id, Text: a.answer, Declined: a.declined}) {
			h.mu.Lock()
			a.collected = true
			h.mu.Unlock()
		}
		h.endCall(a, false)
	case <-wait.C:
		h.mu.Lock()
		reply := toSession{Type: "waiting", Request: a.id, Fetched: a.fetched}
		h.mu.Unlock()
		say(reply)
		h.endCall(a, false)
	}
}

// askUser is the tool itself. It returns nil when the agent gave up, which wants no result.
func (s *mcpServer) askUser(request, words, id string) map[string]any {
	failed := func(why string) map[string]any {
		return map[string]any{"isError": true, "content": []any{text("Not asked: " + why + ".")}}
	}
	c, err := s.store.dialLink()
	if err != nil {
		return failed("Avenkin Desk isn't running on this computer. The user can open it")
	}
	defer c.Close()
	if !s.holdOpen(request, c) {
		return nil
	}
	defer s.letGo(request)
	wait := shortWait
	if s.agent == "Claude Code" {
		wait = longWait
	}
	if s.wait > 0 {
		wait = s.wait
	}
	_ = c.SetDeadline(time.Now().Add(wait + 10*time.Second))
	var m toSession
	err = json.NewEncoder(c).Encode(fromSession{Type: "ask", Tool: s.agent, Text: words, Request: id, Wait: int(wait.Seconds())})
	if err == nil {
		err = newLines(c).next(&m)
	}
	if s.gaveUp(request) {
		return nil
	}
	switch {
	case err != nil:
		return failed("Avenkin Desk stopped, or is an older version. The user can open it again")
	case m.Problem != "":
		return failed(m.Problem)
	case m.Declined:
		return map[string]any{"content": []any{text("The user heard the question and chose not to answer it.")}}
	case m.Type == "answered":
		return map[string]any{"content": []any{text("The user answered: " + m.Text +
			"\n\n(If it was spoken, a word may have been misheard. Ask again if it doesn't make sense.)")}}
	}
	reached := "Their phone has the question."
	if !m.Fetched {
		reached = "Their phone hasn't collected the question: Avenkin may be closed, or away from this network."
	}
	return map[string]any{"content": []any{text(fmt.Sprintf("No answer yet. %s To keep waiting, call ask_user again now with question_id %q. "+
		"The question is withdrawn if you don't within two minutes.", reached, m.Request))}}
}

// holdOpen remembers a call's connection, so the agent giving up can end it. False when it already has.
func (s *mcpServer) holdOpen(request string, c io.Closer) bool {
	s.askMu.Lock()
	defer s.askMu.Unlock()
	if _, waiting := s.asking[request]; !waiting {
		return false
	}
	s.asking[request] = c
	return true
}

func (s *mcpServer) letGo(request string) {
	s.askMu.Lock()
	defer s.askMu.Unlock()
	delete(s.asking, request)
}

func (s *mcpServer) gaveUp(request string) bool {
	s.askMu.Lock()
	defer s.askMu.Unlock()
	_, waiting := s.asking[request]
	return !waiting
}

func (s *mcpServer) expect(request string) {
	s.askMu.Lock()
	defer s.askMu.Unlock()
	if s.asking == nil {
		s.asking = map[string]io.Closer{}
	}
	s.asking[request] = nil
}

func (s *mcpServer) giveUp(request string) {
	s.askMu.Lock()
	defer s.askMu.Unlock()
	if c := s.asking[request]; c != nil {
		c.Close()
	}
	delete(s.asking, request)
}

func (s *mcpServer) giveUpAll() {
	s.askMu.Lock()
	defer s.askMu.Unlock()
	for request, c := range s.asking {
		if c != nil {
			c.Close()
		}
		delete(s.asking, request)
	}
}

// agentName is who the person hears asking, from the name the app gives itself.
func agentName(client string) string {
	name := strings.ToLower(client)
	switch {
	case strings.HasPrefix(name, "claude-code"):
		return "Claude Code"
	case strings.HasPrefix(name, "claude"):
		return "Claude"
	case strings.HasPrefix(name, "codex"):
		return "Codex"
	case strings.Contains(name, "chatgpt"), strings.HasPrefix(name, "openai"):
		return "ChatGPT"
	}
	return cleanLine(client, maxNameRunes)
}
