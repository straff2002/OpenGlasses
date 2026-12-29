package main

import (
	"fmt"
	"net"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// The wait_for_phone tool: a conversation in a desktop app takes questions from the phone. Nothing can put
// a message into such a conversation from outside, as a channel does for Claude Code in a terminal
// (channel.go), so the agent calls this and is given the next question as its result. While it waits, or
// works on one, the conversation is a session like any other, under the name it chose.

const (
	// Claude Code gives a tool half an hour. The others are asked again and again (shortWait).
	longPhoneWait = 25 * time.Minute
	// An agent that isn't waiting and has no question has this long to wait again before its session closes.
	keepWaiterFor = 2 * time.Minute
	// How long a conversation goes on waiting with no question. Each return costs the person some of
	// their usage, so an app that returns every minute stops sooner.
	longPhoneIdle  = 12 * time.Hour
	shortPhoneIdle = 30 * time.Minute
)

const waitInstructions = "When the user tells you to wait for their phone, or to take questions from it, call wait_for_phone and keep calling it. "

type waiter struct {
	mcp  *mcpServer
	keep time.Duration // keepWaiterFor, shorter in tests

	mu   sync.Mutex
	name string
	line *channel      // nil when the conversation isn't a session
	stop chan struct{} // ends line

	queued *toSession    // a question the agent hasn't been given
	open   string        // the one it was given and hasn't answered
	news   chan struct{} // closed when a question arrives
	calls  int
	last   time.Time // when there last was a question, or the waiting began
	leave  *time.Timer
}

// stopWaiting is a call the agent gave up, in the place of a connection (mcpServer.asking).
type stopWaiting chan struct{}

func (s stopWaiting) Close() error { close(s); return nil }

// wait is the tool itself. It returns nil when the agent gave up, which wants no result.
func (w *waiter) wait(request, name string) map[string]any {
	said := func(isError bool, words string) map[string]any {
		return map[string]any{"isError": isError, "content": []any{text(words)}}
	}
	gaveUp := make(stopWaiting)
	if !w.mcp.holdOpen(request, gaveUp) {
		return nil
	}
	defer w.mcp.letGo(request)
	if err := w.begin(cleanLine(name, maxNameRunes)); err != nil {
		return said(true, "Not waiting: "+err.Error()+".")
	}
	long, idle := shortWait, shortPhoneIdle
	if w.mcp.agent == claudeName {
		long, idle = longPhoneWait, longPhoneIdle
	}
	if w.mcp.wait > 0 {
		long = w.mcp.wait
	}
	enough := time.NewTimer(long)
	defer enough.Stop()
	for {
		w.mu.Lock()
		if w.mcp.gaveUp(request) {
			w.ended(true)
			w.mu.Unlock()
			return nil
		}
		if m := w.queued; m != nil {
			w.queued, w.open, w.last = nil, m.Run, time.Now()
			w.ended(false)
			w.mu.Unlock()
			return said(false, asPhoneQuestion(*m))
		}
		news := w.news
		w.mu.Unlock()
		select {
		case <-news:
		case <-gaveUp:
		case <-enough.C:
			w.mu.Lock()
			if w.queued != nil {
				w.mu.Unlock()
				enough.Reset(0) // it came just now: once more round
				continue
			}
			defer w.mu.Unlock()
			if time.Since(w.last) > idle {
				w.ended(true)
				return said(false, "The user hasn't asked anything for "+length(idle)+", so this conversation has stopped waiting. "+
					"Don't call wait_for_phone again unless they tell you to.")
			}
			w.ended(false)
			return said(false, "Nothing from the user's phone yet. Call wait_for_phone again now, without writing anything, to keep waiting.")
		}
	}
}

func asPhoneQuestion(m toSession) string {
	words := fmt.Sprintf("The user asks from their phone or glasses, with run_id %q:\n\n%s\n\n"+
		"They are away from this screen. Do what they ask as usual, then call reply once with that run_id: they hear only what you put there. "+
		"One to three short sentences of plain speech, with no markdown, code, file listings or web addresses unless they ask. "+
		"If something stopped you, say so in the reply. After that, call wait_for_phone again.", m.Run, m.Text)
	if m.Picture != "" {
		words += fmt.Sprintf("\n\nThey are asking about something they are looking at: call glasses_picture with id %q first.", m.Picture)
	}
	if m.Minutes > 0 {
		words += fmt.Sprintf("\n\nThey want to hear how it goes about %s. Call progress with one or two short sentences each time you finish a step.",
			every(m.Minutes))
	}
	return words
}

func every(minutes int) string { return "every " + length(time.Duration(minutes)*time.Minute) }

// begin makes the conversation a session, if it isn't one, and counts this call.
func (w *waiter) begin(name string) error {
	if spokenKey(name) == "" {
		return fmt.Errorf("give this conversation a name of two or three words that the user can say")
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.line != nil && w.name != name && w.open == "" && w.queued == nil && w.calls == 0 {
		w.close()
	}
	if w.line == nil {
		first, err := w.mcp.store.dialLink()
		if err != nil {
			return fmt.Errorf("Avenkin Desk isn't running on this computer. The user can open it")
		}
		folder, err := os.Getwd()
		if home, _ := os.UserHomeDir(); err != nil || folder == filepath.Dir(folder) || folder == home {
			folder = "" // where the app happens to run, which says nothing of the conversation
		}
		dial := func() (net.Conn, error) {
			if c := first; c != nil {
				first = nil
				return c, nil
			}
			return w.mcp.store.dialLink()
		}
		c := &channel{mcp: w.mcp, waiting: map[int]chan toSession{}}
		c.joined = joined{agent: w.mcp.agent, name: name, folder: folder, dial: dial,
			lost: func() { c.forget(); w.lost(c) },
			hear: func(m toSession) { w.told(c, m) }}
		w.line, w.stop, w.name = c, make(chan struct{}), name
		w.news, w.last = make(chan struct{}), time.Now()
		go c.stayLinked(w.stop)
	}
	w.calls++
	if w.leave != nil {
		w.leave.Stop()
	}
	return nil
}

// ended is one call finishing. Called with the lock held.
func (w *waiter) ended(gaveUp bool) {
	w.calls--
	if gaveUp && w.calls == 0 && w.open == "" {
		w.refuseQueued()
		w.close()
		return
	}
	w.leaveSoon()
}

// leaveSoon closes the session unless the agent waits again. With a question to work on it stays.
func (w *waiter) leaveSoon() {
	if w.leave != nil {
		w.leave.Stop()
	}
	if w.line == nil || w.calls > 0 || w.open != "" {
		return
	}
	line := w.line
	w.leave = time.AfterFunc(w.keep, func() {
		w.mu.Lock()
		defer w.mu.Unlock()
		if w.line == line && w.calls == 0 && w.open == "" {
			w.refuseQueued()
			w.close()
		}
	})
}

// refuseQueued tells the person their question won't be taken, in place of leaving them waiting for it.
func (w *waiter) refuseQueued() {
	if w.queued != nil && w.line != nil {
		_ = w.line.tell(fromSession{Type: "failed", Run: w.queued.Run,
			Text: "That conversation has stopped waiting for your phone. Tell it to wait again, on your computer."})
	}
	w.queued = nil
}

func (w *waiter) close() {
	if w.line == nil {
		return
	}
	line := w.line
	close(w.stop)
	w.line, w.open, w.queued = nil, "", nil
	go line.drop()
}

func (w *waiter) told(line *channel, m toSession) {
	if m.Type == "replied" {
		line.told(m)
		return
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.line != line {
		return
	}
	switch m.Type {
	case "ask":
		// One at a time: a question that was open here has ended there.
		w.queued, w.open = &m, ""
		close(w.news)
		w.news = make(chan struct{})
		w.leaveSoon()
	case "cancelled":
		if w.queued != nil && w.queued.Run == m.Run {
			w.queued = nil
		}
		if w.open == m.Run {
			w.open = ""
		}
		w.leaveSoon()
	}
}

// lost is Avenkin Desk stopping, which ends the question there. The link is made again when it is back.
func (w *waiter) lost(line *channel) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.line == line {
		w.queued, w.open = nil, ""
		w.leaveSoon()
	}
}

// pass is reply or progress on the question the agent was given.
func (w *waiter) pass(kind, run, words string) map[string]any {
	w.mu.Lock()
	line := w.line
	w.mu.Unlock()
	if line == nil {
		return map[string]any{"isError": true, "content": []any{text("Not sent: there is no question from the user's phone.")}}
	}
	if kind == "progress" {
		return line.pass(kind, run, words, "Noted. The user hears the newest update at the next check-in. Carry on.")
	}
	result := line.pass(kind, run, words, "Sent. The user will hear it. Now call wait_for_phone again.")
	if result["isError"] == nil {
		w.mu.Lock()
		if w.open == run {
			w.open, w.last = "", time.Now()
		}
		w.leaveSoon()
		w.mu.Unlock()
	}
	return result
}

// end is the conversation closing.
func (w *waiter) end() {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.leave != nil {
		w.leave.Stop()
	}
	w.refuseQueued()
	w.close()
}
