package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
)

// The phone's side of a question: the run endpoints of docs/agent-harness-wire-contract.md.

var requestPattern = regexp.MustCompile(`^[0-9A-Za-z-]{8,64}$`)

func (r *receiver) routes(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/sessions", func(w http.ResponseWriter, _ *http.Request) {
		answer(w, http.StatusOK, map[string]any{"ok": true, "sessions": r.hub.names()})
	})
	r.messageRoutes(mux)
	r.askRoutes(mux)
	mux.HandleFunc("POST /v1/runs", r.start)
	mux.HandleFunc("GET /v1/runs/{id}", func(w http.ResponseWriter, req *http.Request) {
		if !r.held(req) {
			return
		}
		v, err := r.hub.look(req.PathValue("id"))
		if err != nil {
			r.refuseRun(w, err)
			return
		}
		send(w, http.StatusOK, v)
	})
	mux.HandleFunc("POST /v1/runs/{id}/answer", r.decide)
	mux.HandleFunc("POST /v1/runs/{id}/cancel", func(w http.ResponseWriter, req *http.Request) {
		if err := r.hub.cancel(req.PathValue("id")); err != nil {
			r.refuseRun(w, err)
			return
		}
		answer(w, http.StatusOK, map[string]any{"ok": true})
	})
}

func (r *receiver) start(w http.ResponseWriter, req *http.Request) {
	var body struct {
		Prompt  string `json:"prompt"`
		Project string `json:"project"`
		Image   []byte `json:"image"`
		// How often the person wants to hear how it goes. Left out, they don't.
		CheckIns int `json:"checkInMinutes"`
	}
	if !read(w, req, maxBodyBytes, &body) {
		return
	}
	request := req.Header.Get("Idempotency-Key")
	if request != "" && !requestPattern.MatchString(request) {
		refuse(w, http.StatusBadRequest, "bad_request")
		return
	}
	var picture string
	if len(body.Image) > 0 {
		// Nothing is kept for a question that can't be asked.
		if err := r.hub.canAsk(request, body.Project); err != nil {
			r.refuseRun(w, err)
			return
		}
		id := request
		if !idPattern.MatchString(id) {
			id = newID()
		}
		p, fresh, err := r.store.Add(id, "", body.Image)
		if errors.Is(err, errBadPicture) {
			refuse(w, http.StatusBadRequest, "bad_picture")
			return
		} else if err != nil {
			refuse(w, http.StatusInternalServerError, "not_saved")
			return
		}
		if fresh && r.received != nil {
			r.received(p)
		}
		picture = p.ID
	}
	v, err := r.hub.ask(request, body.Prompt, body.Project, picture, body.CheckIns)
	if err != nil {
		r.refuseRun(w, err)
		return
	}
	send(w, http.StatusOK, v)
}

func (r *receiver) decide(w http.ResponseWriter, req *http.Request) {
	var body struct {
		Decision string `json:"decision"`
		Question string `json:"questionId"`
		Reply    string `json:"replyId"`
	}
	if !read(w, req, 16<<10, &body) {
		return
	}
	if len(body.Reply) > 200 || (body.Decision != "approve" && body.Decision != "deny") {
		refuse(w, http.StatusBadRequest, "bad_request")
		return
	}
	if err := r.hub.decide(req.PathValue("id"), body.Question, body.Reply, body.Decision == "approve"); err != nil {
		r.refuseRun(w, err)
		return
	}
	answer(w, http.StatusOK, map[string]any{"ok": true})
}

func (r *receiver) refuseRun(w http.ResponseWriter, err error) {
	status := http.StatusConflict
	body := map[string]any{"ok": false, "error": err.Error()}
	switch {
	case errors.Is(err, errNoRun):
		status = http.StatusNotFound
	case errors.Is(err, errBadQuestion), errors.Is(err, errBadCheckIn):
		status = http.StatusBadRequest
	case errors.Is(err, errWhichSession):
		body["sessions"] = r.hub.names()
	}
	answer(w, status, body)
}

// read decodes a body of at most limit bytes, or answers why not.
func read(w http.ResponseWriter, req *http.Request, limit int64, into any) bool {
	err := json.NewDecoder(http.MaxBytesReader(w, req.Body, limit)).Decode(into)
	var tooLarge *http.MaxBytesError
	switch {
	case errors.As(err, &tooLarge):
		refuse(w, http.StatusRequestEntityTooLarge, "too_large")
	case err != nil:
		refuse(w, http.StatusBadRequest, "bad_request")
	default:
		return true
	}
	return false
}
