# Plan PY — People You Mention (a name in the conversation points at the contact, and you can add one by voice)

**Status:** 📝 Drafted 2027-01-01. Nothing built. Nine decisions are open.
**Track:** Everyday use.
**Builds on:** `ShortcutPersonResolver` ([Plan OW](OW-a-catalogue-of-shortcuts.md)), which already decides
who a spoken name means; `PreparingTool`, which settles a call before anyone is asked about it; and
`KnownContactNames` (PR 1765, open), a check on the phone that never asks for access.
**Shares with:** [Plan FH](FH-handle-this-visual-actions.md) P2 and
[Plan DU](DU-eyes-free-capture-confirmation.md) P3, which add a contact from a business card or a badge.
Neither is built. This plan builds the one contact writer all three use.

---

## Trigger

The owner asked two things on 2027-01-01. When someone is named in a conversation, can the name point
at their contact, and can that contact then be available to the agent for that conversation? And can a
contact be added by voice? Today the app can only look one up.

## Outcome

- "I'm meeting Sarah on Friday." → **Sarah** is underlined. Tapping it opens her contact card.
- "Text her that I'm running late." → a message to the same Sarah, without asking who.
- You have two Sarahs. Nothing is underlined. "Text Sarah" → "Sarah Lee or Sarah Ng?" → "Lee." From then
  on, in that conversation, Sarah is Sarah Lee.
- "Add a contact: Tom Hale, mobile…" → it reads the name and number back → "Yes." → "Added Tom Hale."
- "Undo that." → the new card is removed.
- No number or address goes to an AI company because a name came up.

## What exists today (read 2027-01-01, `main` at build 985)

| Piece | Today |
|---|---|
| Looking someone up | `lookup_contact` gives the model every phone number for up to five matches. It gives an email only when there is no number, and never a postal address, though the prompt tells the model to get one from it. |
| Calling and texting by name | `phone_call` and `send_message` find the number themselves. Their answer tells the model the number. When several people match, it lists them all with their numbers. |
| Two people with the same name | Those two tools treat them as one person when they have three numbers or fewer between them, and pick one. |
| WhatsApp by name | `send_via` takes the first match, whoever it is. For email it does no lookup: a name goes into the address as it is. |
| Deciding who is meant | `ShortcutPersonResolver` does this carefully (same card, same name, shared number, ask which), but only for ready-made Shortcuts. |
| Access to Contacts | Asked for only by `lookup_contact` and its switch in Settings. Without it, "Text Sarah" answers "No contact found". |
| Sharing only some contacts | iOS offers this. Calling and texting treat it as no access at all. |
| Always allow | A yes for "messages to Sarah" is kept under the word "Sarah", not the person. |
| Names in the text | Plain text, in the bubbles, the live cards and the full-text sheet. |
| People notes | `social_context` keeps facts you told it, by name. It has no link to Contacts. |
| Adding or changing a contact | Not possible. |

iOS asks you to tap Call, and you send each message yourself, so a wrong pick can be seen before it
goes. It is still wrong, and P1 fixes it.

## Design

### Who a name means (`ContactNameIndex`, `ContactMentionFinder`, pure)

The phone keeps a list of contact names in memory: given name, family name, nickname, business. It is
read once, read again when Contacts changes, and never written down. `KnownContactNames` then asks this
list instead of making its own lookups.

| What was said | Result |
|---|---|
| A full name, one contact | That person |
| A first name or nickname that only one contact has | That person, if it is clearly a name (below) |
| A first name that several contacts have | Unclear. No link, and nobody is guessed |
| A first name, after one of them was named in full | The one already named |
| A first name, after two of them were named in full | Unclear again |
| Two cards with one name that share a number or email | One person |
| Two cards with one name and nothing shared | Unclear, even with the full name |
| A name inside a longer word, or in code | Nothing |

- **Clearly a name.** Will, May and Grace are also ordinary words, and people save contacts called
  Plumber or Taxi. So a single word counts only when it has a capital letter the sentence didn't need.
  At the start of a sentence, or for a name on a short list of ordinary words, Apple's on-phone name
  tagger has to agree too.
- **The tagger can't decide alone.** Tried on a Mac on 2027-01-01, it names people in five of the 23
  languages tried (English, French, Spanish, Portuguese and Russian). In English it found Sarah and
  missed Mark, Will and Rose.
- **Some languages link full names only:** those without capitals, such as Arabic, Hebrew and Japanese,
  and German, where every noun has one.
- Mum, Dad and the like count in lower case, from a short list for each language, when a contact has
  that name or nickname. Relationships on your own card are not read.
- Capitals and accents don't matter when a word is compared with a contact. Endings that change with grammar are not worked out, so some mentions
  in Polish or Russian will have no link. A missing link costs little. A wrong one costs more.
- A business with no person's name on its card is matched by its whole name only.

### Whose words count

**Only your own words bring a person into the conversation**, or a tool you used to reach them. A name in
a web page, an email, a sign, a caption of someone else's speech or a message from another agent does not.
Without that rule, a stranger in the news with your friend's name would become your friend, and text
from outside could choose who "Sarah" is.

Replies then link only the people already in the conversation.

### How long it lasts (`ConversationPeople`, in memory)

- It holds which person each name means, for one conversation. A new conversation, a new topic or a
  different thread starts empty. It is cleared where the tools remembered for a conversation already are.
- **Nothing is stored.** Opening an old thread works the names out again from your messages in it. If
  someone was deleted from Contacts, the name is plain text again.
- Live sessions and private conversations work the same way, and keep nothing afterwards, as now.

### What the agent is given

One short line for each person, and only for people you named:

> Sarah: in the wearer's contacts (person 1). Has a mobile, an email and an address.

- **The name as you said it**, not the surname on the card. The model learns nothing you didn't say,
  except that the contact exists and what kinds of detail it has.
- **A pointer that means nothing outside this conversation.** It is not the contact's real identifier.
  The tools take the pointer or the name, and the phone finds the number.
- An unclear name gets a line too: "Sarah: several contacts match. Ask which only if it matters."
- At most eight people, the latest first. The same untrusted-data wrapper the people notes use.
- **Nothing is added for Apple's model or a downloaded one.** They have no room
  ([Plan PO](PO-room-for-more-tools.md)), and the tools resolve the name on the phone anyway.
- In a live session, the line follows the turn that named the person, the way job changes are sent now.
  The model has already heard the audio by then, so its first reply may not know.
- It is never sent on to a gateway, a tool server or a paired computer.

### The tools

Calling, messaging, WhatsApp, email and `lookup_contact` all ask one resolver, in this order: the
pointer, this conversation's people, then all contacts. The pointer is read before the check for a
phone number, because "person 12" could otherwise pass for one.

- Who is meant is settled **before** you are asked to approve, so the question says "Text Sarah Lee, mobile".
- Answers to the model name the person and the kind of number, not the number.
- "Which one?" tells two people of the same name apart by business, or by the last two digits.
- `lookup_contact` is told what is wanted (number, email, address) and returns only that. Asking "What's
  Sarah's number?" still sends the number to the model, because the model says it.
- Once the person is settled, "always allow" is kept and checked under the contact's full name. An older
  yes for "Sarah" still works while only one contact fits, and asks otherwise.

### How it looks

- The name is underlined in the app's accent colour, in your messages and in replies. No icon, no
  preview. The underline is there so colour is not the only sign.
- **Tapping opens the contact card** in a sheet: iOS's own, with Call, Message, Mail and Edit.
  One extra button, **Not this person**, removes the link and the pointer for the rest of the
  conversation, and offers the other matches if there are any.
- A bubble is read by VoiceOver as one item, so each person is an action on it: "Open Sarah Lee".
- The live cards open the full text when tapped, so their links are in that full text, not on the card.
- Copy, share, edit and reports keep the plain words. Messages from agents, and code, have no links.
- A model can write links of its own. A link dressed up as one of ours is removed: only links this view
  made open a contact.
- Nothing on the lens, the watch or CarPlay.

### Asking for Contacts access

- Never to underline a name. Without access, names are plain text and nothing mentions it.
- Asked when you call, message, email or look up someone by name, or add a contact. Say yes and the same
  request carries on.
- iOS can't show its question while the phone is locked. The app then says: "Open Avenkin and allow
  Contacts, then ask me again."
- If you said no before, it says so and where to change it, instead of "No contact found".
- **If you share only some contacts,** those work in full. For anyone else it says you have shared only
  some, and on screen offers iOS's button to share that one.
- The reason iOS shows for Contacts is rewritten to cover links and adding.

### Adding a contact by voice (`NewContactDraft`, pure, then `ContactWriter`)

1. **Collect.** A name and at least one number or email. Business and postal address are optional. If one
   is missing it asks for that one only.
2. **Check for the same person.** The same number or email: "That's already Tom Hale's number." The same
   name: "You already have a Tom Hale. Add the number to that card, or make a new one?"
3. **Read back.** The number in groups, an email spelled out. "Tom Hale, mobile, … Add it?" The same
   draft is on screen, where each field can be corrected.
4. **A yes each time.** There is no "always allow". A correction reads it back again.
5. **Save** to the account your iPhone uses for new contacts, then "Added Tom Hale." He is now one of
   this conversation's people.
6. **Undo that** removes the card, only if nothing else has changed it.

- It can't be started by a schedule, an agent, a tool server or a skill, or from a web page or a message
  the model read. You have to have asked for it.
- The model fills in the draft, so it has seen what you dictated. Nothing more is sent when it is saved.
- Notes on a contact need special approval from Apple, so they are left out.

### Changing a contact (P4)

"Add Tom's work email" and "Tom has a new mobile". It reads out the card, what is there now and
what will replace it, and waits for a yes. Undo puts the old value back. It never
deletes a contact, clears a field or merges two cards. An account that can't be changed says so.

### Medical Compliance and companies

| | Links on screen | Line for the agent | Adding and changing |
|---|---|---|---|
| Medical Compliance | Yes, nothing leaves the phone | No | No: a patient in Contacts can sync to other devices and apps |
| Company phone | Yes | Yes | Yes, unless the company closes the tool |
| Company closed `lookup_contact` | No | No | No |
| A job that may only use its own manuals | Yes | Yes | No |

- No new switch. Turning off **Contacts** under Works with your iPhone turns all of this off.
- A job's customer isn't a contact, and is not added to one.

## Phases

- **P0, rules, no screens.** The index, the finder, `ConversationPeople`, the line for the agent, the
  link maker, the new-contact draft with its read-back and duplicate check. Contacts sits behind a seam, so
  tests use made-up cards. Starts by checking, on real dictation in several languages, that names arrive
  with capitals, since the single-name rule rests on it.
- **P1, the agent and the tools.** One resolver for the five tools, approvals that name the person,
  numbers kept out of answers, access asked when needed, sharing only some contacts, the line for the
  agent in Direct and then Live. This fixes the wrong picks above and is worth having on its own.
- **P2, the text.** Links in bubbles, private conversations and the full-text sheet; the card; Not this person.
- **P3, adding a contact,** with undo. `ContactWriter` is written for FH and DU to use too.
- **P4, changing a contact.** Only after P3 has been used.

Each is its own pull request. New words go to the string catalog in a change of their own.

## Tests

- Every row of the matching table; Will, May, Mark and Grace as ordinary words; a contact called Plumber.
- A name that appears only in a web result, a caption or an agent's message adds nobody.
- A new topic, another thread, a model change and the end of a live session each empty it. Nothing is
  written to disk.
- The agent's line never holds a number, an address, a surname you didn't say or a real contact identifier.
- No tool answer holds a phone number, except `lookup_contact` when a number was asked for.
- Two people with one name are never picked between, in any of the five tools.
- "Person 12" is never dialled as a number.
- A yes kept for "Sarah" does not cover a second Sarah added later.
- Access: not asked, refused, some contacts, all contacts; each with the phone locked and unlocked.
- A link written by a model with our address does not open a contact.
- Drafts: a missing field, a correction, the same number, the same name, no answer, a no, two yeses. One
  yes saves once.
- Undo leaves a card that has been changed since.
- Medical Compliance and each company row in the table.
- Apple's and the downloaded models' prompts are the same as before.

**On a phone:** a real address book with over a thousand contacts (time to read it, and whether scrolling
stays smooth); how often a link is wrong or missing in a day's use; VoiceOver; the largest text; a
right-to-left language; sharing only some contacts; adding to iCloud, Google and a work account.

## Decisions for the owner

1. **A first name on its own.** Link it when only one contact has it and it is clearly a name
   (recommended), or link full names only.
2. **What the agent is told.** The name as you said it, a pointer, and which kinds of detail exist
   (recommended). Or the full name from the card. Or nothing, leaving it all to the tools.
3. **Numbers in answers.** Keep them from the model unless you ask for one (recommended). Today every call
   and text sends the number.
4. **Tapping a name.** iOS's own contact card (recommended), or a smaller one of ours.
5. **Keeping the choice.** For that conversation only (recommended), or remember which Sarah for next time.
   The second means storing it.
6. **A switch.** None of its own (recommended), or one to turn off the underlines.
7. **Adding in Medical Compliance.** Off (recommended), or allowed with the same read-back.
8. **Adding on a company phone.** Allowed unless the company closes it (recommended), or closed unless the
   company opens it. Work contacts would go into the phone's own address book.
9. **When.** P1 can go first, since it fixes people being picked wrongly today (recommended), with the
   rest after the App Store launch.

## Out of scope

- Recognising anyone by face or voice. Meta's rules forbid it, and the app removed it.
- Guessing between names that sound alike, such as Shaun and Sean.
- Relationships ("my sister") from your own card, groups, birthdays, photos and notes on contacts.
- Joining the people notes to Contacts.
- Linking customers, experts or suppliers held by Field Assist.
- Deleting or merging contacts.
