package main

import (
	"bytes"
	"html"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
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

func TestTheCodePageHoldsTheCodeAndNobodyElseCanReadIt(t *testing.T) {
	store := testStore(t)
	const code = "avenkin-desk://pair?v=1&h=192.168.1.5:8791&n=Desk"
	page, err := writeCodePage(store, code, installed, "darwin")
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(page)
	if err != nil {
		t.Fatal(err)
	}
	text := html.UnescapeString(string(data))
	for _, want := range []string{code, `claude mcp add --scope user avenkin-desk -- "` + installed + `" mcp`,
		`"` + installed + `" claude`, "data:image/png;base64,"} {
		if !strings.Contains(text, want) {
			t.Errorf("the page lacks %s", want)
		}
	}
	if strings.Contains(text, "ZgotmplZ") {
		t.Error("the template refused something")
	}
	if info, _ := os.Stat(page); runtime.GOOS != "windows" && info.Mode().Perm() != 0o600 {
		t.Errorf("the page's mode is %o", info.Mode().Perm())
	}
	removeCodePage(store)
	if _, err := os.Stat(page); !os.IsNotExist(err) {
		t.Error("the page is still there")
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
