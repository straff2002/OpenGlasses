package main

import (
	"bytes"
	"encoding/base64"
	"fmt"
	"html/template"
	"image"
	"image/color"
	"image/png"
	"net"
	"os"
	"strconv"
	"time"

	"rsc.io/qr"
)

// The pairing code as a page for the browser, for someone who has only the icon. It holds the paired
// key, so it stays in the program's private folder and is deleted soon after it opens.

const pageLife = 10 * time.Minute

var codePage = template.Must(template.New("code").Parse(`<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
<meta name="color-scheme" content="light dark">
<title>Connect to Avenkin Desk</title>
<style>
body { font: 17px/1.5 system-ui, sans-serif; max-width: 44rem; margin: 2.5rem auto; padding: 0 1.25rem; }
img { width: 20rem; max-width: 100%; image-rendering: pixelated; display: block; margin: 1rem 0; }
code { font: 0.85em ui-monospace, Consolas, monospace; overflow-wrap: anywhere; }
pre { padding: 0.75rem 1rem; border: 1px solid #8886; border-radius: 8px; white-space: pre-wrap; }
</style>
</head>
<body>
<h1>Connect to {{.Name}}</h1>
<h2>Your phone</h2>
<p>In Avenkin, open Settings, Agentic Features, Your computer, and scan this.</p>
<img alt="The pairing code. The same code is below as text." src="{{.Picture}}">
<p>Or paste this into the same screen:</p>
<pre><code>{{.Code}}</code></pre>
<p><strong>Don't share this code.</strong> Anyone with it can send pictures to this computer and give work to a Claude Code session opened with Avenkin Desk.</p>
<h2>Your agent</h2>
<p>Run the line for the agent you use, once, in a terminal. It adds a tool that can look at the pictures you sent.</p>
<p>Codex</p>
<pre><code>codex mcp add avenkin-desk -- "{{.Program}}" mcp</code></pre>
<p>Claude Code</p>
<pre><code>claude mcp add --scope user avenkin-desk -- "{{.Program}}" mcp</code></pre>
<p>To ask Claude Code questions from the phone, open it in your project's folder with:</p>
<pre><code>{{.Typed}} claude</code></pre>
<p>This page is deleted from your computer after 10 minutes. Close it when you have finished.</p>
</body>
</html>
`))

// currentCode is the pairing code for the addresses this computer has now.
func currentCode(store *Store, port int) (string, error) {
	cert, err := store.Certificate()
	if err != nil {
		return "", err
	}
	token, err := store.Token()
	if err != nil {
		return "", err
	}
	var hosts []string
	for _, a := range ownAddresses() {
		hosts = append(hosts, net.JoinHostPort(a.String(), strconv.Itoa(port)))
	}
	if len(hosts) == 0 {
		return "", fmt.Errorf("this computer has no home network or Tailscale address for a phone to reach")
	}
	return pairingCode(computerName(), hosts, fingerprint(cert), token), nil
}

// writeCodePage makes the page and returns its path.
func writeCodePage(store *Store, code, program, system string) (string, error) {
	drawn, err := codePicture(code)
	if err != nil {
		return "", err
	}
	var b bytes.Buffer
	if err := codePage.Execute(&b, struct {
		Name, Code, Program, Typed string
		Picture                    template.URL
	}{computerName(), code, program, typed(program, system),
		template.URL("data:image/png;base64," + base64.StdEncoding.EncodeToString(drawn))}); err != nil {
		return "", err
	}
	path := codePagePath(store)
	return path, writePrivate(path, b.Bytes())
}

func codePagePath(store *Store) string { return store.path("connect.html") }

func removeCodePage(store *Store) { _ = os.Remove(codePagePath(store)) }

// codePicture is the code in black on white with the clear border a scanner needs.
func codePicture(code string) ([]byte, error) {
	c, err := qr.Encode(code, qr.L)
	if err != nil {
		return nil, err
	}
	const border, dot = 4, 8
	size := (c.Size + 2*border) * dot
	m := image.NewPaletted(image.Rect(0, 0, size, size), color.Palette{color.White, color.Black})
	for y := range size {
		for x := range size {
			if c.Black(x/dot-border, y/dot-border) {
				m.SetColorIndex(x, y, 1)
			}
		}
	}
	var b bytes.Buffer
	err = png.Encode(&b, m)
	return b.Bytes(), err
}
