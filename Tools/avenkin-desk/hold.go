package main

import (
	"context"
	"net/http"
	"strconv"
	"time"
)

// The phone can't be called, so it keeps a request open instead: `?wait=25&since=<change>` is answered as
// soon as there is something new for it, or when the time is up. Each answer names the change it is up to
// date with. A phone that doesn't ask to wait is answered at once, as before.

const longestHold = 25 * time.Second

// change names the state the phone was last told. The caller holds the lock.
func (h *hub) change() string { return h.boot + "-" + strconv.Itoa(h.changes) }

// changed wakes whoever is waiting. The caller holds the lock.
func (h *hub) changed() {
	h.changes++
	close(h.news)
	h.news = make(chan struct{})
}

// hold returns when there is something newer than since, or the time is up. False means the phone hung
// up, so nothing may be counted as fetched.
func (h *hub) hold(ctx context.Context, since string, wait time.Duration) bool {
	timer := time.NewTimer(min(wait, longestHold))
	defer timer.Stop()
	// For what falls due by the clock.
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	for {
		h.mu.Lock()
		h.tidy()
		h.checkIn()
		ready, news := h.stopping || h.change() != since, h.news
		h.mu.Unlock()
		if ready {
			return ctx.Err() == nil
		}
		select {
		case <-ctx.Done():
			return false
		case <-timer.C:
			return true
		case <-news:
		case <-tick.C:
		}
	}
}

// letGo answers every waiting phone, so that quitting doesn't wait for them.
func (h *hub) letGo() {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.stopping = true
	h.changed()
}

// held waits as the request asks to. False means there is nobody left to answer: the phone hung up, or was
// removed while it waited.
func (r *receiver) held(w http.ResponseWriter, req *http.Request) bool {
	seconds, err := strconv.Atoi(req.URL.Query().Get("wait"))
	since := req.URL.Query().Get("since")
	if err != nil || seconds <= 0 || since == "" {
		return true
	}
	if !r.hub.hold(req.Context(), since, time.Duration(min(seconds, 60))*time.Second) {
		return false
	}
	if _, ok := r.store.phoneWith(req.Header.Get("Authorization")); !ok {
		refuse(w, http.StatusUnauthorized, "wrong_key")
		return false
	}
	return true
}
