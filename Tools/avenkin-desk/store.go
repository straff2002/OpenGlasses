package main

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"image/jpeg"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

const (
	maxPictureBytes  = 12 << 20
	maxPicturePixels = 60_000_000
	maxNoteRunes     = 500
	keepPictures     = 20
	keepFor          = 24 * time.Hour
)

var (
	errBadPicture = errors.New("not a JPEG picture this program accepts")
	errBadID      = errors.New("bad picture id")
	idPattern     = regexp.MustCompile(`^[0-9A-Fa-f-]{8,64}$`)
)

// Picture is one picture the phone sent. The JPEG is in a file beside its record.
type Picture struct {
	ID       string    `json:"id"`
	Received time.Time `json:"received"`
	Note     string    `json:"note,omitempty"`
	Width    int       `json:"width"`
	Height   int       `json:"height"`
}

// Store keeps the pairing secrets and the last few pictures in one private folder.
type Store struct {
	dir string
	now func() time.Time
	// One key at a time: requests that arrive together before there is a key must all meet the same one.
	key sync.Mutex
}

func openStore(dir string) (*Store, error) {
	if dir == "" {
		base, err := os.UserConfigDir()
		if err != nil {
			return nil, err
		}
		dir = filepath.Join(base, "Avenkin Desk")
	}
	s := &Store{dir: dir, now: time.Now}
	if err := os.MkdirAll(s.pictures(), 0o700); err != nil {
		return nil, err
	}
	// MkdirAll leaves an existing folder's permissions alone.
	for _, d := range []string{s.dir, s.pictures()} {
		if err := os.Chmod(d, 0o700); err != nil {
			return nil, err
		}
	}
	return s, nil
}

func (s *Store) pictures() string        { return filepath.Join(s.dir, "pictures") }
func (s *Store) path(name string) string { return filepath.Join(s.dir, name) }

// writePrivate replaces a file whole, readable by this user only.
func writePrivate(path string, data []byte) error {
	f, err := os.CreateTemp(filepath.Dir(path), ".new-*") // 0600
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if _, err = f.Write(data); err == nil {
		err = f.Sync()
	}
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), path)
}

// Token is the paired phone's key, made on first use.
func (s *Store) Token() (string, error) {
	s.key.Lock()
	defer s.key.Unlock()
	data, err := os.ReadFile(s.path("token"))
	if err == nil {
		if t := strings.TrimSpace(string(data)); len(t) >= 43 {
			return t, nil
		}
		return "", fmt.Errorf("the saved key in %s is damaged: run pair --new", s.path("token"))
	}
	if !errors.Is(err, os.ErrNotExist) {
		return "", err
	}
	return s.makeToken()
}

// NewToken replaces the key, which shuts out a phone paired before.
func (s *Store) NewToken() (string, error) {
	s.key.Lock()
	defer s.key.Unlock()
	return s.makeToken()
}

func (s *Store) makeToken() (string, error) {
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		return "", err
	}
	t := base64.RawURLEncoding.EncodeToString(raw)
	if err := writePrivate(s.path("token"), []byte(t+"\n")); err != nil {
		return "", err
	}
	_ = os.Remove(s.path("phone"))
	return t, nil
}

// Port is the one chosen with --port, or the usual one.
func (s *Store) Port() int {
	data, err := os.ReadFile(s.path("port"))
	if n, bad := strconv.Atoi(strings.TrimSpace(string(data))); err == nil && bad == nil && n > 0 && n <= 65535 {
		return n
	}
	return defaultPort
}

func (s *Store) SetPort(port int) error {
	return writePrivate(s.path("port"), []byte(strconv.Itoa(port)+"\n"))
}

// Add saves one picture, and says whether it is new. The same id sent again is the phone retrying,
// and changes nothing.
func (s *Store) Add(id, note string, data []byte) (Picture, bool, error) {
	if !idPattern.MatchString(id) {
		return Picture{}, false, errBadID
	}
	id = strings.ToLower(id)
	if len(data) == 0 || len(data) > maxPictureBytes {
		return Picture{}, false, errBadPicture
	}
	config, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || config.Width <= 0 || config.Height <= 0 || config.Width*config.Height > maxPicturePixels {
		return Picture{}, false, errBadPicture
	}
	if p, err := s.record(id); err == nil {
		return p, false, nil
	}
	p := Picture{ID: id, Received: s.now().UTC(), Note: cleanNote(note), Width: config.Width, Height: config.Height}
	record, err := json.Marshal(p)
	if err != nil {
		return Picture{}, false, err
	}
	// The record goes last: a picture is listed only once it is whole.
	if err := writePrivate(filepath.Join(s.pictures(), id+".jpg"), data); err != nil {
		return Picture{}, false, err
	}
	if err := writePrivate(filepath.Join(s.pictures(), id+".json"), record); err != nil {
		return Picture{}, false, err
	}
	s.Prune()
	return p, true, nil
}

func (s *Store) record(id string) (Picture, error) {
	var p Picture
	data, err := os.ReadFile(filepath.Join(s.pictures(), id+".json"))
	if err != nil {
		return p, err
	}
	if err := json.Unmarshal(data, &p); err != nil {
		return p, err
	}
	if p.ID != id {
		return p, errBadID
	}
	return p, nil
}

// List is what may still be shown, newest first.
func (s *Store) List() []Picture {
	entries, _ := os.ReadDir(s.pictures())
	var list []Picture
	for _, e := range entries {
		id, ok := strings.CutSuffix(e.Name(), ".json")
		if !ok || !idPattern.MatchString(id) {
			continue
		}
		if p, err := s.record(id); err == nil && s.now().Sub(p.Received) < keepFor {
			list = append(list, p)
		}
	}
	sort.Slice(list, func(i, j int) bool { return list[i].Received.After(list[j].Received) })
	if len(list) > keepPictures {
		list = list[:keepPictures]
	}
	return list
}

// Get is one picture and its JPEG; an empty id means the newest.
func (s *Store) Get(id string) (Picture, []byte, error) {
	for _, p := range s.List() {
		if id == "" || p.ID == strings.ToLower(id) {
			data, err := os.ReadFile(filepath.Join(s.pictures(), p.ID+".jpg"))
			return p, data, err
		}
	}
	return Picture{}, nil, os.ErrNotExist
}

// Prune deletes what List no longer shows, and leftovers of a write that was cut off.
func (s *Store) Prune() {
	kept := map[string]bool{}
	for _, p := range s.List() {
		kept[p.ID] = true
	}
	entries, _ := os.ReadDir(s.pictures())
	for _, e := range entries {
		id := strings.TrimSuffix(strings.TrimSuffix(e.Name(), ".json"), ".jpg")
		if kept[id] {
			continue
		}
		// A picture being written has no record yet, so leave anything recent.
		if info, err := e.Info(); err == nil && !e.IsDir() &&
			(strings.HasSuffix(e.Name(), ".json") || s.now().Sub(info.ModTime()) > time.Minute) {
			os.Remove(filepath.Join(s.pictures(), e.Name()))
		}
	}
}

// Clear deletes every picture.
func (s *Store) Clear() error {
	if err := os.RemoveAll(s.pictures()); err != nil {
		return err
	}
	return os.MkdirAll(s.pictures(), 0o700)
}

// cleanNote drops control and invisible characters, which could hide text from the reader.
func cleanNote(note string) string {
	note = strings.Map(func(r rune) rune {
		if r == '\n' || r == '\t' {
			return ' '
		}
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || r == unicode.ReplacementChar {
			return -1
		}
		return r
	}, note)
	runes := []rune(strings.TrimSpace(note))
	if len(runes) > maxNoteRunes {
		runes = runes[:maxNoteRunes]
	}
	return string(runes)
}
