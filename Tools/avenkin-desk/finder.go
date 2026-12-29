package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
)

// The Mac download is an app, "Avenkin Desk", with this program inside it. Opened from Finder a
// program has no window to print in, so it asks Terminal to open it again and ends.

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

// openedFromFinder says whether to hand over to Terminal: the app's own program, with nothing asked
// of it, and nobody at the other end of its input.
func openedFromFinder(path string, args []string, in io.Reader) bool {
	return insideApp(path) && len(args) == 0 && !isTerminal(in)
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

func openInTerminal(path string) error {
	if notInstalled(path) {
		return exec.Command("/usr/bin/osascript", "-e",
			`display alert "Move Avenkin Desk to Applications first" message "Drag it to your Applications folder, then open it from there."`).Run()
	}
	if err := exec.Command("/usr/bin/open", "-a", "Terminal", path).Run(); err != nil {
		return fmt.Errorf("couldn't open Terminal: %w", err)
	}
	return nil
}
