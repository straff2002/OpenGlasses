package main

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"
)

// The questions the phone has asked, and the Claude Code and Codex sessions that can answer them. Everything
// here is in memory only and is never printed.

const (
	maxPromptRunes = 4000
	maxAnswerRunes = 600 // what the phone reads out
	maxSessions    = 16
	maxRuns        = 50
	keepRunFor     = time.Hour
	quietRunLimit  = time.Hour
	keepPromptFor  = 10 * time.Minute
)

var (
	errNoSession    = errors.New("no_session")
	errWhichSession = errors.New("which_session")
	errBusy         = errors.New("busy")
	errNoRun        = errors.New("no_run")
	errSettled      = errors.New("settled")
	errGone         = errors.New("session_closed")
	errBadQuestion  = errors.New("bad_question")
)

const (
	claudeName = "Claude Code"
	codexName  = "Codex"
)

// knownAgents are the names the menu shows, as agentName gives them.
var knownAgents = []string{claudeName, codexName, "Claude", "ChatGPT"}

// toSession is what the hub tells the process beside one Claude Code session.
type toSession struct {
	Type    string `json:"type"`
	Run     string `json:"run,omitempty"`
	Text    string `json:"text,omitempty"`
	Picture string `json:"picture,omitempty"`
	Request string `json:"request,omitempty"`
	Allow   bool   `json:"allow,omitempty"`
	Seq     int    `json:"seq,omitempty"`
	Problem string `json:"problem,omitempty"`
	Minutes int    `json:"minutes,omitempty"` // between check-ins (checkin.go)
	// About a question an agent asked (ask.go).
	Declined bool `json:"declined,omitempty"`
	Fetched  bool `json:"fetched,omitempty"`
}

type session struct {
	id, name, folder string
	agent            string // one of knownAgents, or empty
	// send must not block: the hub holds its lock while it calls it. False means the session is gone.
	send func(toSession) bool
	run  *question
	// beside is the agent's process, or 0 for a session opened with a version that didn't say.
	beside int
	// behind is the past conversation carried on for this session (background.go), else nil.
	behind *background
}

// question is one thing the phone asked, and is a "run" in the phone's wire contract.
type question struct {
	id, requestID string
	session       string
	status        string
	summary       string
	failure       string
	touched       time.Time
	prompts       []prompt
	// answered holds the replies already applied, so a retry of one changes nothing.
	answered map[string]bool
	// checks is nil unless the person asked to hear how it goes (checkin.go).
	checks *checkIns
}

func (q *question) over() bool { return q.status != "running" && q.status != "awaiting_input" }

type prompt struct {
	request string
	asked   approval
	at      time.Time
}

type hub struct {
	mu       sync.Mutex
	now      func() time.Time
	sessions map[string]*session
	runs     map[string]*question
	// messages wait for the phone (messages.go); fetched is when it last asked for them.
	messages []message
	fetched  time.Time
	// asks are the agents' questions for the person (ask.go).
	asks []*ask
	// What a waiting phone waits for (hold.go).
	boot     string
	changes  int
	news     chan struct{}
	stopping bool
}

func newHub(now func() time.Time) *hub {
	return &hub{now: now, sessions: map[string]*session{}, runs: map[string]*question{},
		boot: newID()[:8], news: make(chan struct{})}
}

func newID() string {
	raw := make([]byte, 16)
	if _, err := rand.Read(raw); err != nil {
		panic(err)
	}
	return hex.EncodeToString(raw)
}

// join adds a session, named by its title, or else after its folder, so the person can say it.
func (h *hub) join(agent, title, folder string, send func(toSession) bool) (*session, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.sessions) >= maxSessions {
		return nil, errBusy
	}
	base := cleanLine(filepath.Base(folder), maxNameRunes)
	if folder == "" || spokenKey(base) == "" {
		base = "Session"
	}
	if title = cleanLine(title, maxNameRunes); spokenKey(title) != "" {
		base = title
	}
	taken := map[string]bool{}
	for _, s := range h.sessions {
		taken[s.name] = true
	}
	name := base
	for n := 2; taken[name]; n++ {
		name = fmt.Sprintf("%s %d", base, n)
	}
	if !slices.Contains(knownAgents, agent) {
		agent = ""
	}
	s := &session{id: newID(), name: name, agent: agent, folder: keptFolder(folder), send: send}
	h.sessions[s.id] = s
	return s, nil
}

// keptFolder is a session's folder, or empty when it isn't plainly one. Any program of this user can open a
// session and name anything, and the menu shows the folder in Finder or Explorer.
func keptFolder(folder string) string {
	if !filepath.IsAbs(folder) || filepath.Clean(folder) != folder || strings.ContainsFunc(folder, unicode.IsControl) {
		return ""
	}
	return folder
}

// isFolder is checked again when it is clicked: what is there may have changed.
func isFolder(path string) bool {
	info, err := os.Stat(path)
	return filepath.IsAbs(path) && err == nil && info.IsDir()
}

func (h *hub) leave(s *session) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.sessions, s.id)
	if s.run != nil {
		h.end(s, "failed", "", "The session was closed before it answered.")
	}
}

// openAgent is a session as the menu shows it.
type openAgent struct{ line, folder string }

func (h *hub) openAgents() []openAgent {
	h.mu.Lock()
	defer h.mu.Unlock()
	open := []openAgent{}
	for _, s := range h.sessions {
		agent := s.agent
		if agent == "" { // opened with a version from before it was told which
			agent = "Agent"
		}
		line := agent + " in " + s.name
		if s.run != nil {
			line += ", working"
		}
		open = append(open, openAgent{line, s.folder})
	}
	sort.Slice(open, func(i, j int) bool { return open[i].line < open[j].line })
	return open
}

func (h *hub) names() []string {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.namesLocked()
}

// openAs is the name of the open session the person means by these words, or empty.
func (h *hub) openAs(spoken string) string {
	h.mu.Lock()
	defer h.mu.Unlock()
	key, name := spokenKey(strings.Join(nameWords(spoken), "")), ""
	if key == "" {
		return ""
	}
	for _, s := range h.sessions {
		switch own := spokenKey(s.name); {
		case s.behind != nil: // the same past conversation, still at work
		case own == key || own == spokenKey(spoken):
			return s.name
		case len([]rune(key)) > 2 && strings.Contains(own, key):
			if name != "" {
				return ""
			}
			name = s.name
		}
	}
	return name
}

func (h *hub) setBeside(s *session, process int) {
	h.mu.Lock()
	defer h.mu.Unlock()
	s.beside = process
}

// nameBeside is the name of the open session that belongs to an agent's process, or empty.
func (h *hub) nameBeside(process int) string {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, s := range h.sessions {
		if process > 1 && s.beside == process {
			return s.name
		}
	}
	return ""
}

func (h *hub) wasAsked(requestID string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.asked(requestID) != nil
}

func (h *hub) namesLocked() []string {
	names := []string{}
	for _, s := range h.sessions {
		names = append(names, s.name)
	}
	sort.Strings(names)
	return names
}

// ask puts a question to a session. requestID makes a repeat of the same request the same question.
func (h *hub) ask(requestID, text, project, picture string, checkInMinutes int) (view, error) {
	text = cleanBlock(text)
	if text == "" || len([]rune(text)) > maxPromptRunes {
		return view{}, errBadQuestion
	}
	checks, err := newCheckIns(checkInMinutes, text, h.now())
	if err != nil {
		return view{}, err
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.tidy()
	if q := h.asked(requestID); q != nil {
		return q.view(), nil
	}
	s, err := h.pick(project)
	if err != nil {
		return view{}, err
	}
	if s.run != nil {
		return view{}, errBusy
	}
	q := &question{id: newID(), requestID: requestID, session: s.name, status: "running",
		touched: h.now(), answered: map[string]bool{}, checks: checks}
	if !s.send(toSession{Type: "ask", Run: q.id, Text: text, Picture: picture, Minutes: checkInMinutes}) {
		return view{}, errGone
	}
	s.run = q
	h.runs[q.id] = q
	return q.view(), nil
}

// canAsk is whether ask would find a free session just now.
func (h *hub) canAsk(requestID, project string) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.tidy()
	if h.asked(requestID) != nil {
		return nil
	}
	s, err := h.pick(project)
	if err == nil && s.run != nil {
		return errBusy
	}
	return err
}

func (h *hub) asked(requestID string) *question {
	if requestID == "" {
		return nil
	}
	for _, q := range h.runs {
		if q.requestID == requestID {
			return q
		}
	}
	return nil
}

// pick is the session the person named, or the only one there is. It never guesses between two.
func (h *hub) pick(project string) (*session, error) {
	if len(h.sessions) == 0 {
		return nil, errNoSession
	}
	wanted := spokenKey(project)
	if wanted == "" {
		// A past conversation at work has its one question. It isn't among those a new one could be for.
		var only *session
		for _, s := range h.sessions {
			if s.behind != nil {
				continue
			}
			if only != nil {
				return nil, errWhichSession
			}
			only = s
		}
		if only == nil {
			return nil, errNoSession
		}
		return only, nil
	}
	var close []*session
	for _, s := range h.sessions {
		key := spokenKey(s.name)
		if key == wanted {
			return s, nil
		}
		if strings.Contains(key, wanted) || strings.Contains(wanted, key) {
			close = append(close, s)
		}
	}
	if len(close) == 1 {
		return close[0], nil
	}
	return nil, errWhichSession
}

// spokenKey compares names the way they sound: "open glasses" is "OpenGlasses".
func spokenKey(name string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsLetter(r) || unicode.IsNumber(r) {
			return unicode.ToLower(r)
		}
		return -1
	}, name)
}

// answered is Claude's reply. The error is for Claude to read.
func (h *hub) answered(s *session, run, text string) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	if s.run == nil || s.run.id != run {
		return errors.New("that question is no longer open, so the person won't hear this")
	}
	text = cleanBlock(text)
	if text == "" {
		return errors.New("the answer was empty")
	}
	if r := []rune(text); len(r) > maxAnswerRunes {
		return fmt.Errorf("the answer is spoken aloud and may be at most %d characters. Send a shorter one", maxAnswerRunes)
	}
	h.end(s, "completed", text, "")
	return nil
}

// prompted is a permission prompt. One that opens while no question from the phone is open belongs
// to work at the desk, and stays there.
func (h *hub) prompted(s *session, request string, asked approval) {
	h.mu.Lock()
	defer h.mu.Unlock()
	q := s.run
	if q == nil || request == "" {
		return
	}
	for _, p := range q.prompts {
		if p.request == request {
			return
		}
	}
	q.prompts = append(q.prompts, prompt{request: request, asked: asked, at: h.now()})
	q.status, q.touched = "awaiting_input", h.now()
	h.changed()
}

// settledThere is a prompt the person answered at the computer.
func (h *hub) settledThere(s *session, request string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if s.run == nil {
		return
	}
	for i, p := range s.run.prompts {
		if p.request == request {
			s.run.prompts = append(s.run.prompts[:i:i], s.run.prompts[i+1:]...)
			h.settle(s.run)
			return
		}
	}
}

// gaveUp is a question that ended with no answer.
func (h *hub) gaveUp(s *session, run, why string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if s.run != nil && s.run.id == run {
		h.end(s, "failed", "", cleanLine(why, maxAnswerRunes))
	}
}

// decide passes on the person's answer to one prompt, by that prompt's own id.
func (h *hub) decide(run, request, replyID string, allow bool) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.tidy()
	q := h.runs[run]
	if q == nil {
		return errNoRun
	}
	if replyID != "" && q.answered[replyID] {
		return nil
	}
	if len(q.prompts) == 0 || q.prompts[0].request != request {
		return errSettled
	}
	s := h.sessionOf(q)
	if s == nil || !s.send(toSession{Type: "verdict", Request: request, Allow: allow}) {
		return errGone
	}
	if replyID != "" {
		q.answered[replyID] = true
	}
	q.prompts = q.prompts[1:]
	h.settle(q)
	return nil
}

func (h *hub) settle(q *question) {
	q.touched = h.now()
	h.changed()
	if q.over() {
		return
	}
	if q.status = "running"; len(q.prompts) > 0 {
		q.status = "awaiting_input"
	}
}

// cancel denies whatever is waiting and tells Claude to stop. A tool already running isn't interrupted.
func (h *hub) cancel(run string) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	q := h.runs[run]
	if q == nil {
		return errNoRun
	}
	if q.over() {
		return nil
	}
	s := h.sessionOf(q)
	if s == nil {
		return errGone
	}
	for _, p := range q.prompts {
		s.send(toSession{Type: "verdict", Request: p.request})
	}
	if !s.send(toSession{Type: "cancelled", Run: q.id}) {
		return errGone
	}
	h.end(s, "cancelled", "", "")
	if q.checks != nil {
		q.checks.heard = true
	}
	return nil
}

func (h *hub) sessionOf(q *question) *session {
	for _, s := range h.sessions {
		if s.run == q {
			return s
		}
	}
	return nil
}

func (h *hub) end(s *session, status, summary, failure string) {
	q := s.run
	s.run = nil
	q.status, q.summary, q.failure = status, summary, failure
	q.prompts, q.touched = nil, h.now()
	h.dropCheckIns(q.id)
	h.changed()
}

// view is a question as the phone reads it.
type view struct {
	ID       string         `json:"id"`
	Status   string         `json:"status"`
	Session  string         `json:"session"`
	CheckIns int            `json:"checkInMinutes,omitempty"`
	Question map[string]any `json:"question,omitempty"`
	Result   map[string]any `json:"result,omitempty"`
	Change   string         `json:"change,omitempty"`
}

func (h *hub) look(run string) (view, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.tidy()
	q := h.runs[run]
	if q == nil {
		return view{}, errNoRun
	}
	if q.checks != nil && q.over() && !q.checks.heard {
		// Kept a while from now, in case this answer is lost on the way.
		q.checks.heard, q.touched = true, h.now()
	}
	v := q.view()
	v.Change = h.change()
	return v, nil
}

func (q *question) view() view {
	v := view{ID: q.id, Status: q.status, Session: q.session}
	if q.checks != nil {
		v.CheckIns = int(q.checks.every.Minutes())
	}
	if len(q.prompts) > 0 {
		p := q.prompts[0]
		v.Question = map[string]any{"id": p.request, "revision": 0, "kind": "approval",
			"prompt": p.asked.Spoken, "detail": p.asked.Detail, "needsScreen": p.asked.NeedsScreen}
	}
	if q.summary != "" {
		v.Result = map[string]any{"summary": q.summary}
	} else if q.failure != "" {
		v.Result = map[string]any{"error": q.failure}
	}
	return v
}

// tidy forgets prompts nobody answered, questions Claude went quiet on, and old answers.
func (h *hub) tidy() {
	now := h.now()
	for _, s := range h.sessions {
		q := s.run
		if q == nil {
			continue
		}
		if q.checks != nil {
			// A prompt stays: the agent is still held up by it, and the phone may be out of reach a while.
			if len(q.prompts) == 0 && now.Sub(q.touched) > q.checks.quietLimit() {
				h.end(s, "failed", "", "There was no word from the agent for "+length(q.checks.quietLimit())+". Look at the session on your computer.")
			}
			continue
		}
		for len(q.prompts) > 0 && now.Sub(q.prompts[0].at) > keepPromptFor {
			q.prompts = q.prompts[1:]
			h.settle(q)
		}
		if now.Sub(q.touched) > quietRunLimit {
			h.end(s, "failed", "", "There was no answer within an hour. Look at the session on your computer.")
		}
	}
	var over []*question
	for id, q := range h.runs {
		keep := keepRunFor
		if q.checks != nil && !q.checks.heard {
			keep = keepUnheardFor
		}
		if q.over() && now.Sub(q.touched) > keep {
			delete(h.runs, id)
		} else if q.over() {
			over = append(over, q)
		}
	}
	sort.Slice(over, func(i, j int) bool { return over[i].touched.Before(over[j].touched) })
	for len(h.runs) > maxRuns && len(over) > 0 {
		delete(h.runs, over[0].id)
		over = over[1:]
	}
}
