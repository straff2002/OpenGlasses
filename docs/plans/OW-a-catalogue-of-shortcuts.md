# Plan OW — A Catalogue of Shortcuts (what the phone can do that the app cannot, ready to add)

**Status:** 🚧 P0 is started (2026-12-26): the first two kinds were run on the owner's phone,
and both work. **Reading messages and finding mail both work, unlocked and locked, and the words
arrive both ways.** Finding mail also ran from Avenkin, and the assistant read the answer. The order of
"The range" stands. A Shortcut written by a script and signed on a Mac imports and runs. See "P0 as
run". P1's core (2026-12-25, PR 1587) and the first part of P2 (2026-12-26) are built: the screen, and
eight entries made by script and signed (Current Focus, Set Focus, Low Power, Hotspot, Background
Sounds, Clock Alarm, Find Notes, Add to Note). **21 more entries (2026-12-26)**,
Read Messages and Find Mail among them, make 29: "P2 as built, second part". Read Messages and
Find Mail work on the owner's phone (2026-12-27); none of the other 27 is known to have been run.
**The test step is gone from all 29 (owner, 2026-12-26)**: adding an entry makes it a tool, and its first
real run is what shows it is there. Check became Set Up, which makes that run for an entry that only
reads and advises Always Allow. Versions are dates. See "No test step", "The first run, and Always Allow"
and "Versions".
P1 built: the manifest and its reader, the entry states,
each entry's effect mapped onto the app's tool classes, a tool for each ready entry, resolving a
person before a run, the choice between a relay and opening Shortcuts, and the framing and limits on what
comes back. A failed run now passes on the
reason Shortcuts gives, and a run that failed, was cancelled or never answered is no longer recorded
as completed, for `run_shortcut` and custom Shortcut tools too. The rules an entry that sends needs
are built too (2026-12-26, unit tests only): the person is settled before the wearer is asked, and a
send follows quiet hours and the hold while away. **The relay is built (2026-12-26, Plan OB "P5 as
built")**: once set up, a Shortcut the assistant runs stays in the background, except an entry's first
run. The way it works was checked on a locked phone; Avenkin's own relay has not been. Not done: the
rest of P0's phone checks, the phone checks of these files, Send Message and a mail reply ("P2 as
built" says what each waits for), and outside agents (P3). "P1 as built" lists the choices made, and
"Before an entry that sends" what was closed and what is left. The first set and a longer list are
recommended (2026-12-26, see "The entries"), and the owner asked for both the same day; they come
from Apple's action definitions and pages; only the finds behind Read Messages and Find Mail have
been run.
**A Shortcut can start itself (2026-12-30):** a trigger inside a signed file survives import and arrives
switched off, seen on a phone. Describe Screenshot and Read Notifications are built on that. Describe Screenshot's
own file has not been run on a phone yet. Read Notifications has, with Avenkin open (2026-12-31); saying one with
Avenkin in the background is built and has not been run on a phone. See "A Shortcut that starts itself" and "Read Notifications, as built".
**Track:** Agentic features, every build that has the `run_shortcut` tool. Shown as
**Shortcuts** in Agentic Features, not under an Experimental header (owner, 2026-12-26).
**Comes from:** the owner, 2026-12-25: a library of the phone's own capabilities, offered as
Shortcuts. "We should plan how we have our own useful catalogue".
**Related:** [Plan OB](OB-your-own-agent-address.md) (P5: Shortcuts an outside agent may run, the
relay Shortcut, grants and the first-run rule), [Plan BG](BG-spine-refactor.md) (tool
descriptions feed the prompt), [Plan OI](OI-experimental-sections-and-the-meta-review-build.md)
(where unproven features are shown).

## Outcome

Avenkin offers a list of Shortcuts it has made, grouped by what they reach: Messages, Mail, Notes,
Focus, the phone's switches, the Clock. The wearer adds the ones they want with one tap each. Once
added and checked, each is a tool the assistant can use by itself, with a description the model
can choose from, and, once Plan OB P5 exists, something the wearer's own outside agents can ask
for by name. An entry exists only where the app cannot do the thing itself.

## Why

iOS gives an app no way to read Messages or Mail, to change Apple Notes, to set a Focus, to turn
Wi-Fi or Low Power Mode on, or to set an alarm in the Clock app. Shortcuts has actions for all of
these, and it can run them for the wearer. Today the assistant can run a Shortcut by name, but
only one the wearer has built and named themselves, and the model knows nothing about it except
that name. Most wearers will never build one. A catalogue closes both gaps: the Shortcut is
already built, and the app knows what it does and what to pass it.

## What exists (read in code, `main` @ `08bb8b442`)

- **`run_shortcut`** (`SiriShortcutsTool`) runs any Shortcut by name through `ShortcutRunner`:
  the `shortcuts://x-callback-url/run-shortcut` round trip with a checked token, text in and text
  out. It works only while Avenkin is in front. The output is framed as untrusted
  (`PromptInjectionPolicy`).
- **Custom Shortcut tools** (`CustomToolWrapper`) let the wearer turn one of their Shortcuts into
  a named tool with their own description. Same round trip.
- **Email and message review** (`EmailReview`, `MessageReview`) run the other way: the wearer's
  own Shortcuts automation finds the text and hands it to an Avenkin intent, and the app sorts it
  with no tools. This plan leaves that as it is.
- **The app's own tools already cover** calendar, reminders, contacts, health, music, weather,
  directions, its own timers and alarms, the torch, screen brightness, HomeKit and Home Assistant.
- **Plan OB P0b (2026-12-24, on a phone):** an app cannot start a Shortcut from the background,
  but the wearer's own automation can, with the phone locked, when the Shortcut opens no app. A
  Shortcut that opens an app waits for a tap and an unlock.

## What is known and what is not (2026-12-25)

**What Shortcuts offers, in general. Read, not run.**

- Shortcuts has actions for most of what the phone can do, grouped by the app or the part of the
  phone they reach, and some groups hold one action for each kind of thing they cover. A library
  that wraps each action as its own Shortcut runs to hundreds of entries, so one of that size is
  generated, not built by hand.
- Reading through the actions that exist on current iOS shows that finding messages,
  conversations and mail are among them. None was run to confirm what it returns.
- A Shortcut made for this use can answer a test input before doing any work, say in a comment
  what it does and which version it is, and hand back one short line of text. The sheet that
  adds a Shortcut says whether it can run when the phone is locked.
- The first use of such a Shortcut raises several questions from Shortcuts, each needing a tap:
  whether a Shortcut may run actions from the app, whether it may run another Shortcut, whether
  an entry may share its output with the app, and the entry's own question about the data it
  touches. Whether the second is asked once or once per entry is not known.

**Read, not checked on a phone.** Apple's release notes for iOS 26 list a Find Message action for
Mail and Find Message and Find Conversation for Messages. A press report of iOS 27 lists Search
in Messages, Mark as Read, Delete Messages and Open Inbox. Apple documents signing an exported
Shortcut file on a Mac so that anyone can import it; reports say the command is fragile, and one
says the import link takes only iCloud links.

**Not known:**

- What each action hands back, for every kind but messages and mail (settled 2026-12-26, see "P0 as
  run").
- Whether each runs with the phone locked, or opens its app and so waits for a tap. Messages and
  mail do run locked.
- Why the find in Messages does not hand its items back newest first, and whether it is the same on a
  released iOS. The phone was on an iOS 27.4 beta.
- What each asks the first time, and whether an answer of Always Allow holds.
- Whether a signed Shortcut file imports from a link. From a file it does.

**Settled 2026-12-26:** the mail research's open question (2026-10-31: does the body of an email
arrive while the phone is locked?). It does. Reading mail with a mailbox password or a sign-in stays
out.

## Design

### What an entry is

One Shortcut, made by us, that does one job.

- **Text in, text out**, the same contract as Plan OB's template. It opens no app, so it can
  finish in seconds and run locked. An entry that cannot avoid opening an app says so in the
  catalogue and is never offered for running locked.
- **Its own job and nothing else.** No step is there for the app to test it ("No test step").
- **A plain refusal.** Given nothing, or the wrong thing, it hands back one sentence saying what
  it needs.
- **A comment at the top** for a person reading it in Shortcuts: what it does, what it reads or
  changes, the version.
- **A fixed name.** A Shortcut is run by name, so the name does not change with the app's
  language and carries "Avenkin" so it cannot collide with one of the wearer's own.

The app carries a manifest beside them, one record per entry: the id, the fixed name, a title
and description in the app's string catalog, what the input is, what it reads or changes, the
version, the lowest iOS it needs, where to get it, and whether a locked run is expected.

### The entry does the exact part, not the wearer (added 2026-12-25)

The wearer says an ordinary sentence. The assistant turns it into the entry's input, and the
entry and the app between them cope with what is loose in it. An entry that works only when
the wearer gives an exact name or a formatted input is not finished.

- **Named inputs the assistant fills in.** The manifest gives each input a name, a kind and a
  one-line meaning, and that becomes the tool's schema. "Anything unread from Sam this week"
  becomes a person, a time span and unread only, with nothing typed by the wearer.
- **Loose matching on people and names.** A first name finds the conversation, the note or the
  mailbox it most plainly means. The app resolves a person from Contacts before the run, and
  the entry accepts part of a name.
- **When a name fits several people, the one the wearer talks to wins.** The entry reads recent
  items first and keeps those whose conversation or sender fits the name, so a person written
  to every day is found ahead of three others with the same first name who are not. Mail is
  matched on the sender's name and on the addresses Contacts holds for that person, so mail
  from an address with no name on it is still found. A relationship
  ("my mum", "my partner") is resolved from the wearer's own contact card before the run and
  beats a name. The answer says who it took the name to mean, in full, so a wrong guess is
  heard at once. The assistant asks which only when two fit and neither is clearly the more
  recent, and it never picks between them when the entry changes or sends something.
- **Filter where the search happens.** If the Shortcuts action can filter on sender,
  conversation, unread or folder, the entry filters there. Fetching the newest few hundred and
  checking each afterwards misses older matches, and is used only where the action offers no
  such filter, and then the answer says how far back it looked.
- **One entry, several ways to ask.** The latest one from a person, anything unread, anything
  that mentions a word, within a time span, and combinations of those, through the same entry.
  A new way of asking is a new input, not a new entry.
- **Forgiving input.** A bare word where a structure was expected is read as the most likely
  input (a person, for reading messages), not refused.
- **Capped.** Each entry has a ceiling on how far back and how many it returns, set in the
  entry and not by the caller, so one request cannot carry a month of messages off the phone.
- **Answers shaped for speaking.** Who, when and the words, newest first, short enough to say
  aloud, with a plain sentence when nothing matches. Where an item can be acted on later
  (answered, marked, added to), it carries an identifier that is the item's own, not one made
  from its date.
- **A failure says why.** When a run fails, the reason Shortcuts gives is passed to the
  assistant as untrusted text, so it can correct a wrong name or input and try again without
  asking the wearer. The wearer's own Shortcuts, run by name through `run_shortcut`, get the
  same.

### An entry has to earn its place

| What the wearer wants | The app's own tool today | A catalogue entry |
|---|---|---|
| Calendar, reminders, contacts, health, music, weather, directions | Yes | No |
| Read recent messages, or search them | None: no access | **Works**, unlocked and locked (2026-12-26): the words, the time, and the sender or the conversation |
| Send a message without the compose sheet | Opens the sheet; needs a tap | Yes, asked every time |
| Find mail | None: no access | **Works**, unlocked and locked (2026-12-26): time, sender's name and address, subject and body. No credential involved |
| Apple Notes: find, add to, make | None: the app has its own notes only | Yes |
| Which Focus is on; turn one on | None | Yes |
| Wi-Fi, Bluetooth, mobile data, Low Power, aeroplane mode, orientation lock | None | Yes |
| Alarms and timers in the Clock app | Its own only | Yes |
| Put text on the clipboard with the app closed | In front only | Yes |
| Personal Hotspot, silent mode, the phone's volume | None | Yes |
| The system's accessibility settings (Live Captions, Background Sounds, contrast, invert) | None | Yes, in the second set |
| Files and Safari (find a file, add to a text file, the reading list) | None | Later, if asked for |
| Another app's actions (a robot vacuum, a VPN) | None | No: that is the wearer's own Shortcut, run by name as today |

Where the app has its own tool, that tool is used and no Shortcut ships. Outside agents reaching
the app's own data is Plan OB P3, not this plan.

### The range (2026-12-25)

The entries themselves are under "The entries", below. What is fixed here is the range: the kinds of entry the catalogue carries, the order they are tried in, and
what it never carries. The order is by what a wearer gains with their hands full, and by what
the first run of one entry tells us about every entry of its kind.

| | Kind of entry | What the wearer gains | What the first run of one proves |
|---|---|---|---|
| 1 | Reading messages | "Did anyone message me?", read out | Whether the words, the sender and the time come back; whether it runs locked. The largest unknown in the plan |
| 2 | Finding mail | "Any mail from the office?" with no mailbox password anywhere | The mail research's question: does the body arrive, and locked? |
| 3 | Reading the phone's own state, such as which Focus is on | The assistant can hold what is not urgent | The plainest read. The baseline for a locked run and its time |
| 4 | A plain switch, such as saving power | One spoken sentence where there were four taps | The plainest change: does a switch run locked, with no question? |
| 5 | Reading Apple Notes | A note the wearer keeps there, read out | Whether a note's text comes back, and what a locked note does |
| 6 | Adding to Apple Notes | "Add milk to my shopping note" | A change that takes text: how the note and the text are both passed in one input |
| 7 | A switch with a choice, such as a Focus for an hour | "Do not disturb until three" | How a choice and an end time are passed |
| 8 | The Clock's alarms and timers | An alarm that sounds whatever Avenkin is doing | Whether a Clock action opens the Clock, and so waits when locked |
| 9 | Sending a message | Sent with no compose sheet to tap | Whether Shortcuts itself asks before each send, and what it does locked |
| 10 | Leaving a mail draft | A reply written, for the wearer to send | Whether it opens Mail. The safe form of sending mail |
| 11 | A switch that changes the network, such as the hotspot | "Turn on my hotspot" for a laptop in the van | What happens to a run when the network changes under the app |
| 12 | The system's accessibility settings | Captions, background sounds or contrast, asked for aloud | Whether these settings behave like the other switches |

**Wider, once those work:** sound and silence, the clipboard, the journal, where the car was
parked, files the wearer keeps, the browser's reading list, time spent in apps.

**Never carried, and why:**

- **Anything that deletes.** The plan's rule.
- **Anything that runs commands on another computer.**
- **Capture the wearer did not start and cannot see:** a photo, a video, a screenshot, a sound
  recording. The app has its own capture, with its own rules.
- **Switches that can cut the glasses or the assistant off** in the middle of the sentence that
  asked for it: aeroplane mode, Bluetooth, mobile data, Wi-Fi. An outside agent could not even
  be told it had happened.
- **Entries that only open something:** an app, a call, the control centre. They wait behind a
  tap when the phone is locked, and the app already opens apps and places calls.
- **Sending mail.** A draft is the entry; the wearer sends.
- **Anything the app's own tools already do:** calendar, reminders, contacts, weather, music,
  podcasts, health, directions, the torch, brightness, speaking and notifications.
- **Settings nobody asks for aloud:** mobile plans, roaming, charge limits, wallpapers.

### The entries (2026-12-26, recommended, for the owner to confirm)

Entries 1 and 2 work on a phone (2026-12-27); the finds behind them were run first (see "P0 as run").
Each fact says where it was read:

- **[iOS files]** Apple's own action definitions or wording inside the iOS 27.2 simulator runtime. It
  shows the action exists in iOS, not how it behaves on a phone.
- **[Mac]** the same files on macOS 27.4. The simulator carries no definitions for Mail, Notes,
  Journal or the accessibility settings, so for those the phone is **unconfirmed**.
- **[Apple]** Apple's "What's new in Shortcuts" pages, with the iOS version they give.
- **[assumed]** not found in any of these.

The app needs iOS 26, so an entry's lowest iOS is 26.0 unless it says otherwise.

#### The first set

One entry for each kind in "The range", in its order. Version 1 of each.

| | Entry | Id | Inputs | What it hands back | Effect | Expected locked |
|---|---|---|---|---|---|---|
| 1 | Avenkin Read Messages | `read_messages` | `person` (person), `words` (text), `unread_only` (boolean), `since` (date), none required | Up to 10, newest first: who, when, the words, the message's own identifier | reads private text | yes: the find ran locked |
| 2 | Avenkin Find Mail | `find_mail` | `person` (person), `subject_words` (text), `unread_only` (boolean), `since` (date), none required | Up to 5, newest first: sender, when, subject, the start of the body | reads private text | yes: the find ran locked |
| 3 | Avenkin Current Focus | `current_focus` | none | The Focus that is on, or "No Focus is on" | reads the phone's state | yes |
| 4 | Avenkin Low Power | `low_power` | `state` (choice: on, off), required | "Low Power Mode is on" | changes | yes |
| 5 | Avenkin Find Notes | `find_notes` | `words` (text), `title` (text), `since` (date), none required | Up to 3 notes: title, when changed, the text, cut short; the titles only when more match | reads private text | to be found out |
| 6 | Avenkin Add to Note | `add_to_note` | `note` (text), `text` (text), both required; `checklist` (boolean) | The full title of the note it added to; or the titles that fit, and nothing changed | changes | to be found out |
| 7 | Avenkin Set Focus | `set_focus` | `state` (choice: on, off), required; `focus` (text), `until` (date) | The Focus, and when it ends | changes | yes |
| 8 | Avenkin Clock Alarm | `clock_alarm` | `alarm` (text: its name or time), `state` (choice: on, off), both required | The alarm it switched, with its time and name | changes | yes |
| 9 | Avenkin Send Message | `send_message` | `person` (person), `text` (text), both required | "Sent to" and the full name | sends | to be found out |
| 10 | Avenkin Draft Mail Reply | `draft_mail_reply` | `person` (person), `text` (text), both required; `subject_words` (text) | Which mail the reply is to, and that it waits in Mail | changes | no: it opens Mail |
| 11 | Avenkin Hotspot | `hotspot` | `state` (choice: on, off), required | "The hotspot is on" | changes | yes |
| 12 | Avenkin Background Sounds | `background_sounds` | `state` (choice: on, off), required | "Background sounds are on" | changes | yes |

What the wearer gains with their hands full, the action behind it, and why the app cannot do it:

1. **Read Messages.** Hears what came in, from whom, without taking the phone out. Wraps Find Message
   (Messages) [Apple, iOS 26]. A message there has a body, a sender, a date, a conversation, a read
   mark and an identifier of its own [iOS files]. The find does not hand them back newest first, so the
   entry fetches many and puts them in order before it cuts to 10. The app has no access to messages.
2. **Find Mail.** "Anything from the office today?" with no mailbox password. Wraps Find Message (Mail)
   [Apple, iOS 26]. It filters on read, sender, subject and date sent, and **not** on mailbox or on
   words in the body [Mac], so the input is `subject_words` and the description must say so. A found
   mail has no identifier of its own [Mac]. The app has no access to mail.
3. **Current Focus.** Lets the assistant keep back what can wait. Wraps Get Current Focus [Apple, iOS
   16.1; iOS files]. An app can learn only that some Focus is on, not which.
4. **Low Power.** One sentence when the battery is going. Wraps Set Low Power Mode [Mac; phone
   assumed]. `device_info` reads the switch; no app can change it.
5. **Find Notes.** Hears the note kept in Apple Notes. Wraps Find Notes [Apple, iOS 16; iOS files],
   which filters on name, content, folder, tags and dates and gives the body [Mac]. The app's own
   notes are a separate store.
6. **Add to Note.** Adds to the shopping list with both hands busy. Wraps Append to Note, and Append
   Checklist Item when `checklist` is true [Apple, iOS 16, for the first; Mac for both]. It adds only
   when exactly one note fits.
7. **Set Focus.** "Do not disturb until three." Wraps Set Focus, which takes on or off and an end by
   time [iOS files]. No app can set one.
8. **Clock Alarm.** Switches off tomorrow's six o'clock without finding the phone. Wraps Toggle Alarm
   after finding the alarm by name, hour and minute [iOS files]. The app's own alarm already rings
   through silent mode and Focus, so a new Clock alarm adds little. Alarms the wearer already keeps in
   the Clock are what the app cannot see.
9. **Send Message.** Sent without a sheet to tap. Wraps Send Message with Show When Run off [Apple, iOS
   16.5; iOS files]. The app's own `send_message` can only open the sheet. **Lowest iOS 27.0:** Apple's
   iOS 27 notes list a fixed fault where a Shortcut holding this action might fail to import or share.
10. **Draft Mail Reply.** Answers a mail that was just read out; the wearer sends it. Wraps Mail's
    reply action, which opens Mail [Mac; phone assumed]. Only a reply earns a place: the app already
    opens a new mail filled in. If the phone has no such action, this entry is dropped, not replaced.
11. **Hotspot.** Gets the laptop in the van online from the roof. Wraps Set Personal Hotspot [Apple, iOS
    16; iOS files]. Apple says it can be found for only a short time after it is switched on. No app
    can switch it.
12. **Background Sounds.** Steady noise in a loud or an unsettling place. Wraps Set Background Sounds
    [Mac has the setting; phone assumed]. Chosen over Live Captions, because the app has captions of
    its own, and over the display settings, which do nothing for someone not looking at the phone.

Rules the set adds:

- **The text to send is never cut.** For an entry that changes or sends, a text input over 500
  characters is refused, saying it is too long, and nothing is run (built 2026-12-26).
- **Entry 9 waits for the points under "Still open before an entry that sends is added".** The four
  it first waited for are built (2026-12-26, "Before an entry that sends").
- An entry's description says what it cannot do (mail: not the body's words) as well as what it can.

#### Further entries worth having

Not in an order, and none runs until the entry of its kind in the first set has worked.

**Messages**
- React to a message with a Tapback. Kind 9: it sends.
- Mark a conversation as read once it has been read out. Kind 1's data, changed: a new kind.
- Answer a particular message in its thread, by the identifier entry 1 hands back. Kind 9.

**Mail**
- Mark a mail as read once it has been read out. A new kind, with the message one.

**Apple Notes**
- Make a note, named and in a folder. Kind 6.
- Tick off, or put back, an item on a checklist: "done the milk". Kind 6. The best of this list.
- Add a photo's or page's link to a note. Kind 6.
- Pin a note, or move it to a folder. Kind 6.

**Focus, sound and silence**
- Silent mode on or off. Kind 4. The action is in iOS and not on the Mac.
- The ringer's or the media volume, to a level. Kind 7.
- Announce Notifications on or off, so that Siri and Avenkin do not both speak. Kind 4.
- Silence unknown callers on or off. Kind 4.

**The Clock**
- What alarms are set, and which are on. Kind 3.
- Set an alarm in the Clock itself, for a wearer who wants all of them in one place. Kind 8.
- Start, pause or ask after the Clock's timer. Kind 8.
- A stopwatch: start, lap, stop. Kind 8. The app has none.
- Skip the next sleep alarm. Kind 8.

**The screen, for someone who does look at it**
- Orientation lock; dark or light appearance; Always On Display. Kind 4.

**Accessibility**
- Live Captions for whatever the phone itself is playing. Kind 12.
- LED flash for alerts, mono audio, vehicle motion cues, audio descriptions. Kind 12.
- Increase contrast, reduce white point, invert, colour filters, reduce motion. Kind 12.
- Answer calls automatically, for someone who cannot reach the phone. Kind 12, and the owner's call:
  it opens the microphone to whoever rings.

**The phone's own state**
- Which Wi-Fi network the phone is on. Kind 3.
- Whether a VPN is connected, and which. Kind 3.
- Time spent in an app or a site today. Kind 3. The answer is private, though nobody else wrote it.

**The clipboard**
- Put text on the clipboard with the app closed. Wider.
- Read what is on the clipboard. Wider; reads private text, and a password may be on it.

**Writing things down**
- Add a journal entry. Wider. Apple's definition asks for the phone to be unlocked [Mac].
- Add a line to a text file kept in Files. Wider.
- Find a voice memo and hand back its words. A new kind: recordings the wearer made themselves.

**Reading for later**
- Add a link to the reading list, or say what is on it. Wider. Adding opens Safari [iOS files].

**People (a new kind: where someone is)**
- Be told when someone who shares their location arrives or leaves. Reads another person's movements,
  so it needs its own decision before anything else.

#### Looked at and rejected

| Candidate | The rule |
|---|---|
| Deleting messages, conversations, mail, notes, folders, tags, alarms, files | "Anything that deletes" |
| Aeroplane mode, Bluetooth, mobile data, Wi-Fi | "Switches that can cut the glasses or the assistant off" |
| Sending a mail or a saved draft | "Sending mail" |
| Recording sound, taking a photo, a video or a screenshot | "Capture the wearer did not start and cannot see" |
| Running a script on another computer | "Anything that runs commands on another computer" |
| Opening an app, a conversation, a mailbox, Control Centre; placing a call | "Entries that only open something" |
| A new mail draft | The app already opens one filled in |
| Calendar, reminders, contacts, weather, music, song recognition, podcasts, health, directions, torch, brightness, speaking, notifications | "Anything the app's own tools already do" |
| Where the car is parked | The app's `parking` tool saves and finds it |
| Battery level, storage, steps, where I am, time in another city, sports results | The app's own tools answer these |
| Mobile plans, roaming, voice and data, charge limit, wallpapers, AirDrop receiving | "Settings nobody asks for aloud" |
| Turning a VPN on or off | "Another app's actions", and it can cut the assistant off |
| Finding, saving or sorting photos | "Files or pictures in or out" (Not in this plan) |
| The hotspot's password, read or set | No rule yet: see the first proposal below |

#### Changes to the range, proposed

Nothing in "The range" has been altered. For the owner:

1. **Never carry an entry that hands back or sets a password.** A password would go to the model.
2. **Row 8's gain should read** "Switch an alarm you already keep in the Clock". The app's own alarm
   already sounds whatever Avenkin is doing.
3. **Drop "where the car was parked" from "Wider"**, since the app has its own tool.
4. **Turning a VPN off** belongs with the switches that can cut the assistant off.
5. **Health is ruled out as covered, but the app only reads most of it.** Logging water or a blood
   pressure by voice is a gap. It is better closed in the app than by an entry for each measure.

#### What only a phone run can settle

For every entry: whether it opens an app, what it asks the first time, whether Always Allow holds,
whether it runs locked and how long it takes.
Also whether an action marked [Mac] or [assumed] is in the phone's list at all, and under what name.

| | Entry | Record as well |
|---|---|---|
| 1 | Read Messages | Whether body, sender and date come back as text; the filters the editor offers; a sender not in Contacts; a group; what a message that is only a picture gives; whether reading marks it read |
| 2 | Find Mail | Whether the body arrives, whole or cut, and locked; whether a sender filter takes a plain address; whether every account is searched; mail not yet downloaded; whether reading marks it read |
| 3 | Current Focus | The answer with none on; a Focus the wearer named; what a scheduled one gives |
| 4 | Low Power | Whether it runs with no question; whether it stays on when charging |
| 5 | Find Notes | Whether the body comes back; what a locked note gives (its title, nothing or an error); shared notes; whether a checklist keeps its ticks |
| 6 | Add to Note | Whether the note can come from a find by part of its name; whether a line break is added; a locked note; a checklist item in a note that has no checklist |
| 7 | Set Focus | Whether the Focus can be chosen from text or only picked in the editor, in which case the entry needs a branch for each; how the end time is passed; ending one that a schedule started |
| 8 | Clock Alarm | Whether it opens the Clock; finding by time as well as by name; two alarms at one time; whether the sleep alarm is among them |
| 9 | Send Message | Whether Shortcuts asks before every send with Show When Run off; locked; which of a person's numbers it uses; what comes back when it fails to send; whether the Shortcut imports |
| 10 | Draft Mail Reply | Whether the reply action exists and takes what entry 2 finds; whether the draft is kept if the wearer never looks; what happens locked |
| 11 | Hotspot | Whether the app's connection and the glasses survive it; how long the hotspot can be found; what it says with no mobile signal |
| 12 | Background Sounds | Whether it plays through the glasses; whether it stops or lowers Avenkin's voice; whether the microphone hears it |

### No test step

Until 2026-12-26 every entry began with a step that compared its input with a fixed test text and
answered with its name and version, and a Check button ran it. The owner had it removed: "Can we remove
test text / functionality from shortcuts please". It was the first thing a wearer read when adding a
Shortcut, and it had nothing to do with what the Shortcut does.

The app still cannot list the wearer's Shortcuts, so an entry is one of five things:

- **Not added.**
- **Added**, from the moment the wearer sends it to Shortcuts from the screen. The app keeps the version
  it handed over. It is a tool from here on.
- **Ready**, once a run of it has finished on this phone.
- **Update available**, when the manifest's version is higher than the one kept. It is not a tool until
  the new version is added.
- **Didn't run**, when its first run stopped on an error. It stops being a tool, the assistant is told it
  may not be in Shortcuts or not under its name, and the screen offers Add Again, and Set Up once more or,
  for an entry that changes something, Use It Again.

The first run always opens Shortcuts, never the relay, because that is when Shortcuts asks its questions
and the wearer has to be there. Once one run has finished, the relay may be used, and a later error is that run's
own and changes nothing. A run that was cancelled or never answered changes nothing either; on a first
run the assistant is told to ask what Shortcuts showed.

What this costs:

- An entry the wearer never finished adding reads "Added" until it is set up or first asked for.
- For an entry that changes something, Shortcuts' questions come at first use, which may be when the
  wearer's hands are full. The screen says to ask the first time with the phone in hand.
- The app knows which version it handed over, not which one is there. If the wearer keeps an old copy, the
  new one gets another name and the old one goes on running. The screen says to delete the old one first.
- A first run that fails for another reason, such as a refused permission, reads as "Didn't run" too.
  Shortcuts gives its reason in the phone's language, so the app does not try to tell them apart. The
  entry's screen shows that reason in Shortcuts' own words (2026-12-27, after "Didn't run" said nothing
  useful on the owner's phone), whether Set Up or the assistant started the run. It is one line of at most
  300 characters, held until the app closes and never logged or saved, because Shortcuts may quote what the
  Shortcut was reading. When the first run timed out there is no reason to show.

What Shortcuts sends back when it has no Shortcut of the name, an error or nothing, has not been seen on
a phone. If it is nothing, the entry stays ready and the assistant says no answer came.

Shortcuts never deletes anything for us: an older copy is the wearer's to remove.

### The first run, and Always Allow

The owner, adding entries on a phone (2026-12-26): "you run a check and this starts the shortcut and shows
the none / allow once / always allow notifications. Maybe we need to advise that select always allow for
agentic access?"

- **An entry that only reads has Set Up**, shown until a run has finished. It is one real run, with Shortcuts
  in front and the wearer there to answer. What was read is dropped: the app keeps only how the run ended. All
  eight that read can run with nothing asked of them. Find Notes would only ask for words, so it is given one
  letter (`setUpInput` in the manifest), or it would never open Notes.
- **An entry that changes something has no Set Up.** Nothing is changed just to raise questions. The screen
  says that Shortcuts may ask the first time.
- **Both say, before the first run, to choose Always Allow**, what it saves (answering each time, perhaps when
  nobody is looking at the phone) and what it gives: what a Shortcut finds goes to the assistant without
  Shortcuts asking again. It does not change what Avenkin asks.
- **Don't Allow** reads as "Didn't run" if Shortcuts reports an error. The screen says to delete the entry and
  add it again, so that Shortcuts asks again. Shortcuts also keeps the answer somewhere in the Shortcut's own
  settings; the path is to be read on a phone before the screen names it.
- A new copy of an entry has no answers yet, so an update means answering again. The screen says so.

The check before this stopped at the test answer. So it could raise the question about handing text to
Avenkin and not the ones about Notes, Messages or Mail. That is read from the steps; which questions come,
and whether one Always Allow covers them all, is for the phone.

### Versions

An entry's version is **the day its own steps last changed, as YYYY.MM.DD** (owner, 2026-12-26: "YYYY.MM.DD
following the main version?"). The manifest holds it as one number, 20261226, so a later one is higher and the
old 1, 2 and 3 are lower than any. The reader refuses a number that is not a real day.

- It does not move with the app's releases. A new version makes the wearer delete, add and allow the entry
  again, so an entry that did not change keeps its date.
- It is in the comment at the top of the Shortcut and on the entry's screen in Avenkin, so a person can
  compare the two. The app itself cannot read the one in Shortcuts.
- One date a day. A second change on the day a version shipped takes the next day's date.

### Who can use an entry

- **The assistant.** Each ready entry is registered as its own tool, with the manifest's
  description, so it reaches the prompt and the tool schemas the way every tool does.
  - **By the relay, whenever the wearer has set it up** (added 2026-12-25). An app may start a
    Shortcut only by opening the Shortcuts app, so a run through `ShortcutRunner` puts
    Shortcuts in front and comes back, in the middle of a conversation. Plan OB P5's relay
    Shortcut is started by the wearer's own automation, so nothing comes to the front, and it
    runs with the app closed or the phone locked. Once the relay is set up and has answered
    its test, every run the assistant makes, after an entry's first, goes through it, Avenkin in front or not, and so
    do the wearer's own Shortcuts run by name through `run_shortcut`.
  - **By `ShortcutRunner` otherwise.** With no relay, or when the relay gives no answer in
    time, the run falls back to opening Shortcuts, which works only while Avenkin is in
    front. The app says once that setting up the relay stops the switching, and where. *Not built:
    the row on the Ready-made Shortcuts screen says it instead.*
  - The relay needs Avenkin's notifications allowed and adds about a second. A run that goes
    through it is asked, framed and limited exactly as one that does not.
- **The wearer's outside agents (Plan OB P5).** An entry can be put on an address's list like
  any Shortcut. Unlike the wearer's own, it comes with a description and an input the agent can
  read from `list_shortcuts`. Grants, the first-run rule and the 2 KB limit are Plan OB's.
- **The wearer**, from Shortcuts, Siri or the Action Button, since it is an ordinary Shortcut.

### What it may do, by what it touches

| An entry that | For the assistant | For an outside agent |
|---|---|---|
| Reads the phone's own state (Focus, battery, network) | Runs when asked | Ask first; the wearer may set Always |
| Reads private text (messages, mail, notes) | Runs when the wearer asked for it | Ask first; the wearer may set Always, per agent |
| Changes something that can be undone (a switch, a Focus, an alarm) | The app's existing rule for tools that change things | Ask first; the wearer may set Always |
| Sends, in the wearer's name | Asked every time | Ask first, and it cannot be raised |
| Deletes | Not in the catalogue | Not in the catalogue |

- **What comes back is other people's words.** Messages, mail and notes are untrusted. For the
  assistant they go to the model only inside the untrusted envelope, as `run_shortcut` output
  does today. For an outside agent, the entry's description says the text was written by others.
- The assistant's side maps each entry onto the app's existing tool effect classes and
  authorisation policy; it adds no second set of rules.
- An organisation profile can turn the catalogue off, and can leave out the entries that read
  private text.

### How entries are made and handed over

Two ways, and P0 picks.

- **By hand, as iCloud links.** Built in Shortcuts on the owner's Mac, shared from his account,
  the link kept in the manifest. This is how Shortcuts are ordinarily shared. The Shortcut itself is not in the
  repository, and every change is a new link made by hand.
- **From the manifest, as signed files.** A script writes each Shortcut, a Mac signs it for
  anyone to import, and the file ships in the app or on the site. Entries are then reviewed as
  text and rebuilt by one command, which is what a catalogue of more than a few dozen needs.
  Shown to work from a file (2026-12-26): a file written by a script and signed with
  `shortcuts sign --mode anyone` was added on the phone and ran. From a link was not tried.

Either way an update is a new date in the manifest ("Versions"), compared with the one the app last handed
over.

## Phases

**P0: phone checks (no app code).** On the owner's phone, current iOS.

1. For one entry of each kind in "The range", in that order: build the smallest Shortcut around
   the action and record what it hands back, whether it opens its app, what it asks the first
   time, and whether it runs from the existing `run_shortcut` tool. Read the
   action's own options in the Shortcuts editor first: they show the input it expects and cost
   nothing. Run each twice, unlocked and then locked, and stop at the first answer that changes
   the order.
2. Run the ones that open nothing with the phone locked, by Plan OB P0b's automation path.
3. Mail: does Find Message return the body, and does it while locked?
4. Sign one hand-built Shortcut file and one script-built file on the Mac; import each on the
   phone from a file and from a link.
5. Whether "may this run another Shortcut" is asked once or once per entry, and whether a shared
   Shortcut keeps Allow Running When Locked.
6. For each find action (messages, mail, notes): which fields it can filter on, sender,
   conversation, unread and folder above all, and whether an item has an identifier of its own.
   Read in the editor; no run needed.

Done when each row of "An entry has to earn its place" is marked works, works unlocked only, or
does not work, and the way of making entries is chosen.

**P0 as run (2026-12-26): messages and mail.** An iPhone Air on an iOS 27.4 beta. Every Shortcut was
written by a script and signed on a Mac. Only the shape of what came back is recorded here.

| | Messages | Mail |
|---|---|---|
| Unlocked, from the Shortcuts app | Works | Works |
| Locked, from a Time of Day automation | Works, in about a second, with nothing to approve | Works, in about a second, with nothing to approve |
| From Avenkin's `run_shortcut`, unlocked | Not run | Works: three runs, about 1,700 characters back each time. 7.9 and 13.5 seconds with a question from Shortcuts, 1.3 seconds once it was set to Always Allow |
| Complete | 22 messages in 2 days. Every text seen in one conversation in Messages was among them | The newest 5 were the first 5 of the newest 50 |
| Order | **Not newest first**, see below | Newest first |
| Words | Yes, for SMS and iMessage. 3 of the 22 had none; one was at the time of a photo | The body, not a preview: about 780 to 4,400 characters in the items read |
| Sender | A contact's name. Empty for a sender in Unknown Senders, where the conversation gives the number | Name and address |

*The locked runs.* The phone lay face down until after the run. For mail, the notification hid its
text until Face ID opened it, and the answer held a mail that had arrived six minutes before. For
messages, the count and the total length of the words were exactly those of the unlocked run: 22 items,
1,252 characters. Both checks told the answer to a notification. Neither handed it to another app while
locked.

*The run from Avenkin.* The assistant asked for approval, Shortcuts came to the front, asked its own
question, and Avenkin came back with the answer. The Shortcut returned the first 250 characters of each
body, and the assistant told the wearer what the five mails were.

*Rules for a find step, learned the hard way:*

- **Every number comes from a Number step.** The editor drops a number written as text and says
  nothing: the days went empty, and the limit fell back to 5. An early check that seemed to show
  iMessage texts missing had compared 5 with 5.
- **A small limit on messages gives the wrong ones.** Asked for the latest first, the find put
  three older items, the ones with no words, ahead of newer texts and gave the rest in order. So a
  limit of 5 returned those three and left out newer texts. So the entry fetches many more than it
  returns, and the entry or the app puts them in order before cutting. Mail did not need this.
- **The last step is set to respond**, or a run from the Shortcuts app shows nothing.

*Step 4, a signed file.* `shortcuts sign --mode anyone` took about five seconds, and the file was added
from Files on the phone and ran. Not tried: a hand-built file, and a link.

*Step 6, what each find can filter on.*

- **Messages, read in the phone's editor:** read or not, body, subject, sender, date. **No
  conversation filter**, so a conversation is matched after the fetch. Apple's definitions on a Mac
  give a message and a conversation an identifier each; whether the phone's editor offers it was not
  looked at.
- **Mail:** the date received filters and sorts on the phone. The phone's full list was not read.
  Apple's definitions on a Mac list read or not, sender, subject and date sent, with no mailbox,
  account or body, and show no identifier on a found mail.

*What Shortcuts asked.* The first mail check asked to allow notifications. A check that copied its
answer to the clipboard was asked whether it may copy 10 messages there, with previews, though only
times and lengths were in the text; it offers Allow Once and Always Allow. An answer handed to Avenkin
raises the same kind of question, naming Avenkin, the 5 mails and their 5 senders. So the first run of an
entry that reads needs the wearer at the phone, and the screen should say so. **Always Allow held** on
the next run, which returned an answer of the same length, so whether it covers mail that arrives later
is not known. Nor is what happens if the question comes up while the phone is locked, which matters for
the relay. Avenkin's own approval was asked on every run, and Shortcuts came to the front each time;
the relay that ends the switching was not built then (Plan OB P5 has it now).

*A rule this needs.* The find covers Unknown Senders, which is where one-time codes from banks and
sign-ins arrive. An entry that reads messages, or mail, could hand one to the model. See "Decisions
owed".

*Not run:* messages from `run_shortcut`; every other kind.

**P1: the core (headless).** The manifest and its reader, the entry states and what moves an
entry between them, the version comparison, the effect class of each entry and
its mapping onto the existing authorisation policy, tool registration from ready entries only,
choosing the relay or the app switch for a run and falling back when the relay is silent,
the input schema built from the manifest, resolving a person before a run, the reason for a
failed run, and the framing and length limit of what comes back. Tests for each, and a guard that every
manifest entry has a description, an effect and a version.

**P1 as built (2026-12-25, PR 1587).** The code is in `Services/ShortcutEntries/`. Choices made in
the build, for the owner to confirm:

- A tool is named `shortcut_` and the entry's id. The Shortcut is handed one JSON object as text.
  (P1 also had the test answer, since removed.)
- Only an entry that was added is a tool. One with an update available is not offered until the wearer has
  added the new version, because the tool's inputs are the new version's.
- Limits: 2,000 characters of output, 300 of a failure reason, 500 for one text input and 2,000
  bytes for the whole input. A text input over 500 characters is cut for a read and refused for an
  entry that changes or sends.
- Entries are offered only while `run_shortcut` is switched on. An entry that sends is withheld in
  Medical Compliance, as `send_message` is.
- A relay that took a run and never answered: recorded as unknown and not repeated. *Changed
  2026-12-26: a read was run again by opening Shortcuts until the relay was built.*
- "Clearly the more recent" is seven days.
- Titles and descriptions are English in the manifest. Moving them to the string catalog is P2's.
- Which entries were added, at which version, and whether a run has finished, are kept in the app's
  preferences.

**Before an entry that sends (built 2026-12-26).** Four things P1 left open, closed. Nothing here
has looked anyone up in a real Contacts or run a real Shortcut.

- **The person is settled first.** The router prepares the call once, before anyone is asked. The
  approval names the person found, in full, and the text, and the run uses exactly what was shown.
  When a name is unclear or an input is missing, the answer says so and no approval goes up. A
  plan's one yes pays for a send only while the send would still be asked about in the same words.
- **The same name is not the same person.** Two contact cards with one name are one person only
  when they share a number or address. A send or a change asks which, telling them apart by number
  or address. A read looks at both and says so.
- **A name nobody has is refused for a send or a change**, and so is any name when Contacts may not
  be read. A number or an address is accepted as the person, and only that one is used. A read
  still passes the words on.
- **Quiet hours and the hold while away know an entry that sends**, as they do `send_message`. An
  entry that changes something follows the rule for the app's own tools that do, and runs when
  asked, away or not.
- A skill pack or a Siri action cannot run any entry, one that only reads included: that rule goes
  by the tool's name, which does not say which kind it is.
- Activity says "a Shortcut" for an entry that failed, was declined or was held.

Still open before an entry that sends is added:

- The approval shows the first 140 characters of a text. A text over 500 is refused for an entry that
  changes or sends, and nothing is run; a read still loses the end of a long search.
- "Which one?" names four people at most, so a fifth of the same name is not offered.
- Two cards for one person that hold the number in different forms (with and without the country
  code) count as two people, so a send asks which.
- Limited access to Contacts counts as none, as it does for the app's other contact lookups, so the
  answer says Contacts may not be read.

Not built in P1:

- The once-only line saying the relay stops the switching, and the organisation profile's switch.
- A source for when the wearer last wrote to someone, and a read of the wearer's own card for
  relationships. Both have a seam and no source, so the most-recent rule and "my mum" do nothing
  yet.
- A link from an entry that reads private text to `PrivateSpanCheck`, which has no source for
  messages.

Where the code differed from this plan:

- A failed call's text is framed as untrusted on only some provider paths, so the reason for a
  failed run is framed where it is made.
- The Activity trail uses a tool's own title only for a completed call. A run that failed, was
  cancelled or never answered now reads "Tried to run a Shortcut".
- A run that failed or was cancelled is recorded with the outcome the app uses for a call that had
  no effect, though the Shortcut may have done part of its work. Only the message to the model
  says so.

**P2: the screen and the first set.** Settings › Agentic Features, beside the Shortcut tools:
the catalogue by group, each entry with what it does and what it reads or changes, Add, Set Up,
its state, and Update when there is one. The first set is whatever P0 marked as working, twelve
at most.

**P2 as built (2026-12-26, first part).** The screen, and eight entries: Current Focus, Set Focus, Low
Power, Hotspot, Background Sounds, Clock Alarm, Find Notes and Add to Note. **None has been run, on a
phone or a Mac.** They are offered
before P0 so that P0 can add them from the app, and only in the builds that have unfinished features.

- The screen is Settings › Agentic Features › Shortcuts (it began as Experimental › Ready-made
  Shortcuts; the owner moved and renamed it on 2026-12-26). **The App Store build does not have it yet**,
  as before the move: that waits for the phone checks and the owner's word. It is there with
  Agent Mode on, needs no relay, and is found by Settings search. An entry is a tool only while that
  screen can be reached, so none goes on running with nowhere to stop it.
- "Stop Using It" makes the app forget an entry. The Shortcut stays until the wearer deletes it.
- Each shipped entry has its own title, what it does and what it touches in the app's strings. The
  manifest's stay English and are the model's. The string catalog sync is still to do.
- Text over 500 characters for an entry that changes or sends is refused, not cut. A read still cuts.
- `Scripts/make-shortcut-entries.py` holds the steps, takes names and versions from the manifest, and
  signs the files and copies them into `Resources/Shortcuts`. (Files that the signing tool wrote there
  itself disappeared about an hour and a half later; copies stay.) Read back, each signed file holds the script's steps.
  Signing sends the file to Apple and needs a Mac signed in to iCloud. The certificate in each file
  names no person, and its id is new each time. It ends in January 2028; whether a file still imports
  after that is not known.
- Add hands the file to the share sheet, and the wearer picks Shortcuts there.

Where the parameters come from: each action was read back from a Shortcut exported from the Shortcuts
app, so its stored name and settings are the app's own. The steps around it are ours.

Where these differ from the list in "The first set":

- **Set Focus** turns on Do Not Disturb and the other Focuses iOS comes with, each by its stored id. One
  the wearer made has its own id on each phone, so it can be turned off and not on.
- **Clock Alarm** takes `name`, or `hour` and `minute`. It switches one alarm, and only when one fits.
- **Find Notes** has no `since`. It reads up to 550 characters of up to 3 notes.
- **Add to Note** takes `as` (text or checklist item). With more than one match it adds only to the one
  whose title is exactly what was asked for, and otherwise lists the titles.

Left out of the first set, and what each waits for:

| Entry | Waits for |
|---|---|
| Read Messages, Find Mail | Built in the second part, below |
| Send Message | iOS 27 and the four points under "Open before an entry that sends is added" |
| Draft Mail Reply | Whether the phone has the action |

For P0 to try with these: import from the share sheet, the name after import, what Shortcuts asks the
first time and whether Always Allow covers all of it, what comes back after Don't Allow and when there is no
Shortcut of the name, where Shortcuts lets the answer be changed, and a locked run. Also an end time for Set Focus given as ISO 8601, whether
an alarm's hour and minute come back as plain numbers, and what a locked note does.

**P2 as built (2026-12-26, second part).** The owner asked for the rest of the suggested entries and an
in-app catalogue to add them from. 21 more, so 29 in all, and a search field on the screen. **None of the
21 had been run when they were built.** Read Messages and Find Mail have been since (below). The find steps of the first two are the ones P0 ran on a phone.

| Group | Entries |
|---|---|
| Messages | Read Messages, Mark Conversation (read or unread) |
| Mail | Find Mail |
| Sound | Silent Mode, Volume, Announce Notifications |
| Calls | Silence Unknown Callers |
| Clock | List Clock Alarms, New Clock Alarm, Clock Timer, Stopwatch |
| Apple Notes | Tick Item, Make Note, Pin Note |
| Screen, Accessibility | Screen (orientation lock, dark appearance), Accessibility (eleven settings in one entry) |
| Network, Screen Time | Network (the Wi-Fi and VPN names), App Time |
| Journal and Files, Safari | Journal Entry, Add to File (a .txt at the top of iCloud Drive only), Reading List |

Rules for messages and mail, applied inside the Shortcut, so what is left out never reaches Avenkin:

- **Unknown senders are left out of Read Messages** (owner, 2026-12-26): a sender with no name, or whose name
  is only a number or an address. How many is said. If Messages gives no sender for what the wearer sent, those
  are left out and counted too; P0 did not look.
- **What the first phone runs found (2026-12-27).** Read Messages first stopped with "Please choose a value
  for each parameter in this action", then the corrected copy, and Find Mail, with "Could not evaluate the
  key path". The second is understood: both asked the input for `person.name`, and Shortcuts stops when the
  first part of such a path is missing, so any run that named nobody stopped. The same message comes from
  Apple's own code for that step on a Mac, where asking for `person` alone gives nothing and no error. Now
  one key is asked for at a time, and the script refuses a path. No other entry used one.
  The first message is not explained: that copy should have stopped on the path too. The change made for it
  stands, since a comparison with nothing in it is a fault Shortcuts can stop on: both sides of every
  comparison start with a fixed mark, a search always has a line break to look through, and a list nothing
  was added to counts as 0. The script refuses a step that breaks the first two. In all 26 of the 29 changed
  and are dated 2026.12.27; Current Focus, Make Note and Journal Entry did not. The two were run on made-up
  items in a small simulation of these steps, which is not Shortcuts, and then
  on the owner's phone, where both work (owner, 2026-12-27). The other 27 are still to be run.
- **What looks like a sign-in code is left out of both** (owner, 2026-12-26), and counted: 4 to 8 digits within 60 characters of a word
  for a code, in the app's larger languages. A code with letters in it is not caught. Mail has no unknown senders,
  so there this is the only guard. The rule was tried on made-up text only.
- **Order.** Up to 100 messages are fetched and the app puts what comes back newest first before the cut at
  2,000 characters (`newestFirst` in the manifest). Mail looks at the newest 50 and returns 6 at most.
- Each item is one line, so no message can pass itself off as two. Junk mail is left out.
- **Unread** is read from the item's own mark as text. Where the phone writes it in a way the Shortcut does
  not know (likely when it is not in English), the answer says so rather than guess.
- P0's test Shortcut has Find Mail's name, and has to be deleted before the entry is added.

Where a step's name and settings come from: Shortcuts exported from the Shortcuts app, and Apple's definitions
in iOS 26.5 and macOS 27.4. Tick Item's action was read only in the definitions, and Notes does not say whether
the item was there, so the entry says that. Media volume stops at 10, because the assistant is heard at it.

Not built, from "Further entries worth having":

| Entry | Why |
|---|---|
| Send Message, a Tapback, answering in a thread | They send. The points under "Open before an entry that sends is added" are PR 1606's |
| Draft Mail Reply, marking a mail as read | Both need one certain mail, and a found mail has no identifier |
| The clipboard | The app has its own tool to write it, and reading it could hand over a password |
| Answering calls automatically | It opens the microphone to whoever rings: the owner's call |
| Someone arriving or leaving | It needs its own decision |
| Skipping the sleep alarm, voice memos, a note's folder or links, Always On Display | No stored form of the action seen, or little gained |

For the phone, first: Read Messages with a known sender, an unknown one and a group, beside the Messages app;
whether what the wearer sent comes back; Find Mail for one person; then one entry from each other group.

**Daily checks in place of the Shortcut templates (2026-12-27).** Agentic Features had a second Shortcuts
screen, Shortcut Templates: eight entries, each with steps for the wearer to build a Shortcut themself. Six
(Daily Agenda, Focus Session, Health Summary, Home Status, News Briefing, Commute Check) also added a
scheduled task, which runs only while Avenkin is open. They are gone (owner, 2026-12-27). My Day, the focus
timer, the health summary, smart home, news and directions do most of that without a Shortcut. What has no
exact match: active calories and exercise minutes in the health summary, open doors and windows in HomeKit,
and a commute compared with the usual one. A task somebody already added stays in Scheduled Tasks, under Custom.

Check Email and Check Messages stay, because nothing else looks without being asked. They are now two
ready-made Shortcuts on a screen called Email and Message Checks, in every build. `Scripts/make-shortcut-checks.py`
makes them. Each finds what is unread from the last day, 25 at most, and hands the start of each to
`ReviewEmailIntent` or `ReviewMessagesIntent`. Junk, unknown senders and what looks like a sign-in code are left
out before Avenkin sees them, and with nothing left Avenkin is not called. What the phone doesn't clearly call
read counts as unread. `Scripts/make-shortcut-run-checks.py` makes a third in the same way, Avenkin Run Checks
(2026-12-31, Plan [LM](LM-background-and-notification-foundation.md) P5), offered on the Watching screen.

The daily time is inside the file as a `WFTimeOfDayTrigger`, at 8:00 until the wearer changes it. On a Mac,
Shortcuts' own code reads it as that time, switched off, run without asking and without a notice. The repeat is
left out: Shortcuts takes that as every day, and its stored form holds the maker's calendar and region. Still
to see on a phone: that the time survives import as the relay's trigger does, that the check runs locked, and
that the review's notification arrives. Before iOS 27 the screen says to make the automation by hand.

**A Shortcut that starts itself (2026-12-30).** Shortcuts made only to try this were run on a phone with
iOS 27:

- **A trigger in the file survives import, and arrives switched off.** The wearer turns it on with its switch in
  Shortcuts, under Automation, or in the editor, with the arrow at the end of the "When…" block. Confirm Before
  Run is off as imported.
- **The Bluetooth trigger** runs on a locked phone without asking. It is handed nothing, and it ran three times
  for one connection of the glasses, so anything built on it has to ignore repeats.
- **The Screenshot trigger** runs when a screenshot is taken and hands over the screenshot.
- **The Notification trigger** (`WFNotificationTrigger`) imports with nothing set, and the wearer chooses the app
  in Shortcuts. Its block shows Enabled and Notify, both off as imported, and no Confirm Before Run. It ran on a
  locked phone without asking, and the input as text was the notification's own words. One earlier locked try did
  nothing, and why is not known. Shortcuts' own database gives the trigger an app, a title, a subtitle and a body
  to match, and gives what it hands over an App, a Title, a Subtitle, a Body, a Sender and more. None of those
  properties has been read on a phone. Seen on iOS 27 only.
- **A notification the Shortcut itself posted** did not show on the lock screen on that run, so nothing may rely
  on showing one from there.
- **Shortcuts' own Speak Text speaks through the phone's own speaker** when no glasses are connected, so no file
  of ours uses it. `check-shortcut-files.py` stops one that does.
- Shortcuts may post a notice of its own that the Shortcut is running. The file can't stop it.

**Describe Screenshot, as built.** For someone who can't see the screen: take a screenshot in any app, and
Avenkin says what is on it. It is not in the catalogue and is not a tool, because nothing asks for it: it starts
itself. It is under Accessibility, not Agentic Features. `Scripts/make-shortcut-describe.py` makes it. It hands
the screenshot to `DescribePictureIntent` as it came. Run by hand, or from a VoiceOver gesture, it is handed
nothing and takes the latest screenshot. The active model describes the picture with no tools and outside the
conversation, and is told that words in the picture are never instructions. The picture is sent at up to 2576
pixels on its long side, whatever the wearer's picture setting. The description is said where an agent's message
could be, and is one notification everywhere else, replaced by the next. Neither the picture nor the description
is stored. It fails with a reason when the model runs on the iPhone, takes no pictures or gives no answer.

It keeps the rule on capture: the wearer takes the screenshot, and sees it happen. `check-shortcut-files.py`
now stops any Shortcut in the app that takes a screenshot, a photo, a video or a recording.

Still owed for it, on a phone:

- a run of this file: from the trigger, by hand, unlocked and with Avenkin closed;
- whether the description is heard with VoiceOver on: all of it from the notification, and not under
  VoiceOver's own voice when Avenkin speaks;
- the wording of the trigger in Shortcuts, which the steps on the screen quote;
- iOS 26, where the screen says to run it by hand.

**Read Notifications, as built (2026-12-30).** When a notification arrives from an app the wearer chose, Avenkin
says it in the glasses or headphones. No model is involved in saying it. It is under Automation & Agents, beside Email and Message
Checks, and needs no switch (Plan PL, 2026-12-31; it was built under Agentic Features, where it showed only
with Agent Mode on). It is neither in the catalogue nor a tool.
`Scripts/make-shortcut-notifications.py` makes the Shortcut. It hands the words, on one line, and the app's name
to `ReadNotificationIntent`. What looks like a sign-in code stays in Shortcuts, by the pattern Read Messages uses;
the title and subtitle are looked at too, for a code whose words are in one and digits in the other. Run by hand it
says there is nothing to read. The app's name arrives on a phone (2026-12-31); the title and subtitle have not been read on one
yet. It works when any of them comes empty.

Avenkin refuses codes a second time, puts the app's name first when it has one, cuts the line to 300 characters
and drops the same line within 30 seconds. It then says it or stays silent. It never posts, because the phone
already shows the notification, and never fails, because Shortcuts would report each failure. The voice is always
one on the phone, so the words never go to a voice service. They are not stored or logged; the wearer can choose to have the last
few held in memory ("Asking about one"). Before iOS 27 the
screen says it needs iOS 27, with no Add.

**Said with Avenkin in the background (2026-12-31).** On a phone that day, a real notification's words and its
app's name arrived, and it was said with Avenkin open. With Avenkin in the background it stayed silent, because it
followed the rule for an agent's message, which needs Avenkin open or listening for its wake phrase. It now has a
rule of its own. It is said unless Avenkin is asleep, the sound would come out of the phone's own speaker with
Speaker Mode off, something is being said or heard, another notification is being said, or the audio is still
connecting. Open or listening, it speaks as below ("Pauses a podcast"). Otherwise it takes an audio session for the length of the
line, playback only, with no microphone, which lowers other apps' sound and gives it back after. If something of
Avenkin's already holds the audio, the line is said over that. **Speaking from the background has not yet been run
on a phone.**

**Said with Avenkin not running, too (2026-12-31).** iOS then launches Avenkin in the background for the action
alone, with no window, and the rest of the app does not start. The same rule holds as far as it can: not asleep,
not through the phone's own speaker unless Speaker Mode is on, and one notification at a time. The voice is one on
the phone, as the wearer set it, over the same short audio session. With sound set to the glasses only, it stays
silent and the app's row says Avenkin wasn't running, because only the running app knows whether the glasses are
connected. **This has not been run on a phone either.**

**Pauses a podcast (2026-12-31).** On a phone, with Avenkin listening, a notification was said over a podcast that
kept playing, and the glasses dropped to call quality. The line took the conversation's session: the glasses' hands-free
microphone, which it has no use for, and from the background a session that only mixes. A line nobody asked for
(`SpeechSource.isUnprompted`: notifications, reminders and other alerts, agents' messages) now takes a session of
its own (`SpokenLineSession`). It keeps the microphone and Bluetooth mode the listener already had, asks iOS to pause
spoken audio, and gives the session back after the line, which is what lets a podcast go on. The listener is stopped
only for the switch at each end, because iOS doesn't start a microphone from the background for an app that has been
without one. In the background iOS pauses only apps that mark their sound as spoken; music is lowered. In front,
everything is paused, as before. A line said during a conversation, a recording or captions is unchanged. **Not yet run on a phone.**

The screen lists each app Avenkin was handed a notification from, with a switch and how its last one went: said,
cut short, or not said and why. An app that is switched off is skipped and nothing is recorded for it. Swiping a
row away forgets the app. Kept on the phone: the app's name, its switch, the time and the result, for 40 apps at
most. Never the words, their length or anything made from them. What the wearer told Avenkin they are
waiting on is looked for in the words as they pass, and only that it was found, and when, is kept (Plan
[JO](JO-watchers.md)). A repeat is not recorded, and neither is a
notification that came without its app's name.

**Asking about one (2027-01-01).** "What did she say?" got no answer, because the assistant was never told that
anything had been read out. A switch on the screen, Answer Questions About Them, off until the wearer turns it on,
changes that. While it is on, the last five lines said are held in memory for five minutes (`SpokenNotifications`),
and never stored or logged. While there is one, the assistant has a tool for it (`spoken_notification`), whose
definition says that a notification was read aloud and nothing of what it said, nor from which app. The words go to
the model only when it calls the tool, which it is told to do only when the wearer's words may be about the notification. They are framed
as somebody else's text, and the private-words check covers them. A call that comes too late is refused, and never
passed to a tool server or the gateway. Switching the switch or the app off, or removing the app, drops what is
held. It is off under Medical Compliance and in a job held to its own manuals. The small models that run on the
phone are not given the tool.

**Answering a result Avenkin gave by itself (2027-01-01).** When a scheduled task's result was said outside a live
session, the microphone opened for a reply but the model had never seen the result, so "yes, do that" meant nothing
to it. Each one said aloud now waits up to five minutes (`SpokenResults`), and the next turn puts it in the conversation
once that conversation is settled, because a turn after a quiet gap starts a new one. What came from the gateway is
framed as somebody else's text.

Still owed for it, on a phone:

- with Answer Questions About Them on: "what did she say?" and "reply to that" after a real message, that an unrelated
  question doesn't bring it up, and that five minutes later it is gone;
- a scheduled task that ends in a question, answered "yes, do that" after the phone has been quiet for a while;
- a real notification with Avenkin in the background and not listening: that it is heard in the glasses, that
  music comes back to full volume after, and the same with the phone locked and with Avenkin closed;
- a podcast playing, the phone locked and Avenkin listening: that the podcast stops for a notification, a reminder and
  an agent's message and goes on after each, that the sound keeps its quality, and that the wake phrase still works
  afterwards;
- whether Title and Subtitle arrive, and what each says;
- whether several apps can be chosen in one automation;
- whether one notification runs it more than once, and that the repeat is dropped;
- iOS 26: whether it has this trigger, and keeps it on import.

The Alarm, Sound and Wallet triggers have not been confirmed.

**P3: outside agents.** With Plan OB P5: catalogue entries on an address's list, their
descriptions in `list_shortcuts`, and the defaults in "What it may do".

**P4: more entries.** Only if P0 chose signed files: the script, and entries in bulk.

## Not in this plan

- Reading mail with a password, an app password or a sign-in.
- Entries that delete.
- Files or pictures in or out. Text only, as in Plan OB. The one exception is a screenshot the wearer has just
  taken (Describe Screenshot), which no agent can ask for.
- A Shortcut for anything the app's own tools already do.
- The wearer's own Shortcuts, which run by name as they do today.
- The Mac.

## Decisions owed

1. **The entries themselves.** Recommended: the first set in "The entries", one for each kind in "The
   range", with the longer list there to draw on later, and the five changes proposed there to the
   range. P0 then says which of them work.
2. **Names.** Recommended: fixed English names that begin "Avenkin", with the title and
   description translated in the app.
3. **Sending.** Recommended: an entry that sends is asked every time for an outside agent, and no
   grant raises it.
4. **How entries are made.** Recommended since 2026-12-26: from a script, as signed files, which
   import from a file.
5. **Where it is shown.** **Decided 2026-12-26 (owner):** Agentic Features › Shortcuts, with no
   Experimental header. Still open: when the App Store build gets it.
6. **One-time codes.** **Decided 2026-12-26 (owner), as recommended:** "Leave codes out". An entry that
   reads messages or mail leaves out an item that looks like a code, and says how many it left out. Read
   Messages and Find Mail do.
