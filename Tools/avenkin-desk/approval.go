package main

import (
	"bytes"
	"encoding/json"
	"sort"
	"strings"
	"unicode"
)

// A permission prompt in words. The person approves what will run, not what the agent says about it:
// a prompt may be approved by ear only when everything about it is in the spoken line.

const (
	maxSpokenRunes = 160
	maxDetailRunes = 6000
	maxSaysRunes   = 300
)

type approval struct {
	Spoken      string
	Detail      string
	NeedsScreen bool
}

func describe(tool, says, input string) approval {
	name := strings.Join(strings.FieldsFunc(cleanLine(tool, 120), func(r rune) bool { return r == '_' }), " ")
	if strings.HasPrefix(tool, "mcp__") {
		name = strings.TrimPrefix(name, "mcp ")
	}
	if name == "" {
		name = "unnamed"
	}
	fields, order, whole := readInput(input)
	cut := strings.Contains(input, "⋯")
	hidden := cleanBlock(input) != strings.TrimSpace(strings.ReplaceAll(input, "\r\n", "\n"))
	for _, value := range fields {
		hidden = hidden || cleanBlock(value) != strings.TrimSpace(strings.ReplaceAll(value, "\r\n", "\n"))
	}

	var spoken string
	var detail strings.Builder
	complete := whole && !cut && !hidden
	command, isCommand := fields["command"]
	isCommand = isCommand && (tool == "Bash" || tool == "PowerShell")
	switch {
	case isCommand:
		spoken = "Run this command: " + cleanBlock(command)
		complete = complete && len(order) == 1 && isPlain(command)
		detail.WriteString("Run this command:\n" + cleanBlock(command))
		order = without(order, "command")
	case (tool == "Write" || tool == "Edit") && fields["file_path"] != "":
		verb := map[string]string{"Write": "Write the file ", "Edit": "Change the file "}[tool]
		spoken = verb + cleanLine(fields["file_path"], maxPromptRunes) + "."
		complete = false
		detail.WriteString(verb + cleanLine(fields["file_path"], maxPromptRunes))
		order = without(order, "file_path")
	case whole && len(order) == 0:
		spoken = "Use the tool " + name + "."
		detail.WriteString("Use the tool " + name)
	case whole && len(order) == 1:
		spoken = "Use the tool " + name + " with " + order[0] + ": " + cleanBlock(fields[order[0]])
		complete = complete && isPlain(fields[order[0]])
		detail.WriteString("Use the tool " + name)
	default:
		spoken = "Use the tool " + name + "."
		complete = false
		detail.WriteString("Use the tool " + name)
		if !whole {
			detail.WriteString("\n" + cleanBlock(input))
		}
	}
	for _, key := range order {
		detail.WriteString("\n" + cleanLine(key, 80) + ": " + cleanBlock(fields[key]))
	}
	shown := []rune(detail.String())
	if len(shown) > maxDetailRunes {
		shown, cut, complete = shown[:maxDetailRunes], true, false
	}
	a := approval{Detail: string(shown), NeedsScreen: !complete}
	if cut {
		a.Detail += "\n\nPart of this is left out. The whole of it is on your computer."
	}
	if hidden {
		a.Detail += "\n\nThis contains hidden characters, which are not shown."
	}
	if says = cleanLine(says, maxSaysRunes); says != "" {
		a.Detail += "\n\nThe agent says: " + says
	}
	if len([]rune(spoken)) > maxSpokenRunes {
		a.NeedsScreen = true
		spoken = "Use the tool " + name + "."
		if isCommand {
			spoken = "Run a command that is too long to read out."
		}
	}
	a.Spoken = spoken
	return a
}

// readInput is the tool's arguments by name. False means they weren't whole, readable JSON.
// The description is the agent's own and is shown as that, never as an argument.
func readInput(input string) (map[string]string, []string, bool) {
	var raw map[string]json.RawMessage
	if json.Unmarshal([]byte(input), &raw) != nil || raw == nil {
		return map[string]string{}, nil, false
	}
	fields, order := map[string]string{}, []string{}
	for key, value := range raw {
		var words string
		if json.Unmarshal(value, &words) != nil {
			var b bytes.Buffer
			_ = json.Compact(&b, value)
			words = b.String()
		}
		if key == "description" {
			key = "description (the agent's words)"
		}
		fields[key] = words
		order = append(order, key)
	}
	sort.Strings(order)
	if _, ok := raw["command"]; ok {
		order = without(order, "description (the agent's words)")
	}
	return fields, order, true
}

func without(list []string, item string) []string {
	var out []string
	for _, s := range list {
		if s != item {
			out = append(out, s)
		}
	}
	return out
}

// isPlain is whether hearing it is as good as reading it. Only what is listed here is: a voice drops or
// blurs every other mark, and a letter from another alphabet can look the same and sound different.
func isPlain(s string) bool {
	for _, r := range s {
		letter := r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z'
		if !letter && !(r >= '0' && r <= '9') && !strings.ContainsRune(" ._/:,@+-", r) {
			return false
		}
	}
	return true
}

// cleanBlock drops control and invisible characters and keeps the lines.
func cleanBlock(s string) string {
	s = strings.ReplaceAll(s, "\r\n", "\n")
	return strings.TrimSpace(strings.Map(func(r rune) rune {
		if r == '\n' || r == '\t' {
			return r
		}
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || r == unicode.ReplacementChar || r == '\u2028' || r == '\u2029' {
			return -1
		}
		return r
	}, s))
}

func cleanLine(s string, limit int) string {
	r := []rune(strings.Join(strings.Fields(cleanBlock(s)), " "))
	if len(r) > limit {
		return string(r[:limit]) + "…"
	}
	return string(r)
}
