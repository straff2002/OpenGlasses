package main

import (
	"os/exec"
	"syscall"
)

func withoutWindow(c *exec.Cmd) { c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true} }
