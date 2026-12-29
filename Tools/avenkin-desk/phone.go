package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

// The phones that may reach this computer. Each has a key of its own, which it gets once in exchange for the
// code it scanned; only the key's hash is kept here. A phone is two files in the folder "phones":
//
//	<id>.json   made when it pairs and never written again, so that a phone being removed can't come back
//	<id>.heard  its owner's name; the file's own time is when the phone was last heard from
//
// The phone calls when it has something to say and to fetch what waits for it; nothing stays open between,
// so the last call is all there is to know about whether it is here.

const (
	// The phone asks for messages every half minute while Avenkin is in use.
	phoneIsHere   = 90 * time.Second
	notePhoneEach = 5 * time.Second

	// The menu has a line for each, so that every one can be removed there.
	maxPhones      = 10
	maxDeviceRunes = 20
	maxPairBytes   = 2 << 10

	// The name its owner gave themselves in Avenkin, when they gave one. Written as in a web address, so
	// any alphabet fits.
	ownerHeader = "Avenkin-Owner"
)

var (
	errWrongCode     = errors.New("wrong_code")
	errTooManyPhones = errors.New("too_many_phones")
	phoneIDPattern   = regexp.MustCompile(`^[0-9a-f]{16}$`)
	// What a key that names no phone is compared with, so that it takes as long to refuse.
	nobodysHash = strings.Repeat("0", 64)
)

// pairedPhone is one phone's record.
type pairedPhone struct {
	ID     string    `json:"id"`
	Hash   string    `json:"hash"`
	Added  time.Time `json:"added"`
	Device string    `json:"device"` // such as "iPad"; empty for a phone that didn't say
	// Old is a phone paired before 0.6.0, whose key was in the code itself.
	Old bool `json:"old"`

	owner string
	heard time.Time
}

func (s *Store) phoneFile(name string) string { return filepath.Join(s.dir, "phones", name) }

// readyPhones makes the folder for the phones, and turns the one key of versions before 0.6.0 into a phone's
// record. That phone keeps working until one pairs with a new code.
func (s *Store) readyPhones() (firstRun, upgraded bool, err error) {
	_, noFolder := os.Stat(s.phoneFile(""))
	if err := os.MkdirAll(s.phoneFile(""), 0o700); err != nil {
		return false, false, err
	}
	if err := os.Chmod(s.phoneFile(""), 0o700); err != nil {
		return false, false, err
	}
	data, err := os.ReadFile(s.path("token"))
	if errors.Is(err, os.ErrNotExist) {
		return errors.Is(noFolder, os.ErrNotExist), false, nil
	} else if err != nil {
		return false, false, err
	}
	// A shorter one is damaged, and let nobody in.
	if key := strings.TrimSpace(string(data)); len(key) >= 43 {
		hash, id := hashOf(key), ""
		for _, p := range s.phones() {
			if p.Old && p.Hash == hash { // this was cut off half way
				id = p.ID
			}
		}
		if id == "" {
			if id, err = s.keepPhone(pairedPhone{Hash: hash, Old: true}); err != nil {
				return false, false, err
			}
		}
		_ = os.Rename(s.path("phone"), s.phoneFile(id+".heard")) // there may be none
		upgraded = true
	}
	if err := os.Remove(s.path("token")); err != nil {
		return false, false, err
	}
	_ = os.Remove(s.path("phone"))
	return false, upgraded, nil
}

func (s *Store) keepPhone(p pairedPhone) (id string, err error) {
	if p.ID == "" {
		p.ID = newID()[:16]
	}
	p.Added = s.now().UTC()
	data, err := json.Marshal(p)
	if err != nil {
		return "", err
	}
	return p.ID, writePrivate(s.phoneFile(p.ID+".json"), data)
}

// addPhone gives a phone its key. This is the only time the key itself is here.
func (s *Store) addPhone(owner, device string) (key string, err error) {
	id := newID()[:16]
	key = id + "." + newSecret(32)
	if _, err := s.keepPhone(pairedPhone{ID: id, Hash: hashOf(key), Device: cleanDevice(device)}); err != nil {
		return "", err
	}
	s.noteHeard(id, cleanLine(owner, maxNameRunes))
	return key, nil
}

func cleanDevice(word string) string {
	r := []rune(cleanLine(word, maxDeviceRunes))
	return strings.TrimSpace(string(r[:min(len(r), maxDeviceRunes)]))
}

func (s *Store) phoneRecord(id string) (pairedPhone, bool) {
	var p pairedPhone
	if !phoneIDPattern.MatchString(id) {
		return p, false
	}
	data, err := os.ReadFile(s.phoneFile(id + ".json"))
	return p, err == nil && json.Unmarshal(data, &p) == nil && p.ID == id
}

// phones is every paired phone, the first to pair first.
func (s *Store) phones() []pairedPhone {
	entries, _ := os.ReadDir(s.phoneFile(""))
	var list []pairedPhone
	for _, e := range entries {
		if id, ok := strings.CutSuffix(e.Name(), ".heard"); ok {
			// Left by a phone that called as it was being removed.
			if _, err := os.Stat(s.phoneFile(id + ".json")); errors.Is(err, os.ErrNotExist) {
				_ = os.Remove(s.phoneFile(e.Name()))
			}
			continue
		}
		id, ok := strings.CutSuffix(e.Name(), ".json")
		if !ok {
			continue
		}
		if p, ok := s.phoneRecord(id); ok {
			p.owner, p.heard = s.lastHeard(id)
			list = append(list, p)
		}
	}
	slices.SortFunc(list, func(a, b pairedPhone) int {
		if c := a.Added.Compare(b.Added); c != 0 {
			return c
		}
		return strings.Compare(a.ID, b.ID)
	})
	return list
}

// phoneWith is the phone whose key this request carries. It reads the record each time, so a phone that was
// removed is shut out at once, whoever removed it.
func (s *Store) phoneWith(authorization string) (id string, ok bool) {
	key, bearer := strings.CutPrefix(authorization, "Bearer ")
	if !bearer {
		return "", false
	}
	got, want := hashOf(key), nobodysHash
	id, _, dotted := strings.Cut(key, ".")
	if dotted {
		if p, found := s.phoneRecord(id); found && !p.Old {
			want = p.Hash
		}
		return id, sameHash(got, want)
	}
	// A key from before phones had one each doesn't say whose it is.
	for _, p := range s.phones() {
		if p.Old && sameHash(got, p.Hash) {
			id, want = p.ID, p.Hash
		}
	}
	return id, sameHash(got, want)
}

// removePhone shuts a phone out.
func (s *Store) removePhone(id string) error {
	if !phoneIDPattern.MatchString(id) {
		return errors.New("there is no such phone")
	}
	return s.removePhoneFiles(id)
}

func (s *Store) removePhoneFiles(id string) error {
	if err := os.Remove(s.phoneFile(id + ".json")); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	_ = os.Remove(s.phoneFile(id + ".heard"))
	return nil
}

// removeAllPhones goes by the files, so that a record that can't be read goes too.
func (s *Store) removeAllPhones() error {
	entries, err := os.ReadDir(s.phoneFile(""))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	for _, e := range entries {
		if id, ok := strings.CutSuffix(e.Name(), ".json"); ok {
			err = errors.Join(err, s.removePhoneFiles(id))
		}
	}
	return err
}

// heardPhone notes a call from a phone, and whose it is.
func (s *Store) heardPhone(id, owner string) {
	if name, err := url.PathUnescape(owner); err == nil {
		owner = cleanLine(name, maxNameRunes)
	} else {
		owner = ""
	}
	if last, heard := s.lastHeard(id); s.now().Sub(heard) < notePhoneEach && owner == last {
		return
	}
	s.noteHeard(id, owner)
}

func (s *Store) noteHeard(id, owner string) {
	path := s.phoneFile(id + ".heard")
	if err := writePrivate(path, []byte(owner)); err == nil {
		_ = os.Chtimes(path, s.now(), s.now())
	}
}

// lastHeard is the zero time for a phone that hasn't called.
func (s *Store) lastHeard(id string) (owner string, heard time.Time) {
	info, err := os.Stat(s.phoneFile(id + ".heard"))
	if err != nil {
		return "", time.Time{}
	}
	name, _ := os.ReadFile(s.phoneFile(id + ".heard"))
	return string(name), info.ModTime()
}

// pair is the one address that answers without a key: it swaps the code a phone scanned for the phone's own.
func (r *receiver) pair(w http.ResponseWriter, req *http.Request) {
	var body struct {
		Code   string `json:"code"`
		Owner  string `json:"owner"`
		Device string `json:"device"`
	}
	if !read(w, req, maxPairBytes, &body) {
		return
	}
	key, err := r.pairPhone(body.Code, body.Owner, body.Device)
	switch {
	case errors.Is(err, errWrongCode), errors.Is(err, errTooManyPhones):
		refuse(w, http.StatusForbidden, err.Error())
		return
	case err != nil:
		refuse(w, http.StatusInternalServerError, "not_saved")
		return
	}
	if r.paired != nil {
		r.paired(phoneName(cleanLine(body.Owner, maxNameRunes), cleanDevice(body.Device)))
	}
	answer(w, http.StatusOK, map[string]any{"ok": true, "key": key, "name": r.name})
}

func (r *receiver) pairPhone(code, owner, device string) (string, error) {
	// One at a time, so that a code sent twice at once gives one key.
	r.pairing.Lock()
	defer r.pairing.Unlock()
	// A wrong guess leaves the code alone: otherwise anyone on the network could keep a phone from pairing.
	if !r.store.codeFits(code) {
		return "", errWrongCode
	}
	var old []string
	list := r.store.phones()
	for _, p := range list {
		if p.Old {
			old = append(old, p.ID)
		}
	}
	if len(list)-len(old) >= maxPhones {
		return "", errTooManyPhones
	}
	if os.Remove(r.store.path("pairing")) != nil {
		return "", errWrongCode
	}
	key, err := r.store.addPhone(owner, device)
	if err != nil {
		return "", err
	}
	// The old code never ran out, so its key goes as soon as there is a better one.
	for _, id := range old {
		_ = r.store.removePhone(id)
	}
	return key, nil
}

// phoneName is what a phone is called: "Zoë's iPad", or "iPad", or "Phone" when it said nothing.
func phoneName(owner, device string) string {
	switch {
	case owner != "" && device != "":
		return owner + "'s " + device
	case owner != "":
		return owner + "'s phone"
	case device != "":
		return device
	}
	return "Phone"
}

func (p pairedPhone) name() string { return phoneName(p.owner, p.Device) }

// lastHere is when a phone was last here, in words, and whether it is here now.
func lastHere(heard, now time.Time) (string, bool) {
	heard, now = heard.Local(), now.Local()
	switch {
	case heard.IsZero():
		return "not here yet", false
	case now.Sub(heard) < phoneIsHere:
		return "connected", true
	case heard.Format(time.DateOnly) == now.Format(time.DateOnly):
		return "last here at " + heard.Format("15:04"), false
	}
	return "last here on " + heard.Format("2 January"), false
}

func phoneLine(name string, heard, now time.Time) (string, bool) {
	when, here := lastHere(heard, now)
	if here {
		return name + " " + when, true
	}
	return name + ", " + when, false
}

// topLine is what the top of the menu says: the phone heard from last, and whether it is here now.
func topLine(list []pairedPhone, now time.Time) (string, bool) {
	var last pairedPhone
	for _, p := range list {
		if p.heard.After(last.heard) {
			last = p
		}
	}
	if last.heard.IsZero() {
		return "Ready for your phone", false
	}
	return phoneLine(last.name(), last.heard, now)
}

// pairedLine is a phone's own line in the menu.
func pairedLine(p pairedPhone, now time.Time) string {
	if p.Old {
		return "Phone paired with an old code"
	}
	line, _ := phoneLine(p.name(), p.heard, now)
	return line
}

// pairedWhen tells two of the same kind apart. When an old one paired was never written down.
func pairedWhen(p pairedPhone) string {
	if p.Old {
		return "Paired before version 0.6.0"
	}
	return "Paired on " + p.Added.Local().Format("2 January at 15:04")
}

// pairedNotice is what the person is told when a phone pairs, in case it wasn't theirs.
func pairedNotice(name string) (title, message string) {
	return "A phone was paired", aPhone(name) + " can now reach this computer. If that wasn't you, open Paired Phones in the menu and remove it."
}

// aPhone is a phone's name at the start of a sentence: "Zoë's iPad", "An iPad", "A phone".
func aPhone(name string) string {
	switch {
	case strings.Contains(name, "'s "):
		return name
	case name == "Phone":
		return "A phone"
	case strings.ContainsRune("AEIOUaeiou", []rune(name)[0]):
		return "An " + name
	}
	return "A " + name
}

const (
	upgradeTitle = "Pair your phone again"
	upgradeWords = "Avenkin Desk now gives each phone its own key, from a code that works once. " +
		"Your phone keeps working for now with the old code, which never expired. "
	upgradeInMenu     = upgradeWords + "To retire it, choose Connect a Phone and scan the new code in the newest Avenkin."
	upgradeInTerminal = upgradeWords + "To retire it, run avenkin-desk pair and scan the new code in the newest Avenkin."
)

// phonesCommand is `avenkin-desk phones`, which lists the phones, and `phones remove`.
func phonesCommand(store *Store, args []string, out io.Writer) error {
	list := store.phones()
	switch {
	case len(args) == 0:
		if len(list) == 0 {
			fmt.Fprintln(out, "No phone is paired.")
		}
		for i, p := range list {
			fmt.Fprintf(out, "%d. %s\n", i+1, listedPhone(p, store.now()))
		}
		return nil
	case len(args) != 2 || args[0] != "remove":
		fmt.Fprint(out, usage)
		return errors.New("that command wasn't understood")
	case args[1] == "all":
		if err := store.removeAllPhones(); err != nil {
			return err
		}
		if len(list) == 0 {
			fmt.Fprintln(out, "No phone is paired.")
		}
		for _, p := range list {
			fmt.Fprintf(out, "Removed: %s\n", listedPhone(p, store.now()))
		}
		return nil
	}
	n, err := strconv.Atoi(args[1])
	if err != nil || n < 1 || n > len(list) {
		return fmt.Errorf("there is no phone number %q. avenkin-desk phones lists them", args[1])
	}
	if err := store.removePhone(list[n-1].ID); err != nil {
		return err
	}
	fmt.Fprintf(out, "Removed: %s\n", listedPhone(list[n-1], store.now()))
	return nil
}

func listedPhone(p pairedPhone, now time.Time) string {
	paired := "paired on " + p.Added.Local().Format("2 January 2006 at 15:04")
	if p.Old {
		paired = "paired with an old code"
	}
	when, _ := lastHere(p.heard, now)
	return p.name() + ", " + paired + ", " + when
}
