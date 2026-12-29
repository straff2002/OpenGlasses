package main

import (
	"os/exec"
	"strconv"
	"syscall"
)

func withoutWindow(c *exec.Cmd) { c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true} }

func inBackground(c *exec.Cmd) {
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: syscall.CREATE_NEW_PROCESS_GROUP}
}

// apart keeps Ctrl-C in this terminal from reaching a program.
func apart(c *exec.Cmd) {
	c.SysProcAttr = &syscall.SysProcAttr{CreationFlags: syscall.CREATE_NEW_PROCESS_GROUP}
}

// askToStop also stops what the program itself started: Codex may be a script that runs the real one.
func askToStop(c *exec.Cmd) {
	stop := exec.Command("taskkill", "/T", "/F", "/PID", strconv.Itoa(c.Process.Pid))
	withoutWindow(stop)
	_ = stop.Run()
}

func makeStop(c *exec.Cmd) { _ = c.Process.Kill() }
