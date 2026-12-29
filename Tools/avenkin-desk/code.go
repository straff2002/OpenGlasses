package main

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"net"
	"strconv"

	"rsc.io/qr"
)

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

// codePicture is the code in black on white, with the clear border a scanner needs.
func codePicture(code string, dot int) (*image.Paletted, error) {
	c, err := qr.Encode(code, qr.L)
	if err != nil {
		return nil, err
	}
	const border = 4
	size := (c.Size + 2*border) * dot
	m := image.NewPaletted(image.Rect(0, 0, size, size), color.Palette{color.White, color.Black})
	for y := range size {
		for x := range size {
			if c.Black(x/dot-border, y/dot-border) {
				m.SetColorIndex(x, y, 1)
			}
		}
	}
	return m, nil
}

func asPNG(m image.Image) ([]byte, error) {
	var b bytes.Buffer
	err := png.Encode(&b, m)
	return b.Bytes(), err
}
