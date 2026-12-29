package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"rsc.io/qr"
)

const installed = "/Applications/Avenkin Desk.app/Contents/MacOS/avenkin-desk"

func TestTheIconIsForAnAppNobodyAskedAnythingOf(t *testing.T) {
	null, err := os.Open(os.DevNull)
	if err != nil {
		t.Fatal(err)
	}
	defer null.Close()
	if !wantsIcon(installed, nil, null) {
		t.Error("the app opened from Finder shows no icon")
	}
	// An agent starts it with a command and a pipe; that must never show one.
	if wantsIcon(installed, []string{"mcp"}, null) {
		t.Error("a command showed the icon")
	}
	if wantsIcon("/usr/local/bin/avenkin-desk", nil, null) {
		t.Error("the bare program showed the icon")
	}
	iconBuild = "yes"
	defer func() { iconBuild = "" }()
	if !wantsIcon(`C:\Tools\Avenkin Desk.exe`, nil, null) || wantsIcon(`C:\Tools\Avenkin Desk.exe`, []string{"mcp"}, null) {
		t.Error("Windows' build for the icon is for the icon alone")
	}
	if got := commandProgram(filepath.Join("tools", "Avenkin Desk.exe")); got != filepath.Join("tools", "avenkin-desk.exe") {
		t.Errorf("an agent was given %s", got)
	}
}

func TestTheCodesPictureIsTheCode(t *testing.T) {
	const code = "avenkin-desk://pair?v=1&h=192.168.1.5:8791&n=Desk"
	m, err := codePicture(code, 3)
	if err != nil {
		t.Fatal(err)
	}
	want, err := qr.Encode(code, qr.L)
	if err != nil {
		t.Fatal(err)
	}
	if m.Bounds().Dx() != (want.Size+8)*3 {
		t.Fatal(m.Bounds())
	}
	for y := range m.Bounds().Dy() {
		for x := range m.Bounds().Dx() {
			if black := m.ColorIndexAt(x, y) == 1; black != want.Black(x/3-4, y/3-4) {
				t.Fatalf("the dot at %d,%d is wrong", x, y)
			}
		}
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
