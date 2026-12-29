# Plan PK — Avenkin Desk Without Sight (a screen reader can run it, paper arrives as text, and the assistant says what is on the screen)

**Status:** 📝 Drafted 2026-12-29. Nothing here is built. The eight decisions at the end are open,
each with a recommended answer.
**Track:** Accessibility. Personal use; not Field Assist. Free, as every accessibility feature is
([Plan A](A-accessibility-tier.md)).
**Builds on:** [Plan IC](IC-desk-coding-agent-bridge.md) (Avenkin Desk, the program on the
computer), [Plan OB](OB-your-own-agent-address.md) (pictures to an agent),
[Plan FF](FF-blind-assistant-readiness.md) (blind wearers; the covering plan),
[Plan CP](CP-outbound-frame-privacy.md) (what a picture may leave with).
**Read against:** Avenkin Desk 0.5.x as it stands in its open pull requests on 2026-12-29, and the
phone's Your computer screen on the same date. Neither is on `main` in full yet.

---

## Trigger

The owner asked on 2026-12-29 what Avenkin Desk should bring to people who use Avenkin because they
can't see, or can't see well. A blind tester on build 858 had asked for hands-free ways to read and
to have things described, and is the kind of person this plan is for.

Avenkin Desk was built for someone who runs Claude Code or Codex. It passes pictures from the
glasses to an agent on the computer, and questions and approvals the other way. A blind person who
writes no code gets nothing from it today, and has no sure way to set it up.

## What is there today

**On the computer.**

- An icon in the menu bar (Mac) or the system tray (Windows), with a menu. On Linux, and for
  `avenkin-desk` typed at a prompt anywhere, it runs in the terminal.
- **Connect a Phone** is a submenu. Its instructions are two greyed-out items, one sentence cut in
  two so the menu stays narrow. The code is a picture to scan, placed in the menu as a view. Below
  it is **Copy the Code Instead**.
- `avenkin-desk pair` in a terminal draws the code with block characters first, then the
  instructions, then the code as a line of text to paste.
- Whether the phone is connected is a line of text with a coloured dot beside it.
- **Show Pictures** opens the last 20 pictures, kept for a day. A picture has the words the wearer
  said about it, up to 500 characters, and nothing else in words.
- Nothing makes a sound, and nothing posts a notification.
- The download page says nothing about screen readers.

**On the phone.** Settings › Agentic Features › Your computer has **Scan the code** and **Paste the
code**. It is there only with Agent Mode and "Connect your own agents" on.

**What has been tried.** Nobody has run Avenkin Desk with VoiceOver, NVDA, JAWS, Narrator or Orca.
Everything below about how a screen reader meets it is read from the code, not heard.

## Where it falls short

1. **Pairing needs sight or a Mac.** The code is too long to type: it holds addresses, a
   certificate's fingerprint and a key. A Mac and an iPhone on one Apple account can share a
   clipboard, so Copy and Paste should work there (not tried). A Windows or Linux computer has no
   such path to an iPhone. Most people who use a screen reader on a computer use Windows.
2. **The menu hides its instructions.** A screen reader can skip greyed-out menu items. Where they
   are read, the sentence arrives as two unrelated lines.
3. **The terminal reads out the drawing.** A screen reader meets several lines of block characters
   before any words.
4. **Nothing tells the wearer what happened.** A phone connects, a picture arrives, and the only
   sign is a changed line in a closed menu.
5. **A picture is the wrong thing to receive.** Someone who can't see the picture wanted what it
   says.
6. **The computer's own screen is out of reach.** When an app is not labelled for the screen reader,
   or shows its text as a picture, the wearer can point the glasses at the monitor and ask. That
   works badly: glare, angle and small print. The computer can hand over its screen exactly.

## What the wearer gets

**P0, set up without sight.**

> *(Opens Avenkin Desk. The screen reader says the window's title and its first line.)*
> "Connect a phone. In Avenkin, open Settings, Your computer, Add a computer, then Use a number.
> The number is 4 1 7 0 2 9 6 3. It works for two minutes."
> *(Types or says the number on the phone. Where that screen sits is decision 2.)*
> Computer: *(a short sound)* "Phone connected."

**P1, paper as text.**

> "Send this page to my computer."
> "Sent. 312 words, saved on Air as Letter 29 December 14.05."

The text is a plain file on the computer. The wearer reads it with their own screen reader or
braille display, at their own speed, and can search and copy it.

**P2, the screen.**

> "What's on my computer screen?"
> *(the computer plays a short sound)*
> "A window from the printer's installer. It says the driver is ready to install, with two buttons,
> Back and Install. Install is on the right."

## P0 — A screen reader can run it

Computer only, apart from the number's entry on the phone.

**A window, not only a menu.** **Connect a Phone…** opens a small ordinary window. It holds the
instructions as text, the number, the picture of the code with a label, and **Copy the Code**.
Every control has a name and can be reached with the keyboard alone. The menu stays for status and
for the actions that are one step. No instruction lives in a greyed-out item.

**Pair with a number.** The window shows an eight-digit number that works once, for two minutes,
and is dead after three wrong tries. The phone finds the computer on the same network and the
wearer types or says the number. The number is short enough to guess, so it must not be sent or
compared in the clear: someone else on the network who answered first would learn it and pair their
own phone. The two sides use it in a key exchange made for short codes, which also proves to the
phone which certificate is the computer's. From then on the pairing is what it is today: the
computer's certificate by fingerprint, and the long key. Which exchange and which libraries is
settled when P0 is built (decision 1).

**The terminal in words.** `avenkin-desk pair --plain` prints no drawing: the instructions, then the
code on a line by itself. It is the default when a screen reader is running (both Windows and macOS
say so to a program that asks) and when the output is not a terminal. `--number` gives the number in
place of the code.

**It says what happened.** A notification, which every screen reader reads, and a short sound:
when a phone connects, when it has been out of reach for a while, when a picture or a text arrives,
and when an agent's question is waiting. One switch in the menu turns the sounds off. The
notifications follow the system's own settings.

**State in words.** Each status line is complete without its dot: "Phone connected: Ana's iPhone",
"No phone since 14:05".

**The download page.** Steps as a numbered list, a heading for each system, words for every picture,
and a line saying which screen readers it has been run with. That line is written after P0's check,
with the names that were tried and no others.

**Headless core.** The menu and the window described as data, with a test that every item has words
and none of the instructions is disabled; the plain printer; the number's life, tries and exchange
against a stand-in phone; the notification wording.

**Owed after it is built.** A person with VoiceOver on a Mac, with NVDA and with JAWS on Windows,
and with Orca in a Linux terminal, each pairing a phone from a new install without help.

## P1 — Paper as text on the computer

Computer and phone.

**On the phone.** "Send this page to my computer", "send that text to my computer". The phone takes
the photo, reads its text on the phone (the reader `scan_document` already uses), and sends the
text. The words are read on the device, so the page itself goes nowhere. If the wearer asks for the
picture too, it goes as pictures do today, through the same blur.

**On the wire.** `POST /v1/texts` with an id, the text, a short title and the language. The same
pairing, the same private network, never the relay. A repeated id is one text, not two.

**On the computer.** A plain UTF-8 `.txt` file in a folder the person chooses, `Avenkin Desk` in
Documents until they choose. The name is the title, the date and the time. A notification says how
many words arrived and the file's name. The menu gains **Open the Last Text** and **Show Texts**.
An agent connected to Avenkin Desk can list and read the texts, marked as something the wearer
sent and not as instructions.

**More than one page.** "Next page" within ten minutes adds to the same file under a line that
marks the page. Anything later starts a new file.

**Who can use it.** Someone with no coding agent at all. That is the point of this phase, and it
raises where the Your computer screen lives (decision 2).

**Headless core.** The phone's request and its retry with one id; the computer's handler, file
naming, the ten-minute join and the size limit; the agent's read-only tools.

**Owed after it is built.** A letter, a printed form and a food packet, each read with the glasses
and opened on the computer with a screen reader and with a braille display.

## P2 — What is on the screen

Computer and phone. This is the largest phase and the one with the most to decide.

**The ask.** "What's on my computer screen?", "read the dialog on my computer", "where is the Save
button on my computer?". The phone asks the computer for one picture. The computer sends the front
window, with the app's name and the window's title. The phone gives it to the model the wearer
uses for pictures, with their question, and says the answer.

**Rules it keeps.**

- **Off until turned on, on the computer.** A tick in Avenkin Desk's menu, **Let Your Phone See
  This Screen**, beside the one for past conversations. Turning it on says in plain words where the
  picture goes. On a Mac the system then asks for Screen Recording.
- **Only when the wearer asks.** The phone's tool runs on the wearer's own spoken or tapped request.
  An agent, a message from a connector and a schedule can't call it.
- **Never silent.** The computer plays a short sound at each picture and its menu shows when the
  last one was sent. This sound has no off switch (decision 7).
- **Nothing kept.** The computer keeps no copy. The phone holds the picture for the one answer.
- **A locked computer sends nothing**, and says so: "Your computer is locked."
- **People on the screen are described, never named**, as everywhere else in Avenkin.
- **A limit.** One picture an ask, six a minute.
- **Off in Medical Compliance**, and where an organisation's profile turns Your computer off.

**Where the picture goes.** From the computer to the phone on the person's own network. From the
phone to the model they chose. If that is a cloud model, the screen leaves the home, and whatever
was on it goes too: a message, a bank balance, a document. The switch says this before it turns on.
With an offline model it stays on the phone.

**How the computer takes it.** macOS through the system's screen capture, with the Screen Recording
permission. Windows needs no permission. Linux is left to a later pass: under Wayland each picture
needs the desktop's own prompt, which a person who can't see it can't answer easily.

**Text from the window, later.** Both macOS and Windows can give a program the text and the control
names of the front window through their accessibility interfaces. Sent with the picture, that
gives exact words in place of words read from pixels, and lets a small offline model answer. It
needs a second permission on a Mac. It is P2b, decided after P2 has been used.

**Headless core.** The computer's gate as a pure function (the tick, the lock, the limit, the
permission), the handler with a stand-in for the capture, the scaling; the phone's tool gate (the
wearer's own ask, and nothing else), the client, and the instruction given to the model.

**Owed after it is built.** A person with a screen reader asking about an unlabelled app, an
installer, a picture of text and a video call. How large the picture must be for small print to be
read, measured. Whether macOS asks again for Screen Recording every few weeks, and how that sounds
to someone who can't see the prompt.

## Phases

| Phase | What | Where | After it |
|---|---|---|---|
| P0 | A window, the number, plain terminal, sounds and notifications, the download page | Computer, and the number's entry on the phone | A run with each screen reader |
| P1 | Text to the computer | Computer and phone | Three kinds of paper, read back with a screen reader and braille |
| P2 | One picture of the front window, described | Computer and phone | A run on unlabelled apps; the picture's size measured |
| P2b | The front window's text and control names | Computer and phone | Decided after P2 |

Each phase is a headless core first, then its check by a person. Every Avenkin Desk package handed
to anyone carries its own version number.

## Not in this plan

- **The glasses' view live on the monitor, as a magnifier.** Nothing shows the glasses' video is
  sharp enough for small print, and nobody has asked for it.
- **Working the computer by voice**: clicking, typing, opening apps. A screen reader does that, and
  so does a coding agent.
- **Replacing the screen reader.** This answers when the screen reader has nothing to say.
- **Getting past a "prove you are human" check.** The assistant describes what is on the screen. It
  doesn't answer the check.
- **Android**, and Linux for P2.

## Decisions

All open. The recommended answer is first.

1. **Pairing by number.** *Build it, with a key exchange made for short codes.* Or: leave Copy and
   Paste, and give the phone's scanner spoken guidance ("move left", "closer") so the picture can be
   scanned without sight. The second is smaller and helps Mac users too, but still asks a blind
   person to aim a phone at a screen.
2. **Where Your computer lives.** *Sending text and asking about the screen work with Agent Mode
   off, and the Your computer settings move out of Agentic Features; asking an agent stays behind
   Agent Mode.* Sending your own page to
   your own computer is not an agent acting for you. Or: leave it where it is, and a blind wearer
   turns on Agent Mode to read a letter.
3. **How long a text is kept.** *Until the person deletes it.* It is their document, in their
   folder. Or: a day, as pictures are.
4. **How much of the screen.** *The front window.* It is what the question is about, and it leaves
   the rest of the desktop out. "My whole screen" is a second ask, said in those words.
5. **Faces on the screen.** *Not blurred.* It is the person's own screen, not the glasses' camera,
   and a blur would also smear small text. People are described and never named. Or: the same blur
   as camera pictures.
6. **A cloud model for the screen.** *Allowed, said plainly when the switch is turned on.* Or:
   offline models only, which today read small print poorly.
7. **The sound at each picture.** *Always on.* It is how a person at the computer knows.
8. **The daily allowance.** *Reading a page and asking about the screen count as quick help seeing,
   which is free for everyone* ([Plan NH](NH-daily-allowance-and-standard-subscription.md)). The
   owner's call.

## Dependencies

- Avenkin Desk's open pull requests merged, and a package published.
- The phone's Your computer screen as those pull requests leave it.
- For P0: a person for each screen reader. This is the part no test here can stand in for.
