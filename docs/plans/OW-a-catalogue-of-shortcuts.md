# Plan OW — A Catalogue of Shortcuts (what the phone can do that the app cannot, ready to add)

**Status:** 🚧 P0 is started (2026-12-26): the first two kinds were run on the owner's phone,
and both work. **Reading messages and finding mail both work, unlocked and locked, and the words
arrive both ways.** Finding mail also ran from Avenkin, and the assistant read the answer. The order of
"The range" stands. A Shortcut written by a script and signed on a Mac imports and runs. See "P0 as
run". P1's core is built (2026-12-25, PR 1587) and covered by unit tests only:
it has run no real Shortcut. The bundled manifest is empty, so no entry is offered and the
assistant can do nothing new. Built: the manifest and its reader, the five states, the test answer,
each entry's effect mapped onto the app's tool classes, a tool for each ready entry, resolving a
person before a run, the choice between a relay and opening Shortcuts (the relay is a stand-in that
is never set up), and the framing and limits on what comes back. A failed run now passes on the
reason Shortcuts gives, and a run that failed, was cancelled or never answered is no longer recorded
as completed, for `run_shortcut` and custom Shortcut tools too. Not done: the rest of P0's phone checks. Not built: any
entry, the screen (P2), the relay itself (Plan OB P5) and outside agents (P3). "P1 as built" lists
the choices made and what is open before an entry that sends is added. The range of entries is set
out (see "The range"); the exact entries are still to be chosen.
**Track:** Agentic features, every build that has the `run_shortcut` tool. Shown under an
Experimental header until the phone checks pass.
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
- **A test answer.** Given the fixed test input it returns its name and version and does nothing
  else. This is how the app learns it is installed, and which version, without side effects.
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

This plan does not name the entries. Choosing them, from the actions that exist and from
whatever else is worth having, is its own piece of work (see "Decisions owed"). What is fixed
here is the range: the kinds of entry the catalogue carries, the order they are tried in, and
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

### Three states, and no guessing

The app cannot list the wearer's Shortcuts. So an entry is **not added**, **added and not
checked**, **ready**, **update available** or **not found**, and the only evidence is the test
answer. Add opens the entry in Shortcuts. Check runs the test through `ShortcutRunner` while
Avenkin is in front, which works today and needs nothing from Plan OB. The first real run is made
there too, with the wearer present, because that is when Shortcuts asks its questions. Only a
ready entry becomes a tool. Shortcuts never deletes anything for us: an older copy is the
wearer's to remove, and the screen says so.

### Who can use an entry

- **The assistant.** Each ready entry is registered as its own tool, with the manifest's
  description, so it reaches the prompt and the tool schemas the way every tool does.
  - **By the relay, whenever the wearer has set it up** (added 2026-12-25). An app may start a
    Shortcut only by opening the Shortcuts app, so a run through `ShortcutRunner` puts
    Shortcuts in front and comes back, in the middle of a conversation. Plan OB P5's relay
    Shortcut is started by the wearer's own automation, so nothing comes to the front, and it
    runs with the app closed or the phone locked. Once the relay is set up and has answered
    its test, every run the assistant makes goes through it, Avenkin in front or not, and so
    do the wearer's own Shortcuts run by name through `run_shortcut`.
  - **By `ShortcutRunner` otherwise.** With no relay, or when the relay gives no answer in
    time, the run falls back to opening Shortcuts, which works only while Avenkin is in
    front. The app says once that setting up the relay stops the switching, and where.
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

Either way an update is a new version in the manifest. The test answer reports the installed
version, the screen offers the new one, and the old one keeps working until the wearer swaps it.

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
the relay that ends the switching is not built (Plan OB P5).

*A rule this needs.* The find covers Unknown Senders, which is where one-time codes from banks and
sign-ins arrive. An entry that reads messages, or mail, could hand one to the model. See "Decisions
owed".

*Not run:* messages from `run_shortcut`; the test answer read back by the
app; every other kind.

**P1: the core (headless).** The manifest and its reader, the entry states and what moves an
entry between them, the test answer and version comparison, the effect class of each entry and
its mapping onto the existing authorisation policy, tool registration from ready entries only,
choosing the relay or the app switch for a run and falling back when the relay is silent,
the input schema built from the manifest, resolving a person before a run, the reason for a
failed run, and the framing and length limit of what comes back. Tests for each, and a guard that every
manifest entry has a description, an effect and a version.

**P1 as built (2026-12-25, PR 1587).** The code is in `Services/ShortcutEntries/`. Choices made in
the build, for the owner to confirm:

- A tool is named `shortcut_` and the entry's id. The Shortcut is handed one JSON object as text.
  The test input is `avenkin-test`, and the test answer is the Shortcut's fixed name followed by
  its version number.
- Only a ready entry is a tool. One with an update available is not offered until the wearer has
  updated and checked it, because the tool's inputs are the new version's. "Three states" says
  both that only a ready entry becomes a tool and that an older copy keeps working; the first was
  taken.
- Limits: 2,000 characters of output, 300 of a failure reason, 500 for one text input and 2,000
  bytes for the whole input. A text input over 500 characters is cut without a note.
- Entries are offered only while `run_shortcut` is switched on. An entry that sends is withheld in
  Medical Compliance, as `send_message` is.
- A relay that took a run and never answered: a read is run again by opening Shortcuts, and
  anything else is recorded as unknown and not repeated.
- "Clearly the more recent" is seven days.
- Titles and descriptions are English in the manifest. Moving them to the string catalog is P2's.
- Which entries were added, and the version each last answered with, are kept in the app's
  preferences.

Open before an entry that sends is added:

- The approval shows the name as it was said. The person is resolved after the yes.
- Contacts with the same full name count as one person, so a send would be handed both people's
  numbers and addresses. The contact lookup cannot tell two contacts from one with two numbers.
- A name Contacts does not hold, or any name when Contacts is not allowed, goes to the entry as it
  was said.
- Quiet hours and the hold while the wearer is away are keyed on tool names and do not know an
  entry. A send by an entry is still asked every time.

Not built in P1:

- The once-only line saying the relay stops the switching, and the organisation profile's switch.
- A source for when the wearer last wrote to someone, and a read of the wearer's own card for
  relationships. Both have a seam and no source, so the most-recent rule and "my mum" do nothing
  yet.
- A link from an entry that reads private text to `PrivateSpanCheck`, which has no source for
  messages.
- An Activity title for an entry's run that failed. It reads as the generic tool line.

Where the code differed from this plan:

- A failed call's text is framed as untrusted on only some provider paths, so the reason for a
  failed run is framed where it is made.
- The Activity trail uses a tool's own title only for a completed call. A run that failed, was
  cancelled or never answered now reads "Tried to run a Shortcut".
- A run that failed or was cancelled is recorded with the outcome the app uses for a call that had
  no effect, though the Shortcut may have done part of its work. Only the message to the model
  says so.

**P2: the screen and the first set.** Settings › Agentic Features, beside the Shortcut tools:
the catalogue by group, each entry with what it does and what it reads or changes, Add, Check,
its state, and Update when there is one. The first set is whatever P0 marked as working, twelve
at most.

**P3: outside agents.** With Plan OB P5: catalogue entries on an address's list, their
descriptions in `list_shortcuts`, and the defaults in "What it may do".

**P4: more entries.** Only if P0 chose signed files: the script, and entries in bulk.

## Not in this plan

- Reading mail with a password, an app password or a sign-in.
- Entries that delete.
- Files or pictures in or out. Text only, as in Plan OB.
- A Shortcut for anything the app's own tools already do.
- The wearer's own Shortcuts, which run by name as they do today.
- The Mac.

## Decisions owed

1. **The entries themselves.** The range and what is never carried are in "The range". Which
   exact entries fill it, and which further ones are wanted, is to be worked out separately, and
   P0 then says which of them work.
2. **Names.** Recommended: fixed English names that begin "Avenkin", with the title and
   description translated in the app.
3. **Sending.** Recommended: an entry that sends is asked every time for an outside agent, and no
   grant raises it.
4. **How entries are made.** Recommended since 2026-12-26: from a script, as signed files, which
   import from a file.
5. **Where it is shown.** Recommended: with the Shortcut tools under Agentic Features, under an
   Experimental header until P0 has passed for the entries shown.
6. **One-time codes.** Recommended: an entry that reads messages or mail leaves out an item that looks
   like a code, and says that it did.
