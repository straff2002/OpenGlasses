package main

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"sync"
	"time"
)

// Base64 makes the picture a third larger; the rest is room for the note.
const maxBodyBytes = maxPictureBytes*4/3 + 8<<10

type receiver struct {
	store    *Store
	name     string
	hub      *hub
	past     *pastConversations
	received func(Picture)
	// paired is told the name of a phone that has just paired.
	paired  func(name string)
	pairing sync.Mutex
	// What readyPhones found.
	firstRun, upgraded bool
}

// addresses are what the phone can ask for, with a list of them to check.
type addresses struct {
	*http.ServeMux
	patterns []string
}

func (a *addresses) HandleFunc(pattern string, f http.HandlerFunc) {
	a.patterns = append(a.patterns, pattern)
	a.ServeMux.HandleFunc(pattern, f)
}

func (r *receiver) handler() http.Handler { return r.guard(r.addresses()) }

func (r *receiver) addresses() *addresses {
	mux := &addresses{ServeMux: http.NewServeMux()}
	mux.HandleFunc("POST "+pairPath, r.pair)
	mux.HandleFunc("GET /v1/hello", r.hello)
	mux.HandleFunc("POST /v1/pictures", r.picture)
	if r.hub != nil {
		r.routes(mux)
	}
	return mux
}

// pairPath is the only one answered without a key: a phone goes there to get its key.
const pairPath = "/v1/pair"

func (r *receiver) guard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		peer, err := netip.ParseAddrPort(req.RemoteAddr)
		// A browser always names the page it is on; the phone app never does.
		if err != nil || !isOwnNetwork(peer.Addr()) || req.Header.Get("Origin") != "" {
			refuse(w, http.StatusForbidden, "not_allowed")
			return
		}
		if req.Method == http.MethodPost && req.URL.EscapedPath() == pairPath {
			next.ServeHTTP(w, req)
			return
		}
		id, ok := r.store.phoneWith(req.Header.Get("Authorization"))
		if !ok {
			refuse(w, http.StatusUnauthorized, "wrong_key")
			return
		}
		r.store.heardPhone(id, req.Header.Get(ownerHeader))
		next.ServeHTTP(w, req)
	})
}

func (r *receiver) hello(w http.ResponseWriter, _ *http.Request) {
	answer(w, http.StatusOK, map[string]any{"ok": true, "name": r.name})
}

func (r *receiver) picture(w http.ResponseWriter, req *http.Request) {
	var body struct {
		ID   string `json:"id"`
		Note string `json:"note"`
		JPEG []byte `json:"jpeg"`
	}
	if !read(w, req, maxBodyBytes, &body) {
		return
	}
	p, fresh, err := r.store.Add(body.ID, body.Note, body.JPEG)
	switch {
	case errors.Is(err, errBadID), errors.Is(err, errBadPicture):
		refuse(w, http.StatusBadRequest, "bad_picture")
		return
	case err != nil:
		refuse(w, http.StatusInternalServerError, "not_saved")
		return
	}
	if fresh && r.received != nil {
		r.received(p)
	}
	answer(w, http.StatusOK, map[string]any{"ok": true, "id": p.ID})
}

func answer(w http.ResponseWriter, status int, body map[string]any) { send(w, status, body) }

func send(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func refuse(w http.ResponseWriter, status int, code string) {
	w.Header().Set("Connection", "close")
	answer(w, status, map[string]any{"ok": false, "error": code})
}

// serve listens on each of this machine's private addresses and nowhere else, following them as
// the machine joins and leaves networks.
func (r *receiver) serve(ctx context.Context, cert tls.Certificate, port int,
	addresses func() []netip.Addr, changed func([]string)) error {
	server := &http.Server{
		Handler:           r.handler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       60 * time.Second,
		WriteTimeout:      40 * time.Second, // past the longest hold
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    16 << 10,
		// A stranger's failed handshake is not worth a line on the person's screen.
		ErrorLog: log.New(io.Discard, "", 0),
	}
	if r.hub != nil {
		server.RegisterOnShutdown(r.hub.letGo)
	}
	config := &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS13,
		NextProtos: []string{"http/1.1"}}

	var mu sync.Mutex
	open := map[netip.Addr]net.Listener{}
	refresh := func() error {
		mu.Lock()
		defer mu.Unlock()
		wanted, moved := map[netip.Addr]bool{}, false
		var last error
		var hosts []string
		for _, a := range addresses() {
			if !isOwnNetwork(a) {
				continue
			}
			wanted[a] = true
			host := net.JoinHostPort(a.String(), strconv.Itoa(port))
			if open[a] == nil {
				l, err := net.Listen("tcp", host)
				if err != nil {
					last = err
					continue
				}
				open[a], moved = l, true
				go func() {
					_ = server.Serve(tls.NewListener(l, config))
				}()
			}
			hosts = append(hosts, host)
		}
		for a, l := range open {
			if !wanted[a] {
				l.Close()
				delete(open, a)
				moved = true
			}
		}
		if moved && changed != nil {
			changed(hosts)
		}
		if len(open) == 0 {
			return last
		}
		return nil
	}
	if err := refresh(); err != nil {
		return err
	}
	tick := time.NewTicker(10 * time.Second)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			stop, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()
			return server.Shutdown(stop)
		case <-tick.C:
			_ = refresh()
			r.store.Prune()
		}
	}
}
