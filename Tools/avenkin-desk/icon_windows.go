package main

import (
	_ "embed"
	"os/exec"
	"syscall"
	"unsafe"
)

//go:embed tray-windows.ico
var iconPicture []byte

const systemName = "windows"

func openWithSystem(path string) error {
	return exec.Command("rundll32.exe", "url.dll,FileProtocolHandler", path).Run()
}

func tellPerson(title, message string) {
	const informationInFront = 0x40 | 0x10000
	t, _ := syscall.UTF16PtrFromString(title)
	m, _ := syscall.UTF16PtrFromString(message)
	_, _, _ = syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW").Call(0,
		uintptr(unsafe.Pointer(m)), uintptr(unsafe.Pointer(t)), informationInFront)
}
