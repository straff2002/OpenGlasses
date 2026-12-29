package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"sync"
	"time"
)

// The link between the program left running and the small process beside each agent's session: a
// socket in the program's private folder, one JSON object per line each way.

const maxLinkLine = 1 << 20

// fromSession is what the process beside a session tells the hub.
type fromSession struct {
	Type    string `json:"type"`
	Agent   string `json:"agent,omitempty"`
	Title   string `json:"title,omitempty"`
	Folder  string `json:"folder,omitempty"`
	Beside  int    `json:"beside,omitempty"` // the agent's own process, which started this one
	Seq     int    `json:"seq,omitempty"`
	Run     string `json:"run,omitempty"`
	Text    string `json:"text,omitempty"`
	Request string `json:"request,omitempty"`
	Tool    string `json:"tool,omitempty"`
	Says    string `json:"says,omitempty"`
	Input   string `json:"input,omitempty"`
	Wait    int    `json:"wait,omitempty"` // seconds
}

func (s *Store) linkPath() string { return s.path("link") }

// openLink listens for sessions. A socket left by a program that was killed is replaced; one that
// answers belongs to another avenkin-desk.
func (s *Store) openLink() (net.Listener, error) {
	path := s.linkPath()
	if c, err := net.DialTimeout("unix", path, time.Second); err == nil {
		c.Close()
		return nil, errors.New("Avenkin Desk is already running on this computer")
	}
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	l, err := net.Listen("unix", path)
	if err != nil {
		return nil, fmt.Errorf("couldn't open the link for agents: %w", err)
	}
	if err := os.Chmod(path, 0o600); err != nil {
		l.Close()
		return nil, err
	}
	return l, nil
}

func (s *Store) dialLink() (net.Conn, error) {
	return net.DialTimeout("unix", s.linkPath(), 2*time.Second)
}

func sayIfNotRunning(store *Store, out io.Writer) {
	if c, err := store.dialLink(); err == nil {
		c.Close()
		return
	}
	fmt.Fprintln(out, "Avenkin Desk isn't running yet. Open it; this session connects by itself.")
}

// joined is one session's end of the link.
type joined struct {
	agent  string
	name   string // of a conversation; a session in a folder goes by that
	folder string
	dial   func() (net.Conn, error)
	hear   func(toSession)
	lost   func()

	linkMu sync.Mutex
	link   net.Conn
}

// stayLinked joins the running program, and joins again whenever that restarts.
func (j *joined) stayLinked(stop chan struct{}) {
	for {
		if link, err := j.dial(); err == nil {
			j.follow(link, stop)
		}
		select {
		case <-stop:
			return
		case <-time.After(2 * time.Second):
		}
	}
}

func (j *joined) follow(link net.Conn, stop chan struct{}) {
	defer link.Close()
	j.linkMu.Lock()
	select {
	case <-stop:
		j.linkMu.Unlock()
		return
	default:
	}
	err := json.NewEncoder(link).Encode(fromSession{Type: "hello", Agent: j.agent, Title: j.name, Folder: j.folder, Beside: os.Getppid()})
	j.link = link
	j.linkMu.Unlock()
	lines := newLines(link)
	for err == nil {
		var m toSession
		if err = lines.next(&m); err == nil {
			j.hear(m)
		}
	}
	j.drop()
}

func (j *joined) drop() {
	j.linkMu.Lock()
	if j.link != nil {
		j.link.Close()
		j.link = nil
	}
	j.linkMu.Unlock()
	j.lost()
}

func (j *joined) tell(m fromSession) error {
	j.linkMu.Lock()
	defer j.linkMu.Unlock()
	if j.link == nil {
		return errors.New("avenkin-desk isn't running on this computer")
	}
	_ = j.link.SetWriteDeadline(time.Now().Add(10 * time.Second))
	return json.NewEncoder(j.link).Encode(m)
}

func (h *hub) serveLink(l net.Listener) {
	for {
		c, err := l.Accept()
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return
			}
			time.Sleep(100 * time.Millisecond)
			continue
		}
		go h.serveSession(c)
	}
}

func (h *hub) serveSession(c net.Conn) {
	defer c.Close()
	lines := newLines(c)
	_ = c.SetReadDeadline(time.Now().Add(10 * time.Second))
	var hello fromSession
	if lines.next(&hello) != nil {
		return
	}
	if hello.Type == "tell" {
		told := toSession{Type: "told"}
		var err error
		if told.Text, err = h.leaveMessage(hello.Text); err != nil {
			told.Problem = err.Error()
		}
		_ = c.SetWriteDeadline(time.Now().Add(10 * time.Second))
		_ = json.NewEncoder(c).Encode(told)
		return
	}
	if hello.Type == "ask" {
		h.serveAsk(c, lines, hello)
		return
	}
	if hello.Type == "approve" || hello.Type == "note" {
		h.serveBehind(c, lines, hello)
		return
	}
	if hello.Type != "hello" {
		return
	}
	_ = c.SetReadDeadline(time.Time{})

	out := make(chan toSession, 32)
	gone := make(chan struct{})
	defer close(gone)
	go func() {
		enc := json.NewEncoder(c)
		for {
			select {
			case m := <-out:
				_ = c.SetWriteDeadline(time.Now().Add(10 * time.Second))
				if enc.Encode(m) != nil {
					c.Close()
					return
				}
			case <-gone:
				return
			}
		}
	}()
	send := func(m toSession) bool {
		select {
		case out <- m:
			return true
		default:
			return false
		}
	}
	s, err := h.join(hello.Agent, hello.Title, hello.Folder, send)
	if err != nil {
		return
	}
	h.setBeside(s, hello.Beside)
	defer h.leave(s)
	for {
		var m fromSession
		if lines.next(&m) != nil {
			return
		}
		switch m.Type {
		case "reply":
			answer := toSession{Type: "replied", Seq: m.Seq}
			if err := h.answered(s, m.Run, m.Text); err != nil {
				answer.Problem = err.Error()
			}
			send(answer)
		case "progress":
			answer := toSession{Type: "replied", Seq: m.Seq}
			if err := h.progress(s, m.Run, m.Text); err != nil {
				answer.Problem = err.Error()
			}
			send(answer)
		case "failed":
			h.gaveUp(s, m.Run, m.Text)
		case "settled":
			h.settledThere(s, m.Request)
		case "prompt":
			h.prompted(s, m.Request, describe(m.Tool, m.Says, m.Input))
		}
	}
}

type lineReader struct{ scan *bufio.Scanner }

func newLines(r io.Reader) lineReader {
	s := bufio.NewScanner(r)
	s.Buffer(make([]byte, 0, 64<<10), maxLinkLine)
	return lineReader{s}
}

func (l lineReader) next(into any) error {
	if !l.scan.Scan() {
		if err := l.scan.Err(); err != nil {
			return err
		}
		return io.EOF
	}
	return json.Unmarshal(l.scan.Bytes(), into)
}
