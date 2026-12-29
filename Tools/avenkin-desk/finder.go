package main

import (
	"io"
	"os"
	"path/filepath"
	"strings"
)

// How the program decides between the icon (the Mac's menu bar, Windows' system tray) and a terminal.
//
// The Mac download is an app with this program inside it. The Windows download has two builds: one
// that shows no console window, for the icon, and the ordinary one beside it for commands and agents.

// Set to "yes" by the packaging, for Windows' build with no console.
var iconBuild string

// wantsIcon says whether to show the icon: nothing was asked of the program, and it was opened from
// Finder or Explorer and not typed at a prompt.
func wantsIcon(path string, args []string, in io.Reader) bool {
	return len(args) == 0 && (iconBuild == "yes" || insideApp(path) && !isTerminal(in))
}

// insideApp says whether this path is a Mac app's own program.
func insideApp(path string) bool {
	return strings.Contains(path, ".app/Contents/MacOS/")
}

// notInstalled says whether the app is being run from the disk image, or from the hidden copy macOS
// makes of an app that has not been moved since it was downloaded. Neither path lasts, and an agent
// is given the path.
func notInstalled(path string) bool {
	return strings.HasPrefix(path, "/Volumes/") || strings.Contains(path, "/AppTranslocation/")
}

// commandProgram is the program an agent or a person runs: on Windows, the one beside the icon's.
func commandProgram(path string) string {
	if iconBuild == "yes" {
		return filepath.Join(filepath.Dir(path), "avenkin-desk.exe")
	}
	return path
}

func isTerminal(in io.Reader) bool {
	f, ok := in.(*os.File)
	if !ok {
		return false
	}
	info, err := f.Stat()
	// /dev/null is a character device too, and is what Finder gives an app.
	return err == nil && info.Mode()&os.ModeCharDevice != 0 && !isNull(info)
}

func isNull(info os.FileInfo) bool {
	null, err := os.Stat(os.DevNull)
	return err == nil && os.SameFile(info, null)
}
