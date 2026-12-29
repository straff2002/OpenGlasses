//go:build !windows

package main

import "os/exec"

func withoutWindow(*exec.Cmd) {}
