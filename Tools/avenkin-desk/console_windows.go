package main

import (
	"os"
	"syscall"
	"unsafe"
)

// The older Windows console prints colour codes as text until it is asked not to.
func init() {
	const processColourCodes = 0x0004
	kernel := syscall.NewLazyDLL("kernel32.dll")
	var mode uint32
	handle := os.Stdout.Fd()
	if ok, _, _ := kernel.NewProc("GetConsoleMode").Call(handle, uintptr(unsafe.Pointer(&mode))); ok != 0 {
		_, _, _ = kernel.NewProc("SetConsoleMode").Call(handle, uintptr(mode|processColourCodes))
	}
}
