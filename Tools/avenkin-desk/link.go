package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"time"
)

// The link between the program left running and the small process beside each Claude Code session: a
// socket in the program's private folder, one JSON object per line each way.

const maxLinkLine = 1 << 20

// fromSession is what the process beside a session tells the hub.
type fromSession struct {
	Type    string `json:"type"`
	Folder  string `json:"folder,omitempty"`
	Seq     int    `json:"seq,omitempty"`
	Run     string `json:"run,omitempty"`
	Text    string `json:"text,omitempty"`
	Request string `json:"request,omitempty"`
	Tool    string `json:"tool,omitempty"`
	Says    string `json:"says,omitempty"`
	Input   string `json:"input,omitempty"`
}

func (s *Store) linkPath() string { return s.path("link") }

// openLink listens for sessions. A socket left by a program that was killed is replaced; one that
// answers belongs to another avenkin-desk.
func (s *Store) openLink() (net.Listener, error) {
	path := s.linkPath()
	if c, err := net.DialTimeout("unix", path, time.Second); err == nil {
		c.Close()
		return nil, errors.New("avenkin-desk is already running on this computer")
	}
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	l, err := net.Listen("unix", path)
	if err != nil {
		return nil, fmt.Errorf("couldn't open the link for Claude Code: %w", err)
	}
	if err := os.Chmod(path, 0o600); err != nil {
		l.Close()
		return nil, err
	}
	return l, nil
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
	s, err := h.join(hello.Folder, send)
	if err != nil {
		return
	}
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
