//go:build !windows

package main

import (
	"os/exec"
	"syscall"
)

func withoutWindow(*exec.Cmd) {}

func inBackground(c *exec.Cmd) { apart(c) }

// apart keeps Ctrl-C in this terminal from reaching a program.
func apart(c *exec.Cmd) { c.SysProcAttr = &syscall.SysProcAttr{Setpgid: true} }

// These reach what the program itself started too: Codex may be a script that runs the real one.
func askToStop(c *exec.Cmd) { _ = syscall.Kill(-c.Process.Pid, syscall.SIGTERM) }
func makeStop(c *exec.Cmd)  { _ = syscall.Kill(-c.Process.Pid, syscall.SIGKILL) }
