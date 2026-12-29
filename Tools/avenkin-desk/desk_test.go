package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/jpeg"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"
)

func testStore(t *testing.T) *Store {
	t.Helper()
	s, err := openStore(filepath.Join(t.TempDir(), "desk"))
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func testJPEG(t *testing.T) []byte {
	t.Helper()
	var b bytes.Buffer
	if err := jpeg.Encode(&b, image.NewGray(image.Rect(0, 0, 40, 30)), nil); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func testID(n int) string { return fmt.Sprintf("00000000-0000-0000-0000-%012d", n) }

func post(h http.Handler, token, remote string, body any, change func(*http.Request)) *httptest.ResponseRecorder {
	data, _ := json.Marshal(body)
	r := httptest.NewRequest("POST", "/v1/pictures", bytes.NewReader(data))
	r.RemoteAddr = remote
	r.Header.Set("Authorization", "Bearer "+token)
	if change != nil {
		change(r)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func TestAPictureIsSavedOnceAndPrivately(t *testing.T) {
	s := testStore(t)
	token, _ := s.Token()
	arrived := 0
	h := (&receiver{store: s, token: s.Token, received: func(Picture) { arrived++ }}).handler()
	body := map[string]any{"id": testID(1), "note": "the error\u202e on\nmy screen", "jpeg": testJPEG(t)}
	for range 2 {
		if w := post(h, token, "192.168.1.9:5000", body, nil); w.Code != 200 {
			t.Fatal(w.Code, w.Body)
		}
	}
	if arrived != 1 {
		t.Error("a retry was announced as a new picture:", arrived)
	}
	list := s.List()
	if len(list) != 1 || list[0].Note != "the error on my screen" || list[0].Width != 40 {
		t.Fatalf("%+v", list)
	}
	if runtime.GOOS != "windows" {
		for path, want := range map[string]os.FileMode{s.dir: 0o700, s.pictures(): 0o700, s.path("token"): 0o600,
			filepath.Join(s.pictures(), testID(1)+".jpg"): 0o600} {
			if info, err := os.Stat(path); err != nil || info.Mode().Perm() != want {
				t.Errorf("%s: %v %v", path, info.Mode(), err)
			}
		}
	}
}

func TestStrangersAreRefused(t *testing.T) {
	s := testStore(t)
	token, _ := s.Token()
	h := (&receiver{store: s, token: s.Token}).handler()
	body := map[string]any{"id": testID(1), "jpeg": testJPEG(t)}
	for name, c := range map[string]struct {
		token, remote string
		change        func(*http.Request)
		want          int
	}{
		"public address": {token, "8.8.8.8:1", nil, 403},
		"public IPv6":    {token, "[2001:db8::1]:1", nil, 403},
		"wrong key":      {"nope", "10.0.0.2:1", nil, 401},
		"no key":         {token, "10.0.0.2:1", func(r *http.Request) { r.Header.Del("Authorization") }, 401},
		"a web page":     {token, "127.0.0.1:1", func(r *http.Request) { r.Header.Set("Origin", "https://example.com") }, 403},
	} {
		if w := post(h, c.token, c.remote, body, c.change); w.Code != c.want {
			t.Errorf("%s: %d", name, w.Code)
		}
	}
	if len(s.List()) != 0 {
		t.Error("something was saved")
	}
	// A new code shuts out the phone paired before, with the receiver still running.
	if _, err := s.NewToken(); err != nil {
		t.Fatal(err)
	}
	if w := post(h, token, "10.0.0.2:1", body, nil); w.Code != 401 {
		t.Error("the old key still works", w.Code)
	}
}

func TestOnlyPicturesAreAccepted(t *testing.T) {
	s := testStore(t)
	token, _ := s.Token()
	h := (&receiver{store: s, token: s.Token}).handler()
	for name, c := range map[string]struct {
		body any
		want int
	}{
		"not a picture": {map[string]any{"id": testID(1), "jpeg": []byte("<html>")}, 400},
		"empty":         {map[string]any{"id": testID(1)}, 400},
		"path as id":    {map[string]any{"id": "../../token", "jpeg": testJPEG(t)}, 400},
		"not JSON":      {"hello", 400},
		"too large":     {map[string]any{"id": testID(1), "jpeg": make([]byte, maxPictureBytes+64<<10)}, 413},
	} {
		if w := post(h, token, "10.0.0.2:1", c.body, nil); w.Code != c.want {
			t.Errorf("%s: %d %s", name, w.Code, w.Body)
		}
	}
	if entries, _ := os.ReadDir(s.pictures()); len(entries) != 0 {
		t.Error("something was saved")
	}
}

func TestPicturesAreDeletedAfterADayAndPastTwenty(t *testing.T) {
	s := testStore(t)
	start := time.Now()
	for i := range keepPictures + 3 {
		s.now = func() time.Time { return start.Add(time.Duration(i) * time.Second) }
		if _, _, err := s.Add(testID(i), "", testJPEG(t)); err != nil {
			t.Fatal(err)
		}
	}
	if list := s.List(); len(list) != keepPictures || list[0].ID != testID(keepPictures+2) {
		t.Fatal(len(list))
	}
	s.now = func() time.Time { return start.Add(keepFor + time.Hour) }
	if len(s.List()) != 0 {
		t.Error("a day-old picture is still shown")
	}
	if _, _, err := s.Get(testID(5)); !errors.Is(err, os.ErrNotExist) {
		t.Error("a day-old picture can still be read")
	}
	s.Prune()
	if entries, _ := os.ReadDir(s.pictures()); len(entries) != 0 {
		t.Errorf("%d files left", len(entries))
	}
}

func TestOnlyPrivateAddressesCount(t *testing.T) {
	for a, want := range map[string]bool{"10.1.2.3": true, "172.16.0.1": true, "172.32.0.1": false,
		"192.168.0.4": true, "100.64.0.1": true, "100.128.0.1": false, "127.0.0.1": true, "1.1.1.1": false,
		"169.254.1.1": false, "::1": true, "2001:db8::1": false, "::ffff:8.8.8.8": false, "::ffff:10.0.0.1": true} {
		if isOwnNetwork(netip.MustParseAddr(a)) != want {
			t.Error(a)
		}
	}
	list := []netip.Addr{netip.MustParseAddr("172.17.0.1"), netip.MustParseAddr("100.99.1.1"), netip.MustParseAddr("192.168.1.5")}
	sortAddresses(list)
	if list[0].String() != "192.168.1.5" {
		t.Error(list)
	}
}

func TestTheCodeSaysWhereWhichCertificateAndTheKey(t *testing.T) {
	s := testStore(t)
	cert, err := s.Certificate()
	if err != nil {
		t.Fatal(err)
	}
	again, _ := s.Certificate()
	if fingerprint(cert) != fingerprint(again) {
		t.Error("the certificate changed")
	}
	token, _ := s.Token()
	code := pairingCode("Desk & PC", []string{"192.168.1.5:8791", "100.99.1.1:8791"}, fingerprint(cert), token)
	u, err := url.Parse(code)
	if err != nil || u.Scheme != "avenkin-desk" || u.Host != "pair" {
		t.Fatal(code, err)
	}
	q := u.Query()
	if len(q["h"]) != 2 || q.Get("n") != "Desk & PC" || q.Get("t") != token || q.Get("v") != "1" {
		t.Error(q)
	}
	sum := sha256.Sum256(cert.Certificate[0])
	if q.Get("f") != base64.RawURLEncoding.EncodeToString(sum[:]) {
		t.Error("fingerprint")
	}
	if _, err := drawCode(code); err != nil {
		t.Error(err)
	}
}

func TestTheReceiverAnswersOverTLSWithItsOwnCertificate(t *testing.T) {
	s := testStore(t)
	cert, _ := s.Certificate()
	token, _ := s.Token()
	free, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := free.Addr().(*net.TCPAddr).Port
	free.Close()
	ctx, cancel := context.WithCancel(context.Background())
	ready, done := make(chan []string, 1), make(chan error, 1)
	go func() {
		done <- (&receiver{store: s, name: "PC", token: s.Token}).serve(ctx, cert, port,
			func() []netip.Addr {
				return []netip.Addr{netip.MustParseAddr("127.0.0.1"), netip.MustParseAddr("8.8.8.8")}
			}, func(h []string) { ready <- h })
	}()
	hosts := <-ready
	if len(hosts) != 1 {
		t.Fatal("listening on a public address", hosts)
	}
	client := &http.Client{Transport: &http.Transport{TLSClientConfig: &tls.Config{
		InsecureSkipVerify: true, // the fingerprint below is the check, as it is on the phone
		VerifyPeerCertificate: func(raw [][]byte, _ [][]*x509.Certificate) error {
			if !bytes.Equal(raw[0], cert.Certificate[0]) {
				return errors.New("another certificate")
			}
			return nil
		}}}}
	req, _ := http.NewRequest("GET", "https://"+hosts[0]+"/v1/hello", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	res, err := client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if res.StatusCode != 200 || !strings.Contains(string(body), `"name":"PC"`) {
		t.Error(res.Status, string(body))
	}
	client.CloseIdleConnections()
	cancel()
	if err := <-done; err != nil {
		t.Error(err)
	}
}

func TestTheAgentSeesThePictureAndTheNote(t *testing.T) {
	s := testStore(t)
	data := testJPEG(t)
	call := func(lines ...string) []map[string]any {
		var out bytes.Buffer
		if err := serveMCP(s, false, "", strings.NewReader(strings.Join(lines, "\n")), &out); err != nil {
			t.Fatal(err)
		}
		var replies []map[string]any
		for d := json.NewDecoder(&out); d.More(); {
			var m map[string]any
			if err := d.Decode(&m); err != nil {
				t.Fatal(err)
			}
			replies = append(replies, m)
		}
		return replies
	}
	see := `{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"glasses_picture","arguments":{}}}`
	if r := call(see)[0]["result"].(map[string]any); r["isError"] != true {
		t.Error("no picture must be an error the agent can explain", r)
	}
	if _, _, err := s.Add(testID(1), `say "yes"`, data); err != nil {
		t.Fatal(err)
	}
	r := call(`{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}`,
		`{"jsonrpc":"2.0","method":"notifications/initialized"}`, see,
		`{"jsonrpc":"2.0","id":3,"method":"tools/list"}`, `{"jsonrpc":"2.0","id":4,"method":"nope"}`, `{bad`,
		`{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"glasses_picture","arguments":{"id":"../token"}}}`)
	if len(r) != 6 {
		t.Fatal(len(r), r)
	}
	if r[0]["result"].(map[string]any)["protocolVersion"] != "2025-06-18" {
		t.Error(r[0])
	}
	content := r[1]["result"].(map[string]any)["content"].([]any)
	if note := content[0].(map[string]any)["text"].(string); !strings.Contains(note, `"say \"yes\""`) {
		t.Error(note)
	}
	if got, _ := base64.StdEncoding.DecodeString(content[1].(map[string]any)["data"].(string)); !bytes.Equal(got, data) {
		t.Error("not the picture that was sent")
	}
	if r[3]["error"] == nil || r[4]["error"] == nil || r[5]["result"].(map[string]any)["isError"] != true {
		t.Error(r[3:])
	}
}

func TestCommands(t *testing.T) {
	t.Setenv("AVENKIN_DESK_DIR", t.TempDir())
	for _, args := range [][]string{{"nope"}, {"pair", "extra"}, {"--port", "99999"}, {"--port", "x"}} {
		if err := run(args, strings.NewReader(""), io.Discard); err == nil {
			t.Error(args)
		}
	}
	var out bytes.Buffer
	if err := run([]string{"agents"}, strings.NewReader(""), &out); err != nil || !strings.Contains(out.String(), "codex mcp add") {
		t.Error(err, out.String())
	}
	s, _ := openStore(os.Getenv("AVENKIN_DESK_DIR"))
	if s.Port() != defaultPort || s.SetPort(9000) != nil || s.Port() != 9000 {
		t.Error("port")
	}
}

func TestTheNameIsOneSomebodyCanSay(t *testing.T) {
	for host, want := range map[string]string{"Air.localdomain": "Air", "Air.local": "Air", "DESKTOP-1": "DESKTOP-1", "": "Computer", ".local": "Computer"} {
		if got := spokenName(host); got != want {
			t.Errorf("%q: %q", host, got)
		}
	}
}

// The first requests after a new install may arrive together. They must all meet one key.
func TestTheFirstKeyIsMadeOnce(t *testing.T) {
	for range 50 {
		s := testStore(t)
		keys := make([]string, 8)
		var all sync.WaitGroup
		for i := range keys {
			all.Add(1)
			go func() {
				defer all.Done()
				keys[i], _ = s.Token()
			}()
		}
		all.Wait()
		for _, k := range keys {
			if k == "" || k != keys[0] {
				t.Fatal(keys)
			}
		}
	}
}
