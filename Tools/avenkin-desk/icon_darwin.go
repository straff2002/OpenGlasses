//go:build cgo

package main

/*
#cgo CFLAGS: -x objective-c -fobjc-arc
#cgo LDFLAGS: -framework Cocoa
#import <Cocoa/Cocoa.h>

static NSMenuItem *itemTitled(NSMenu *menu, NSString *title) {
	for (NSMenuItem *item in menu.itemArray) {
		if ([item.title isEqualToString:title]) return item;
		NSMenuItem *inside = item.submenu ? itemTitled(item.submenu, title) : nil;
		if (inside) return inside;
	}
	return nil;
}

// The icon's library draws an item's picture 16 points high, too small to scan, so the code goes in as
// the item's own view. The library doesn't offer its menu; its delegate holds it.
static void putPicture(const void *png, int length, const char *title) {
	NSImage *image = [[NSImage alloc] initWithData:[NSData dataWithBytes:png length:length]];
	NSString *name = [NSString stringWithUTF8String:title];
	dispatch_async(dispatch_get_main_queue(), ^{
		NSMenu *menu = nil;
		@try { menu = [(NSObject *)NSApp.delegate valueForKey:@"menu"]; } @catch (NSException *e) {}
		NSMenuItem *item = menu ? itemTitled(menu, name) : nil;
		if (!item) return;
		const CGFloat side = 260, margin = 14;
		image.size = NSMakeSize(side, side);
		NSView *space = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, side + 2 * margin, side + 12)];
		NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(margin, 6, side, side)];
		view.image = image;
		view.accessibilityLabel = name;
		[space addSubview:view];
		item.view = space;
	});
}

// macOS 27 hides the pictures beside a menu's items unless each says it needs its own. The dots say how
// something stands, so theirs do.
static void showPictures(void) {
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
	dispatch_async(dispatch_get_main_queue(), ^{
		if (@available(macOS 27.0, *)) {
			NSMenu *menu = nil;
			@try { menu = [(NSObject *)NSApp.delegate valueForKey:@"menu"]; } @catch (NSException *e) {}
			for (NSMenuItem *item in menu.itemArray) item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
		}
	});
#endif
}
*/
import "C"

import (
	_ "embed"
	"errors"
	"image"
	"os/exec"
	"strings"
	"unsafe"
)

// Black on clear: macOS colours it to suit the menu bar.
//
//go:embed tray-mac.png
var iconPicture []byte

var (
	//go:embed dot-on.png
	dotOn []byte
	//go:embed dot-off.png
	dotOff []byte
)

const (
	systemName = "darwin"
	dotSize    = 8 // drawn large and shown smaller, so it is sharp on every screen
	firstRun   = "Its icon is in the menu bar, at the top of the screen. Click it and choose Connect a Phone to see the code to scan."
)

func putInMenu(m image.Image) error {
	data, err := asPNG(m)
	if err != nil {
		return err
	}
	title := C.CString(codeTitle)
	defer C.free(unsafe.Pointer(title))
	C.putPicture(unsafe.Pointer(&data[0]), C.int(len(data)), title)
	return nil
}

func showDots() { C.showPictures() }

// showInFileManager shows a folder in Finder without opening it. An app is a folder too, and isn't started.
func showInFileManager(path string) error {
	if !isFolder(path) {
		return errors.New("there is no such folder")
	}
	return exec.Command("/usr/bin/open", "-R", "--", path).Run()
}

// openWithSystem is for this program's own pictures folder only: it opens whatever it is given.
func openWithSystem(path string) error { return exec.Command("/usr/bin/open", path).Run() }

func copyText(text string) error {
	c := exec.Command("/usr/bin/pbcopy")
	c.Env = append(c.Environ(), "LC_CTYPE=UTF-8") // else a path's accents are lost
	c.Stdin = strings.NewReader(text)
	return c.Run()
}

func tellPerson(title, message string) {
	_ = exec.Command("/usr/bin/osascript", "-e", "on run argv",
		"-e", "display alert (item 1 of argv) message (item 2 of argv)", "-e", "end run", title, message).Run()
}
