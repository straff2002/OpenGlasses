package main

import (
	"bytes"
	"os"
	"strings"
	"testing"
)

const installed = "/Applications/Avenkin Desk.app/Contents/MacOS/avenkin-desk"

func TestOnlyTheAppOpenedFromFinderHandsOverToTerminal(t *testing.T) {
	null, err := os.Open(os.DevNull)
	if err != nil {
		t.Fatal(err)
	}
	defer null.Close()
	if !openedFromFinder(installed, nil, null) {
		t.Error("the app opened from Finder has no window")
	}
	// An agent starts it with a command and a pipe; that must never open a window.
	if openedFromFinder(installed, []string{"mcp"}, null) {
		t.Error("a command was handed to Terminal")
	}
	if openedFromFinder("/usr/local/bin/avenkin-desk", nil, null) {
		t.Error("the bare program was handed to Terminal")
	}
}

func TestAnAppThatWasNotMovedIsNotInstalled(t *testing.T) {
	for path, want := range map[string]bool{
		installed: false,
		"/Volumes/Avenkin Desk/Avenkin Desk.app/Contents/MacOS/avenkin-desk":                            true,
		"/private/var/folders/ab/T/AppTranslocation/1-2/d/Avenkin Desk.app/Contents/MacOS/avenkin-desk": true,
	} {
		if notInstalled(path) != want {
			t.Errorf("notInstalled(%q) = %v", path, !want)
		}
	}
}

func TestTheFirstRunSaysHowToAddAnAgentThenShowsTheCode(t *testing.T) {
	if len(ownAddresses()) == 0 {
		t.Skip("no private network address here")
	}
	var out bytes.Buffer
	if err := welcome(testStore(t), 8791, &out); err != nil {
		t.Fatal(err)
	}
	agent, code := strings.Index(out.String(), "claude mcp add"), strings.Index(out.String(), "avenkin-desk://pair")
	if agent < 0 || code < 0 || agent > code {
		t.Errorf("agent line at %d, code at %d", agent, code)
	}
}

func TestAPathIsPrintedAsItIsTyped(t *testing.T) {
	for _, c := range []struct{ path, system, want string }{
		{"/usr/local/bin/avenkin-desk", "linux", "/usr/local/bin/avenkin-desk"},
		{installed, "darwin", `"` + installed + `"`},
		{`C:\Tools\avenkin-desk.exe`, "windows", `C:\Tools\avenkin-desk.exe`},
		{`C:\Users\A B\avenkin-desk.exe`, "windows", `& "C:\Users\A B\avenkin-desk.exe"`},
	} {
		if got := typed(c.path, c.system); got != c.want {
			t.Errorf("typed(%q) = %s, want %s", c.path, got, c.want)
		}
	}
}
