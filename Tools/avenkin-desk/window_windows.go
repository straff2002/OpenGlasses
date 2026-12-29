package main

import (
	"os/exec"
	"path/filepath"
	"strconv"
	"sync"
	"syscall"

	"golang.org/x/sys/windows"
)

var systemFolder = sync.OnceValue(func() string {
	folder, _ := windows.GetSystemDirectory()
	return folder
})

// systemProgram is one of Windows' own programs by its full path, so that another of the same name is never
// run. Empty, which runs nothing, if Windows won't say where they are.
func systemProgram(name string) string {
	if systemFolder() == "" {
		return ""
	}
	return filepath.Join(systemFolder(), name)
}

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
	stop := exec.Command(systemProgram("taskkill.exe"), "/T", "/F", "/PID", strconv.Itoa(c.Process.Pid))
	withoutWindow(stop)
	_ = stop.Run()
}

func makeStop(c *exec.Cmd) { _ = c.Process.Kill() }
