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

// textLine is a line of the menu that is changed only when what it says does.
type textLine struct {
	item *systray.MenuItem
	says string
}

func (l *textLine) say(says string) {
	if says != l.says {
		l.says = says
		l.item.SetTitle(says)
	}
}

// phoneInMenu is one paired phone's line, with what is under it.
type phoneInMenu struct {
	line, when textLine
	remove     *systray.MenuItem
	id         string // empty while the line is hidden
}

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
	r, done, err := newReceiver(store)
	if err != nil {
		tellPerson("Avenkin Desk couldn't open", err.Error())
		return nil
	}
	defer done()
	code := &shownCode{store: store, draw: drawInMenu, make: func() (oneTimeCode, error) { return makeCode(store, port) }}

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
		var warning [2]textLine
		warning[0].says, warning[1].says = codeWarning(false)
		for i := range warning {
			warning[i].item = phone.AddSubMenuItem(warning[i].says, "")
			warning[i].item.Disable()
		}
		copyCode := phone.AddSubMenuItem("Copy the Code Instead", "")
		phone.Disable()

		pairedPhones := systray.AddMenuItem("Paired Phones", "")
		noPhone := pairedPhones.AddSubMenuItem("No phone paired", "")
		noPhone.Disable()
		phones := make([]*phoneInMenu, maxPhones)
		for i := range phones {
			p := &phoneInMenu{line: textLine{item: pairedPhones.AddSubMenuItem("", "")}}
			// What is under it is made before it is hidden: on Windows a hidden line can't be given any.
			p.when.item = p.line.item.AddSubMenuItem("", "")
			p.when.item.Disable()
			p.remove = p.line.item.AddSubMenuItem("Remove This Phone", "It can't reach this computer until it pairs again")
			p.line.item.Hide()
			phones[i] = p
		}
		pairedPhones.AddSeparator()
		removeAll := pairedPhones.AddSubMenuItem("Remove All Phones", "None can reach this computer until it pairs again")
		removeAll.Disable()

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
		shown, phonesShown := 1, 0
		sayStatus := func() {
			saying.Lock()
			defer saying.Unlock()
			list := store.phones()
			line, here := "Waiting for a network", false
			if online.Load() {
				line, here = topLine(list, time.Now())
			}
			status.say(line, here)
			for i, p := range phones {
				if i >= len(list) {
					if p.id != "" {
						p.id = ""
						p.line.item.Hide()
					}
					continue
				}
				p.line.say(pairedLine(list[i], time.Now()))
				p.when.say(pairedWhen(list[i]))
				if p.id == "" {
					p.line.item.Show()
				}
				p.id = list[i].ID
			}
			if some := len(list) > 0; some != (phonesShown > 0) {
				if some {
					noPhone.Hide()
					removeAll.Enable()
				} else {
					noPhone.Show()
					removeAll.Disable()
				}
			}
			phonesShown = len(list)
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
						_ = showInFileManager(folder)
					}
				}
			}()
		}
		for _, p := range phones {
			go func() {
				for range p.remove.ClickedCh {
					saying.Lock()
					id := p.id
					saying.Unlock()
					if id == "" {
						continue
					}
					if err := store.removePhone(id); err != nil {
						tellPerson("Avenkin Desk couldn't remove the phone", err.Error())
					}
					sayStatus()
				}
			}()
		}
		// The code is there to scan while this computer has a network. It is checked at each tick, and made
		// again when it was used, is about to run out, or names addresses this computer no longer has.
		var drawing sync.Mutex
		var network bool
		sayCode := func(moved bool) {
			drawing.Lock()
			defer drawing.Unlock()
			ready := false
			if network {
				elsewhere, err := code.refresh(moved)
				ready = err == nil
				first, second := codeWarning(elsewhere)
				warning[0].say(first)
				warning[1].say(second)
			}
			if ready != online.Swap(ready) {
				if ready {
					phone.Enable()
				} else {
					phone.Disable()
				}
			}
		}
		go func() {
			tick := time.NewTicker(3 * time.Second)
			defer tick.Stop()
			for {
				select {
				case <-ctx.Done():
					return
				case <-tick.C:
					sayCode(false)
					sayStatus()
				}
			}
		}()
		r.received = func(p Picture) {
			last.SetTitle("Last picture at " + p.Received.Local().Format("15:04"))
			last.Show()
		}
		r.paired = func(name string) { go tellPerson(pairedNotice(name)) }
		go func() {
			<-ctx.Done()
			systray.Quit()
		}()
		go func() {
			defer close(stopped)
			cert, err := store.Certificate()
			if err == nil {
				err = r.serve(ctx, cert, port, ownAddresses, func(hosts []string) {
					// The code names this computer's addresses, so it is made again when they change.
					drawing.Lock()
					network = len(hosts) > 0
					drawing.Unlock()
					sayCode(true)
					sayStatus()
				})
			}
			if err != nil && ctx.Err() == nil {
				tellPerson("Avenkin Desk stopped", err.Error())
				systray.Quit()
			}
		}()
		if r.firstRun {
			go tellPerson("Avenkin Desk is running", firstRun)
		}
		if r.upgraded {
			go tellPerson(upgradeTitle, upgradeInMenu)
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
					toCopy(code.copy())
				case <-removeAll.ClickedCh:
					if err := store.removeAllPhones(); err != nil {
						tellPerson("Avenkin Desk couldn't remove the phones", err.Error())
					}
					sayStatus()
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
		code.forget()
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

func drawInMenu(code string) error {
	drawn, err := codePicture(code, dotSize)
	if err != nil {
		return err
	}
	return putInMenu(drawn)
}
