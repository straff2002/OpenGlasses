//go:build !windows && !(darwin && cgo)

package main

import "errors"

// Linux desktops don't all have a place for an icon, so there the program runs in a terminal.
func showIcon(*Store, int, string) error {
	return errors.New("this build has no icon: run it in a terminal")
}
