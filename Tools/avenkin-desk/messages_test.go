package main

import (
	"bytes"
	"strings"
	"testing"
	"time"
)

func texts(body map[string]any) []string {
	var list []string
	for _, m := range body["messages"].([]any) {
		list = append(list, m.(map[string]any)["text"].(string))
	}
	return list
}

func TestAMessageWaitsUntilThePhoneHasIt(t *testing.T) {
	s, _, h := startDesk(t)
	var said bytes.Buffer
	if err := tell(s, []string{"The", "build finished"}, nil, &said); err != nil || !strings.Contains(said.String(), "hasn't asked") {
		t.Fatal(err, said.String())
	}
	for range 2 { // fetched twice: an answer lost on the way loses nothing
		status, body := phone(t, s, h, "GET", "/v1/messages", nil, "")
		if got := texts(body); status != 200 || len(got) != 1 || got[0] != "The build finished" {
			t.Fatal(status, body)
		}
	}
	said.Reset()
	if err := tell(s, nil, strings.NewReader("--tests: 3 failed\u202e\n"), &said); err != nil || !strings.Contains(said.String(), "last asked") {
		t.Fatal(err, said.String())
	}
	_, body := phone(t, s, h, "GET", "/v1/messages", nil, "")
	first := body["messages"].([]any)[0].(map[string]any)["id"]
	if status, _ := phone(t, s, h, "POST", "/v1/messages/received", map[string]any{"ids": []any{first, "other"}}, ""); status != 200 {
		t.Fatal(status)
	}
	_, body = phone(t, s, h, "GET", "/v1/messages", nil, "")
	if got := texts(body); len(got) != 1 || got[0] != "--tests: 3 failed" {
		t.Fatal(got)
	}
}

func TestWhatCannotBeSentIsSaid(t *testing.T) {
	s, _, h := startDesk(t)
	for words, want := range map[string]string{" \u200b ": "nothing to send", strings.Repeat("é", 301): "this one has 301"} {
		if err := tell(s, []string{words}, nil, &bytes.Buffer{}); err == nil || !strings.Contains(err.Error(), want) {
			t.Fatal(err)
		}
	}
	if _, body := phone(t, s, h, "GET", "/v1/messages", nil, ""); len(texts(body)) != 0 {
		t.Fatal(body)
	}
	alone, err := openStore(shortDir(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := tell(alone, []string{"hello"}, nil, &bytes.Buffer{}); err == nil || !strings.Contains(err.Error(), "isn't running") {
		t.Fatal(err)
	}
}

func TestOldMessagesAndTheOldestOfTooManyGo(t *testing.T) {
	now := time.Now()
	h := newHub(func() time.Time { return now })
	for i := range maxMessages + 2 {
		if _, err := h.leaveMessage(strings.Repeat("x", i+1)); err != nil {
			t.Fatal(err)
		}
	}
	now = now.Add(time.Hour)
	list, _, _ := h.waiting()
	if len(list) != maxMessages || list[0]["text"] != "xxx" || list[0]["ageSeconds"] != 3600 {
		t.Fatal(list)
	}
	now = now.Add(keepMessageFor)
	if list, _, _ := h.waiting(); len(list) != 0 {
		t.Fatal(list)
	}
}
