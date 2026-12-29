package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"
)

// The Claude Code conversations saved on this computer, from a terminal or from the desktop app, so the
// phone can ask for one by what it is about. background.go carries one on.
//
// The files' format is Claude Code's own and may change with any version. So as little as possible is read
// from them, a line that can't be read is passed over, and a conversation with no words to find it by isn't
// offered.

const (
	pastDays  = 90
	pastFiles = 3000
	// Titles are written again near the end as a conversation goes on, so both ends are enough.
	pastEnd       = 64 << 10
	pastOffered   = 5
	maxTitleRunes = 80
)

var (
	errNoClaude          = errors.New("no_claude")
	errOldClaude         = errors.New("claude_too_old")
	errNoConversation    = errors.New("no_conversation")
	errWhichConversation = errors.New("which_conversation")
	errConversationOpen  = errors.New("conversation_open")
	errPastOff           = errors.New("conversations_off")

	conversationFile = regexp.MustCompile(`^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.jsonl$`)
)

type conversation struct {
	id, path string
	title    string // its own, or else what the person last asked in it
	named    bool   // whether title is its own
	at       time.Time
}

// pastConversations is where Claude Code keeps them, and its program. Tests have their own.
type pastConversations struct {
	folder string
	find   func() (string, error)
	env    []string
	// program is this one, which Claude Code runs beside itself.
	program string

	// starting is held while a question is being put to one, so that a phone asking again meanwhile is
	// told of that question.
	starting sync.Mutex

	mu      sync.Mutex
	working map[string]bool // conversations being carried on from here
	quit    chan struct{}   // closed when this program is
	runs    sync.WaitGroup
}

func newPastConversations() *pastConversations {
	home, _ := os.UserHomeDir()
	folder := os.Getenv("CLAUDE_CONFIG_DIR")
	if folder == "" {
		folder = filepath.Join(home, ".claude")
	}
	program, _ := os.Executable()
	return &pastConversations{program: commandProgram(program), folder: filepath.Join(folder, "projects"), find: claudeCode(home).find,
		working: map[string]bool{}, quit: make(chan struct{})}
}

// line is what is read of a conversation's file. Each is on lines of its own kind.
type pastLine struct {
	Title      string `json:"customTitle"`
	MadeTitle  string `json:"aiTitle"`
	Prompt     string `json:"lastPrompt"`
	Folder     string `json:"cwd"`
	OpenedFrom string `json:"entrypoint"`
}

// all is the conversations of the last months, newest first.
func (p *pastConversations) all(now time.Time) []conversation {
	paths, _ := filepath.Glob(filepath.Join(p.folder, "*", "*.jsonl"))
	var found []conversation
	for _, path := range paths {
		info, err := os.Stat(path)
		if err != nil || !info.Mode().IsRegular() || !conversationFile.MatchString(filepath.Base(path)) ||
			now.Sub(info.ModTime()) > pastDays*24*time.Hour {
			continue
		}
		found = append(found, conversation{id: strings.TrimSuffix(filepath.Base(path), ".jsonl"), path: path, at: info.ModTime()})
	}
	sort.Slice(found, func(i, j int) bool { return found[i].at.After(found[j].at) })
	found = found[:min(len(found), pastFiles)]
	var reading sync.WaitGroup
	turns := make(chan struct{}, min(8, runtime.NumCPU()))
	for i := range found {
		reading.Add(1)
		turns <- struct{}{}
		go func() {
			defer func() { <-turns; reading.Done() }()
			found[i].title, found[i].named = readTitle(found[i].path)
		}()
	}
	reading.Wait()
	return slices.DeleteFunc(found, func(c conversation) bool { return spokenKey(c.title) == "" })
}

// readTitle is empty for one that a script or another program began.
func readTitle(path string) (string, bool) {
	start, end := bothEnds(path)
	var title, made, prompt string
	first := true
	for _, part := range [][]byte{start, end} {
		for _, line := range bytes.Split(part, []byte("\n")) {
			opened := first && bytes.Contains(line, []byte(`"entrypoint"`))
			if !opened && !bytes.Contains(line, []byte(`Title"`)) && !bytes.Contains(line, []byte(`"lastPrompt"`)) {
				continue
			}
			var l pastLine
			if json.Unmarshal(line, &l) != nil {
				continue
			}
			if l.OpenedFrom != "" && first {
				first = false
				if strings.HasPrefix(l.OpenedFrom, "sdk") {
					return "", false
				}
			}
			title, made, prompt = orKeep(l.Title, title), orKeep(l.MadeTitle, made), orKeep(l.Prompt, prompt)
		}
	}
	if title = orKeep(title, made); title != "" {
		return cleanLine(title, maxTitleRunes), true
	}
	return cleanLine(prompt, maxTitleRunes), false
}

func orKeep(newer, kept string) string {
	if strings.TrimSpace(newer) != "" {
		return newer
	}
	return kept
}

func bothEnds(path string) (start, end []byte) {
	f, err := os.Open(path)
	if err != nil {
		return nil, nil
	}
	defer f.Close()
	start, _ = io.ReadAll(io.LimitReader(f, pastEnd))
	if info, err := f.Stat(); err == nil && info.Size() > pastEnd {
		if _, err := f.Seek(max(pastEnd, info.Size()-pastEnd), io.SeekStart); err == nil {
			end, _ = io.ReadAll(io.LimitReader(f, 2*pastEnd))
		}
	}
	return start, end
}

// workingFolder is the last one the conversation worked in, which Claude Code is opened in again.
func (c conversation) workingFolder() string {
	f, err := os.Open(c.path)
	if err != nil {
		return ""
	}
	defer f.Close()
	folder := ""
	for lines := bufio.NewReaderSize(f, 256<<10); ; {
		line, err := lines.ReadBytes('\n')
		if bytes.Contains(line, []byte(`"cwd"`)) {
			var l pastLine
			if json.Unmarshal(line, &l) == nil && l.Folder != "" {
				folder = l.Folder
			}
		}
		if err != nil {
			break
		}
	}
	if info, err := os.Stat(folder); err != nil || !info.IsDir() || !filepath.IsAbs(folder) {
		return ""
	}
	return folder
}

// Words a person puts around the name of a conversation.
var aroundName = []string{"the", "a", "an", "my", "that", "conversation", "chat", "session", "thread", "about", "one", "called", "on", "with"}

func wordsOf(s string) []string {
	return strings.FieldsFunc(strings.ToLower(s), func(r rune) bool { return !unicode.IsLetter(r) && !unicode.IsNumber(r) })
}

// nameWords is the words of a name without those around it, unless that is all there is.
func nameWords(spoken string) []string {
	all := wordsOf(spoken)
	if rest := slices.DeleteFunc(slices.Clone(all), func(w string) bool { return slices.Contains(aroundName, w) }); len(rest) > 0 {
		return rest
	}
	return all
}

// choose finds the one the person means: by its exact title, else by all their words in its title, else in
// what they last asked there. Several with one title are one that was moved or copied, so the newest is it.
func choose(all []conversation, spoken string) (conversation, []conversation, error) {
	wanted := nameWords(spoken)
	key := strings.Join(wanted, "")
	if key == "" {
		return conversation{}, nil, errNoConversation
	}
	// "The chat" could be any of them, unless one is called just that.
	vague := !slices.ContainsFunc(wanted, func(w string) bool { return !slices.Contains(aroundName, w) })
	var tiers [5][]conversation
	for _, c := range all {
		words, whole := wordsOf(c.title), spokenKey(c.title)
		hasAll := !slices.ContainsFunc(wanted, func(w string) bool { return !slices.Contains(words, w) })
		switch {
		case whole == key || whole == spokenKey(spoken):
			tiers[0] = append(tiers[0], c)
		case vague:
		case c.named && hasAll:
			tiers[1] = append(tiers[1], c)
		case c.named && len([]rune(key)) > 3 && (strings.Contains(whole, key) || strings.Contains(whole, spokenKey(spoken))): // "open glasses" for "OpenGlasses"
			tiers[2] = append(tiers[2], c)
		case !c.named && hasAll:
			tiers[3] = append(tiers[3], c)
		case !c.named && len([]rune(key)) > 7 && (strings.Contains(whole, key) || strings.Contains(whole, spokenKey(spoken))): // the phone gives a long one cut short
			tiers[4] = append(tiers[4], c)
		}
	}
	for _, tier := range tiers {
		var several []conversation
		for _, c := range tier {
			if !slices.ContainsFunc(several, func(o conversation) bool { return o.title == c.title }) {
				several = append(several, c)
			}
		}
		if len(several) == 1 {
			return several[0], nil, nil
		}
		if len(several) > 1 {
			return conversation{}, several[:min(len(several), pastOffered)], errWhichConversation
		}
	}
	return conversation{}, nil, errNoConversation
}

// isOpen asks Claude Code whether a terminal or the desktop app has the conversation open, and as which
// process. Two programs writing to one lose messages (https://code.claude.com/docs/en/sessions), so when it
// can't be told, the conversation isn't touched.
func (p *pastConversations) isOpen(program, id string) (process int, open bool, err error) {
	ctx, stop := context.WithTimeout(context.Background(), 15*time.Second)
	defer stop()
	c := exec.CommandContext(ctx, program, "agents", "--json")
	c.Env = append(os.Environ(), p.env...)
	withoutWindow(c)
	said, err := c.Output()
	var all []struct {
		ID      string `json:"sessionId"`
		Process int    `json:"pid"`
	}
	if err != nil || json.Unmarshal(said, &all) != nil {
		return 0, false, errOldClaude
	}
	for _, s := range all {
		if s.ID == id {
			return s.Process, true, nil
		}
	}
	return 0, false, nil
}
