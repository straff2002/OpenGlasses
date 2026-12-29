package main

import (
	"bytes"
	_ "embed"
	"encoding/binary"
	"errors"
	"image"
	"image/color"
	"image/draw"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"unicode/utf16"
	"unsafe"
)

//go:embed tray-windows.ico
var iconPicture []byte

var (
	//go:embed dot-on.ico
	dotOn []byte
	//go:embed dot-off.ico
	dotOff []byte
)

const (
	systemName = "windows"
	dotSize    = 5
	firstRun   = "Its icon is in the system tray, beside the clock. It may be behind the small arrow there. Click it and choose Connect a Phone to see the code to scan."
)

var (
	user32  = syscall.NewLazyDLL("user32.dll")
	gdi32   = syscall.NewLazyDLL("gdi32.dll")
	inMenu  sync.Mutex
	codeMap uintptr // the picture of the code, as Windows holds it
	codeID  uintptr // the menu item it replaced
	before  uintptr // the icon's own window procedure
)

// putInMenu shows the picture in place of the item called codeTitle. The icon's library draws an
// item's picture 16 dots high, too small to scan, and doesn't offer its menu. So this listens for a
// menu about to open, and puts the picture in then.
func putInMenu(m image.Image) error {
	made, err := bitmap(m)
	if err != nil {
		return err
	}
	inMenu.Lock()
	defer inMenu.Unlock()
	old := codeMap
	codeMap = made
	if before != 0 {
		// A menu that is open keeps the old picture until it opens again, so let go of it late: here.
		if old != 0 {
			_, _, _ = gdi32.NewProc("DeleteObject").Call(old)
		}
		return nil
	}
	class, _ := syscall.UTF16PtrFromString("SystrayClass")
	var window uintptr
	for {
		window, _, _ = user32.NewProc("FindWindowExW").Call(0, window, uintptr(unsafe.Pointer(class)), 0)
		if window == 0 {
			return errors.New("the icon has no window")
		}
		var owner uint32
		_, _, _ = user32.NewProc("GetWindowThreadProcessId").Call(window, uintptr(unsafe.Pointer(&owner)))
		if int(owner) == syscall.Getpid() {
			break
		}
	}
	const windowProcedure = ^uintptr(3) // GWLP_WNDPROC, -4
	before, _, err = user32.NewProc("SetWindowLongPtrW").Call(window, windowProcedure, syscall.NewCallback(menuOpening))
	if before == 0 {
		return err
	}
	return nil
}

func menuOpening(window, message, w, l uintptr) uintptr {
	const opening = 0x0117 // WM_INITMENUPOPUP
	inMenu.Lock()
	next := before
	if message == opening {
		showPicture(w)
	}
	inMenu.Unlock()
	result, _, _ := user32.NewProc("CallWindowProcW").Call(next, window, message, w, l)
	return result
}

func showPicture(menu uintptr) {
	const byPosition, asPicture, notChosen = 0x400, 0x4, 0x2
	count, _, _ := user32.NewProc("GetMenuItemCount").Call(menu)
	for i := range int(int32(count)) {
		id, _, _ := user32.NewProc("GetMenuItemID").Call(menu, uintptr(i))
		var title [64]uint16
		_, _, _ = user32.NewProc("GetMenuStringW").Call(menu, uintptr(i), uintptr(unsafe.Pointer(&title[0])), uintptr(len(title)), byPosition)
		if syscall.UTF16ToString(title[:]) == codeTitle {
			codeID = id
		} else if codeID == 0 || id != codeID {
			continue
		}
		_, _, _ = user32.NewProc("ModifyMenuW").Call(menu, uintptr(i), byPosition|asPicture|notChosen, id, codeMap)
	}
}

// bitmap makes Windows' own copy of a picture.
func bitmap(m image.Image) (uintptr, error) {
	size := m.Bounds().Size()
	// Windows repeats a picture narrower than its menu, in grey, so it is given white sides.
	wide := image.NewPaletted(image.Rect(0, 0, max(m.Bounds().Dx(), 340), m.Bounds().Dy()), color.Palette{color.White, color.Black})
	draw.Draw(wide, m.Bounds().Add(image.Pt((wide.Bounds().Dx()-m.Bounds().Dx())/2, 0)), m, image.Point{}, draw.Src)
	m, size = wide, wide.Bounds().Size()
	header := struct {
		Size                   uint32
		Width, Height          int32
		Planes, Bits           uint16
		Compression, Bytes     uint32
		XPerMeter, YPerMeter   int32
		ColoursUsed, Important uint32
	}{Size: 40, Width: int32(size.X), Height: -int32(size.Y), Planes: 1, Bits: 32} // minus: the top row first
	var dots unsafe.Pointer
	made, _, err := gdi32.NewProc("CreateDIBSection").Call(0, uintptr(unsafe.Pointer(&header)), 0, uintptr(unsafe.Pointer(&dots)), 0, 0)
	if made == 0 || dots == nil {
		return 0, err
	}
	out := unsafe.Slice((*uint32)(dots), size.X*size.Y)
	for y := range size.Y {
		for x := range size.X {
			r, g, b, _ := m.At(x, y).RGBA()
			out[y*size.X+x] = 0xFF<<24 | r>>8<<16 | g>>8<<8 | b>>8
		}
	}
	return made, nil
}

func showDots() {}

// showInFileManager shows a folder in Explorer without opening it.
func showInFileManager(path string) error {
	if !isFolder(path) || strings.Contains(path, `"`) || systemFolder() == "" {
		return errors.New("there is no such folder")
	}
	// Explorer is in the Windows folder, one above the system's.
	c := exec.Command(filepath.Join(filepath.Dir(systemFolder()), "explorer.exe"))
	// Explorer reads its own line, and wants the quotes after the comma.
	c.SysProcAttr = &syscall.SysProcAttr{CmdLine: `explorer.exe /select,"` + path + `"`}
	if err := c.Start(); err != nil {
		return err
	}
	go func() { _ = c.Wait() }() // it reports failure even when it worked
	return nil
}

// openWithSystem is for this program's own pictures folder only: it opens whatever it is given.
func openWithSystem(path string) error {
	return exec.Command(systemProgram("rundll32.exe"), "url.dll,FileProtocolHandler", path).Run()
}

func copyText(text string) error {
	var b bytes.Buffer
	// The mark at the start tells clip.exe this is Unicode, so a path keeps its accents.
	_ = binary.Write(&b, binary.LittleEndian, append([]uint16{0xFEFF}, utf16.Encode([]rune(text))...))
	c := exec.Command(systemProgram("clip.exe"))
	withoutWindow(c)
	c.Stdin = &b
	return c.Run()
}

func tellPerson(title, message string) {
	const informationInFront = 0x40 | 0x10000
	t, _ := syscall.UTF16PtrFromString(title)
	m, _ := syscall.UTF16PtrFromString(message)
	_, _, _ = user32.NewProc("MessageBoxW").Call(0,
		uintptr(unsafe.Pointer(m)), uintptr(unsafe.Pointer(t)), informationInFront)
}
