//go:build windows || (darwin && cgo)

package main

import (
	"context"
	"os"
	"os/signal"
	"syscall"
	"time"

	"fyne.io/systray"
)

// showIcon receives from the phone with an icon and a menu in place of a window. It returns when the
// person quits.
func showIcon(store *Store, port int, path string) error {
	if notInstalled(path) {
		tellPerson("Move Avenkin Desk to Applications first", "Drag it to your Applications folder, then open it from there.")
		return nil
	}
	_, missing := os.Stat(store.path("token"))
	r, done, err := newReceiver(store)
	if err != nil {
		tellPerson("Avenkin Desk couldn't open", err.Error())
		return nil
	}
	defer done()
	removeCodePage(store) // one left by a computer that was switched off
	defer removeCodePage(store)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	stopped := make(chan struct{})
	ready := func() {
		systray.SetTemplateIcon(iconPicture, iconPicture)
		systray.SetTooltip("Avenkin Desk")
		status := systray.AddMenuItem("Starting", "")
		status.Disable()
		last := systray.AddMenuItem("", "")
		last.Disable()
		last.Hide()
		systray.AddSeparator()
		connect := systray.AddMenuItem("Connect a Phone or Agent…", "Shows the pairing code in your browser")
		systray.AddSeparator()
		pictures := systray.AddMenuItem("Show Pictures", "The last 20, kept for a day")
		clear := systray.AddMenuItem("Delete Pictures", "Deletes the pictures on this computer")
		systray.AddSeparator()
		quit := systray.AddMenuItem("Quit Avenkin Desk", "Your phone can't reach this computer until you open it again")

		r.received = func(p Picture) {
			last.SetTitle("Last picture at " + p.Received.Local().Format("15:04"))
			last.Show()
		}
		go func() {
			<-ctx.Done()
			systray.Quit()
		}()
		go func() {
			defer close(stopped)
			cert, err := store.Certificate()
			if err == nil {
				err = r.serve(ctx, cert, port, ownAddresses, func(hosts []string) {
					if len(hosts) == 0 {
						status.SetTitle("Waiting for a network")
					} else {
						status.SetTitle("Ready for your phone")
					}
				})
			}
			if err != nil && ctx.Err() == nil {
				tellPerson("Avenkin Desk stopped", err.Error())
				systray.Quit()
			}
		}()
		open := func() {
			if err := openCodePage(store, port, commandProgram(path)); err != nil {
				tellPerson("Avenkin Desk couldn't show the code", err.Error())
			}
		}
		if os.IsNotExist(missing) {
			go open()
		}
		go func() {
			for {
				select {
				case <-connect.ClickedCh:
					open()
				case <-pictures.ClickedCh:
					if err := openWithSystem(store.pictures()); err != nil {
						tellPerson("Avenkin Desk couldn't open the pictures", err.Error())
					}
				case <-clear.ClickedCh:
					if err := store.Clear(); err != nil {
						tellPerson("Avenkin Desk couldn't delete the pictures", err.Error())
						continue
					}
					last.Hide()
				case <-quit.ClickedCh:
					systray.Quit()
					return
				}
			}
		}()
	}
	systray.Run(ready, func() {
		stop()
		select {
		case <-stopped:
		case <-time.After(4 * time.Second):
		}
		removeCodePage(store)
		done()
	})
	return nil
}

func openCodePage(store *Store, port int, program string) error {
	code, err := currentCode(store, port)
	if err != nil {
		return err
	}
	page, err := writeCodePage(store, code, program, systemName)
	if err != nil {
		return err
	}
	written := time.Now()
	time.AfterFunc(pageLife, func() {
		// Asked for again since: the newer page has its own ten minutes.
		if info, err := os.Stat(page); err == nil && !info.ModTime().After(written) {
			removeCodePage(store)
		}
	})
	return openWithSystem(page)
}
