//go:build windows || (darwin && cgo)

package main

import (
	"context"
	"errors"
	"os"
	"os/signal"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"fyne.io/systray"
)

// The menu item whose place the pairing code's picture takes.
const codeTitle = "Pairing code"

// Agents beyond these are open all the same, and not listed.
const agentLinesShown = 6

// lineWithDot is a line of the menu that says how something stands. It is changed only when what it says
// does, so an open menu doesn't flicker.
type lineWithDot struct {
	item *systray.MenuItem
	says string
	on   bool
}

func newLineWithDot(says string) *lineWithDot {
	l := &lineWithDot{item: systray.AddMenuItem(says, ""), says: says}
	l.item.SetIcon(dotOff)
	return l
}

func (l *lineWithDot) say(says string, on bool) {
	if says != l.says {
		l.says = says
		l.item.SetTitle(says)
	}
	if on != l.on {
		l.on = on
		l.item.SetIcon(map[bool][]byte{true: dotOn, false: dotOff}[on])
	}
}

// showIcon receives from the phone with an icon and a menu in place of a window. It returns when the
// person quits.
func showIcon(store *Store, port int, path string) error {
	if notInstalled(path) {
		tellPerson("Move Avenkin Desk to Applications first", "Drag it to your Applications folder, then open it from there.")
		return nil
	}
	_, paired := os.Stat(store.path("token"))
	r, done, err := newReceiver(store)
	if err != nil {
		tellPerson("Avenkin Desk couldn't open", err.Error())
		return nil
	}
	defer done()

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	stopped := make(chan struct{})
	ready := func() {
		systray.SetTemplateIcon(iconPicture, iconPicture)
		systray.SetTooltip("Avenkin Desk")
		status := newLineWithDot("Waiting for a network")
		agents := []*lineWithDot{newLineWithDot("No agent open")}
		for len(agents) < agentLinesShown {
			more := newLineWithDot("")
			more.item.Hide()
			agents = append(agents, more)
		}
		showDots()
		last := systray.AddMenuItem("", "Shows the pictures")
		last.Hide()
		systray.AddSeparator()

		phone := systray.AddMenuItem("Connect a Phone", "")
		// Two short lines: one long one makes the menu much wider than the code.
		phone.AddSubMenuItem("In Avenkin, open Settings, Agentic", "").Disable()
		phone.AddSubMenuItem("Features, Your computer, and scan this:", "").Disable()
		picture := phone.AddSubMenuItem(codeTitle, "")
		picture.Disable()
		warning := phone.AddSubMenuItem("Don't share it. It lets a phone reach this computer.", "")
		warning.Disable()
		copyCode := phone.AddSubMenuItem("Copy the Code Instead", "")
		phone.Disable()

		agent := systray.AddMenuItem("Connect an Agent", "")
		addClaude := agent.AddSubMenuItem("Add to Claude Code", "Adds a tool that can look at the pictures you sent")
		addDesktop := agent.AddSubMenuItem("Add to Claude's Desktop App", "Adds a tool that can look at the pictures you sent")
		addCodex := agent.AddSubMenuItem("Add to ChatGPT and Codex", "Adds a tool that can look at the pictures you sent")
		agent.AddSeparator()
		ask := agent.AddSubMenuItem("To ask one from your phone, open it in your project's folder with its line:", "")
		ask.Disable()
		copyOpen := agent.AddSubMenuItem("Copy the Line That Opens Claude Code", "")
		copyCodex := agent.AddSubMenuItem("Copy the Line That Opens Codex", "")
		agent.AddSeparator()
		past := agent.AddSubMenuItemCheckbox("Let Your Phone Continue Past Claude Conversations", "By name, when they aren't open here", !store.pastOff())

		systray.AddSeparator()
		pictures := systray.AddMenuItem("Show Pictures", "The last 20, kept for a day")
		clear := systray.AddMenuItem("Delete Pictures", "Deletes the pictures on this computer")
		systray.AddSeparator()
		systray.AddMenuItem("Version "+programVersion, "").Disable()
		quit := systray.AddMenuItem("Quit Avenkin Desk", "Your phone can't reach this computer until you open it again")

		var online atomic.Bool
		var saying sync.Mutex
		var folders [agentLinesShown]string
		shown := 1
		sayStatus := func() {
			saying.Lock()
			defer saying.Unlock()
			line, here := "Waiting for a network", false
			if online.Load() {
				line, here = phoneLine(store.phoneOwner(), store.phoneHeard(), time.Now())
			}
			status.say(line, here)
			open := r.hub.openAgents()
			for i, l := range agents {
				folders[i] = ""
				switch {
				case i < len(open):
					folders[i] = open[i].folder
					l.say(open[i].line, true)
				case i == 0:
					l.say("No agent open", false)
				}
				if want := i == 0 || i < len(open); want != (i < shown) {
					if want {
						l.item.Show()
					} else {
						l.item.Hide()
					}
				}
			}
			shown = max(1, min(len(open), len(agents)))
		}
		for i, l := range agents {
			go func() {
				for range l.item.ClickedCh {
					saying.Lock()
					folder := folders[i]
					saying.Unlock()
					if folder != "" {
						_ = openWithSystem(folder)
					}
				}
			}()
		}
		go func() {
			tick := time.NewTicker(3 * time.Second)
			defer tick.Stop()
			for {
				select {
				case <-ctx.Done():
					return
				case <-tick.C:
					sayStatus()
				}
			}
		}()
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
					// The code names this computer's addresses, so it is drawn again when they change.
					if len(hosts) == 0 || drawInMenu(store, port) != nil {
						online.Store(false)
						sayStatus()
						phone.Disable()
						return
					}
					online.Store(true)
					sayStatus()
					phone.Enable()
				})
			}
			if err != nil && ctx.Err() == nil {
				tellPerson("Avenkin Desk stopped", err.Error())
				systray.Quit()
			}
		}()
		if os.IsNotExist(paired) {
			go tellPerson("Avenkin Desk is running", firstRun)
		}
		toCopy := func(text string, err error) {
			if err == nil {
				err = copyText(text)
			}
			if err != nil {
				tellPerson("Avenkin Desk couldn't copy it", err.Error())
			}
		}
		program := commandProgram(path)
		codex, claude := agentLines(program)
		home, _ := os.UserHomeDir()
		go func() {
			for {
				select {
				case <-copyCode.ClickedCh:
					toCopy(currentCode(store, port))
				case <-past.ClickedCh:
					if err := store.setPastOff(past.Checked()); err != nil {
						tellPerson("Avenkin Desk couldn't change that", err.Error())
					} else if past.Checked() {
						past.Uncheck()
					} else {
						past.Check()
					}
				case <-addClaude.ClickedCh:
					go addTo(claudeCode(home), program, claude)
				case <-addDesktop.ClickedCh:
					go addToDesktop(program)
				case <-addCodex.ClickedCh:
					go addTo(chatGPTAndCodex(), program, codex)
				case <-copyOpen.ClickedCh:
					toCopy(typed(program, systemName)+" claude", nil)
				case <-copyCodex.ClickedCh:
					toCopy(typed(program, systemName)+" codex", nil)
				case <-last.ClickedCh:
					_ = openWithSystem(store.pictures())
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
		done()
	})
	return nil
}

// addTo adds the tool and says how it went. Without the agent's own program it copies the line to run.
func addTo(a agent, program, line string) {
	switch err := a.connect(program); {
	case err == nil:
		tellPerson("Added to "+a.name, a.then)
	case errors.Is(err, errNotFound) && copyText(line) == nil:
		tellPerson("Avenkin Desk couldn't find "+a.name, "The line that adds it is copied. Paste it into a terminal where "+a.program+" works, and run it once.")
	default:
		tellPerson("Avenkin Desk couldn't add itself to "+a.name, err.Error())
	}
}

func addToDesktop(program string) {
	settings, _ := os.UserConfigDir()
	local, _ := os.UserCacheDir()
	folder := claudeDesktopFolder(systemName, settings, local)
	if folder == "" {
		tellPerson("Avenkin Desk couldn't find Claude's desktop app", "Install it and open it once, then try again.")
	} else if err := addToClaudeDesktop(folder, program); err != nil {
		tellPerson("Avenkin Desk couldn't add itself to Claude's desktop app", err.Error())
	} else {
		tellPerson("Added to Claude's desktop app", "Quit Claude and open it again, send a picture from Avenkin, and ask about the picture from your glasses.")
	}
}

func drawInMenu(store *Store, port int) error {
	code, err := currentCode(store, port)
	if err != nil {
		return err
	}
	drawn, err := codePicture(code, dotSize)
	if err != nil {
		return err
	}
	return putInMenu(drawn)
}
