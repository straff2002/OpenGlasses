//go:build cgo

package main

import (
	_ "embed"
	"os/exec"
)

// Black on clear: macOS colours it to suit the menu bar.
//
//go:embed tray-mac.png
var iconPicture []byte

const systemName = "darwin"

func openWithSystem(path string) error { return exec.Command("/usr/bin/open", path).Run() }

func tellPerson(title, message string) {
	_ = exec.Command("/usr/bin/osascript", "-e", "on run argv",
		"-e", "display alert (item 1 of argv) message (item 2 of argv)", "-e", "end run", title, message).Run()
}
