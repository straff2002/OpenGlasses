package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"net"
	"os"
	"strconv"
	"sync"
	"time"

	"rsc.io/qr"
)

// The code a phone scans works once, for ten minutes. The phone swaps the secret in it for a key of its
// own (phone.go). Only the secret's hash is on disk; the program that made the code keeps the rest.

const (
	codeLasts = 10 * time.Minute
	// A code with less than this left could run out while somebody scans it.
	codeNearlyOver = time.Minute
)

// oneTimeCode is a code this program made: the secret, and the whole of it as the phone reads it.
type oneTimeCode struct{ secret, text string }

// pendingCode is the one code that works now, as it is on disk.
type pendingCode struct {
	Hash    string    `json:"hash"`
	Expires time.Time `json:"expires"`
}

func newSecret(size int) string {
	raw := make([]byte, size)
	if _, err := rand.Read(raw); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(raw)
}

func hashOf(secret string) string {
	sum := sha256.Sum256([]byte(secret))
	return hex.EncodeToString(sum[:])
}

func sameHash(a, b string) bool { return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }

// newCode makes the secret of a new code, which takes the place of any other.
func (s *Store) newCode() (string, error) {
	secret := newSecret(16)
	data, err := json.Marshal(pendingCode{hashOf(secret), s.now().UTC().Add(codeLasts)})
	if err != nil {
		return "", err
	}
	return secret, writePrivate(s.path("pairing"), data)
}

// pending is the code that works now. False means there is none.
func (s *Store) pending() (pendingCode, bool) {
	var p pendingCode
	data, err := os.ReadFile(s.path("pairing"))
	if err != nil || json.Unmarshal(data, &p) != nil || !s.now().Before(p.Expires) {
		return pendingCode{}, false
	}
	return p, true
}

func (s *Store) codeFits(secret string) bool {
	p, live := s.pending()
	return sameHash(hashOf(secret), p.Hash) && live
}

// forgetCode leaves no code that works.
func (s *Store) forgetCode() error {
	if err := os.Remove(s.path("pairing")); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

// makeCode is a new code for the addresses this computer has now.
func makeCode(store *Store, port int) (oneTimeCode, error) {
	cert, err := store.Certificate()
	if err != nil {
		return oneTimeCode{}, err
	}
	var hosts []string
	for _, a := range ownAddresses() {
		hosts = append(hosts, net.JoinHostPort(a.String(), strconv.Itoa(port)))
	}
	if len(hosts) == 0 {
		return oneTimeCode{}, fmt.Errorf("this computer has no home network or Tailscale address for a phone to reach")
	}
	secret, err := store.newCode()
	if err != nil {
		return oneTimeCode{}, err
	}
	return oneTimeCode{secret, pairingCode(computerName(), hosts, fingerprint(cert), secret)}, nil
}

// shownCode is the code in the menu, which is made again whenever it would no longer work.
type shownCode struct {
	store *Store
	make  func() (oneTimeCode, error)
	draw  func(code string) error

	mu    sync.Mutex
	mine  oneTimeCode
	drawn bool
	moved bool // this computer's addresses are no longer the ones in the code
}

type codeStanding int

const (
	codeOver      codeStanding = iota // used, run out, or about to
	codeGood                          // the one that works
	codeElsewhere                     // another one works: `avenkin-desk pair` was run
)

func (s *Store) codeStands(mine oneTimeCode) codeStanding {
	p, live := s.pending()
	switch {
	case !live:
		return codeOver
	case mine.secret == "" || !sameHash(hashOf(mine.secret), p.Hash):
		return codeElsewhere
	case p.Expires.Sub(s.now()) < codeNearlyOver:
		return codeOver
	}
	return codeGood
}

// refresh makes and draws a new code when the menu needs one. A code somebody is showing in a terminal is
// left to be used or run out, and then elsewhere is true.
func (c *shownCode) refresh(moved bool) (elsewhere bool, err error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.moved = c.moved || moved
	switch stands := c.store.codeStands(c.mine); {
	case stands == codeElsewhere:
		return true, nil
	case stands == codeOver || c.moved:
		if err := c.renew(); err != nil {
			return false, err
		}
	}
	return false, c.show()
}

// copy is the code to put on the clipboard. Asked for by the person, so it replaces one in a terminal.
func (c *shownCode) copy() (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.moved || c.store.codeStands(c.mine) != codeGood {
		if err := c.renew(); err != nil {
			return "", err
		}
		_ = c.show() // refresh tries again
	}
	return c.mine.text, nil
}

// forget is the menu closing: nobody can see its code any more.
func (c *shownCode) forget() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.mine.secret != "" && c.store.codeFits(c.mine.secret) {
		_ = c.store.forgetCode()
	}
}

func (c *shownCode) renew() error {
	made, err := c.make()
	if err != nil {
		return err
	}
	c.mine, c.drawn, c.moved = made, false, false
	return nil
}

func (c *shownCode) show() error {
	if c.drawn {
		return nil
	}
	err := c.draw(c.mine.text)
	c.drawn = err == nil
	return err
}

// codeWarning is the two lines under the code in the menu. They are short, because one long line makes the
// menu much wider than the code.
func codeWarning(elsewhere bool) (string, string) {
	if elsewhere {
		return "A newer code is open in a terminal.", "Scan that one, or copy a new one here."
	}
	return "This code works once, for ten minutes.", "It lets a phone reach this computer."
}

// codePicture is the code in black on white, with the clear border a scanner needs.
func codePicture(code string, dot int) (*image.Paletted, error) {
	c, err := qr.Encode(code, qr.L)
	if err != nil {
		return nil, err
	}
	const border = 4
	size := (c.Size + 2*border) * dot
	m := image.NewPaletted(image.Rect(0, 0, size, size), color.Palette{color.White, color.Black})
	for y := range size {
		for x := range size {
			if c.Black(x/dot-border, y/dot-border) {
				m.SetColorIndex(x, y, 1)
			}
		}
	}
	return m, nil
}

func asPNG(m image.Image) ([]byte, error) {
	var b bytes.Buffer
	err := png.Encode(&b, m)
	return b.Bytes(), err
}
