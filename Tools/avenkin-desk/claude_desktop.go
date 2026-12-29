package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

// Claude's desktop app has no command for adding a tool. It reads a settings file, and Anthropic's
// instructions are to edit it: https://modelcontextprotocol.io/docs/develop/connect-local-servers

const claudeDesktopFile = "claude_desktop_config.json"

// claudeDesktopFolder is where the app keeps its settings, or "" if it was never opened here.
func claudeDesktopFolder(system, settings, local string) string {
	places := []string{filepath.Join(settings, "Claude")}
	if system == "windows" {
		// Installed from a package, the app sees a folder of its own in place of the usual one.
		packaged, _ := filepath.Glob(filepath.Join(local, "Packages", "Claude_*", "LocalCache", "Roaming", "Claude"))
		places = append(packaged, places...)
	}
	for _, place := range places {
		if info, err := os.Stat(place); err == nil && info.IsDir() {
			return place
		}
	}
	return ""
}

// addToClaudeDesktop adds this program's tool and leaves every other setting alone. A copy of the file
// as it was is kept beside it.
func addToClaudeDesktop(folder, program string) error {
	path := filepath.Join(folder, claudeDesktopFile)
	if real, err := filepath.EvalSymlinks(path); err == nil {
		path = real
	}
	settings, tools := map[string]json.RawMessage{}, map[string]json.RawMessage{}
	before, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if len(bytes.TrimSpace(before)) > 0 {
		if json.Unmarshal(before, &settings) != nil || settings == nil {
			return fmt.Errorf("its settings file couldn't be read, so nothing was changed: %s", path)
		}
		if old, ok := settings["mcpServers"]; ok && (json.Unmarshal(old, &tools) != nil || tools == nil) {
			return fmt.Errorf("the list of tools in its settings file couldn't be read, so nothing was changed: %s", path)
		}
		if err := writePrivate(path+".before-avenkin-desk", before); err != nil {
			return err
		}
	}
	if tools["avenkin-desk"], err = json.Marshal(map[string]any{"command": program, "args": []string{"mcp", "--small"}}); err != nil {
		return err
	}
	if settings["mcpServers"], err = json.Marshal(tools); err != nil {
		return err
	}
	after, err := json.MarshalIndent(settings, "", "  ")
	if err != nil {
		return err
	}
	return writePrivate(path, append(after, '\n'))
}
