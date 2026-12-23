# Plan OG — Sharing a Tour (a family sends one by file and can send it again; a guide issues a signed one to a group)

**Status:** 🚧 **P1 built 2026-12-19** (§ P1 · As built); its phone check from Messages, Mail, WhatsApp,
Files and AirDrop is owed. **P2 built 2026-12-20** (§ P2 · As built); its two-phone check is owed. P3 not started. Drafted the same day. **All ten decisions answered by the owner
2026-12-19** (§ Owner decisions): nothing is hosted and nothing is charged while the app is TestFlight
only; the rest as recommended. Order: P1, then P2, then P3 when a real guide is ready to try it. P4
(one QR code, hosted) is deferred until the owner asks for it.
**Track:** consumer, free. Phone first; nothing here needs glasses.
**Comes from:** the owner, 2026-12-19: can a tour be shared, so its information is available to
everyone, by a family or by something like a tour guide?
**Absorbs:** "Plan NW", the letter held for how signed tours are issued and delivered. It was never
written; its scope is P3 and P4 here.
**Related:** Plan [NV](NV-tours-with-a-document-per-stop.md) (tours, and the lock for signed ones),
Plan [AN](projects-scoped-contexts.md) (projects and their export), Plan
[NZ](NZ-bring-what-your-old-assistant-knows.md) (tours made from an old conversation), Plan
[NS](NS-supplier-stock-from-a-shared-sheet.md) §8 (a signed card behind a printed QR code, already
built), Plan [JS](JS-licence-sales-and-device-seats.md) (the licence service), Plan
[OB](OB-your-own-agent-address.md) (proving a subscription to a server), and the
[security and privacy review](../security-privacy-review-2026-12.md) §7.

---

## The short answer

- **A family** can share a tour today, as a one-off copy. P1 makes it a tap in Messages. P2 makes a
  tour sent again update the copy already there.
- **A guide** can do the same from P1: make a tour, send the file to the group's chat or with the
  booking email. It is an ordinary, unlocked tour. Anyone who gets it can change it and send it on.
  For many guides that is enough, and it needs no key, no account, no payment and no server.
- **A guide who wants the tour to stay theirs** (named as theirs, read-only, with an end date) needs
  P3, still sent as a file, with no server and no payment.
- **One QR code for a whole group** needs somewhere to host the tour. That is P4, deferred by the owner
  2026-12-19.

## What happens today (read in the code, 2026-12-19, main 9c787beed)

**Sending.** "Send this tour" writes `<name>.ogproject.json`: a `ProjectBundle` holding the whole
`Persona` and the text of every document in the project.

| In the file today | Should it travel? |
|---|---|
| Tour name, stops (title, date, place), which document belongs to which stop, `plannedOn` | Yes |
| Every document's name and text, including documents in no stop | Yes, after the sender has seen the list and can leave any out. Trip documents hold booking references and passport details |
| Flights, stays and tickets (Plan [OK](OK-trip-dates-bookings-and-tour-memory.md) P5) | Each on its own switch. A reference only when its own switch is turned on; a seat, gate or calendar event never |
| `currentStopId`, `handMovedOn` | No. Where the sender is in the trip is the sender's |
| `modelId`, the sender's id for a saved model (an id only, never a key) | No |
| `presetId`, the id of the sender's prompt preset | No. The receiver gets the Travel Guide preset |
| `soulOverride`, the persona's own instructions | No |
| `wakePhrase` and its alternatives, `enabled`, `allowedTools`, `ownedTaskIds`, `chattinessRaw`, `isBuiltIn`, the persona id | No. The receiving phone makes its own |
| Not in the file: conversations, memories, API keys, the original PDFs and their pictures | Correct; say so on the send screen, because a map or photo in a PDF does not arrive |

**Receiving.** Personas › Import project… › choose the file. There is no review: the import runs at
once, under a new id, so the same file twice makes two tours. Reading the path turned up these
problems, all of which P1 fixes:

1. **Tapping the file does not import it.** It ends in `.json`, and the only thing the app registers
   JSON for is a team-learning bundle (`LearningBundleIntake.isCandidateFile`). A tour tapped in
   Messages goes there and is refused.
2. **The sender's model id changes the receiver's model.** Using an imported tour calls
   `applyPersonaRouting`, which stores the sender's `modelId` as the active one. If the receiver has
   no model with that id, `Config.activeModelId` falls back to the **first saved model**, whichever
   that is. If the sender used Apple Intelligence the id is the same on every phone, so the receiver
   is moved to it even if they chose a cloud model. Nothing is said in either case.
3. **A custom preset arrives as a dangling id.** Only the id travels, so the receiver's active preset
   becomes one that doesn't exist and answers use the default prompt.
4. **The stranger's wake phrase is live at once.** The persona arrives enabled, with whatever phrases
   the file says.
5. **A tour's name and stop titles go into the system prompt as they are** (`TourScope.promptLine`),
   and the `tour` tool's replies are not in `PromptInjectionPolicy.untrustedOutputTools`. Document
   passages are: `document_knowledge` is framed as data. `soulOverride` is not read by the prompt
   builders today, but it is stored and the agent-document tool can read it out.
6. **The count can be wrong.** "Imported with 5 documents" counts the file, not what was saved; a
   document that failed to ingest is dropped from its stop without a word.
7. **No size limit** before the file is read.

**A receiver with no AI set up.** Every phone lists Apple Intelligence as a saved model, but not every
phone can run it. The tour, its stops and its documents can be read and stepped through without any
AI. Only asking questions needs one. Nothing on the tour's screen says this today.

**Signed tours.** The lock, the term and the check exist (NV, *Locked tours*).
`SignedTourVerification.productionKeys` is empty and `ProjectExporter.importSigned` has no caller. No
signed tour has ever been issued, so the signed format can still change freely. Four things in it
have to change before one is:

1. **The issuer names itself.** `issuer` is a string in the payload. Nothing ties it to the key.
2. **One issuer could replace another's tour.** The replace rule matches `tourId` alone. It must match
   the issuer as well.
3. **The term can be restarted.** It counts from arrival and lives with the tour. Remove the tour, open
   the same file again, and the term begins again. Restoring an older backup may do the same (review §7
   item 2, not tested).
4. **A re-issue removes the old copy before the new one is saved,** and gives it a new persona id, so
   a failed import loses the tour, and a good one resets the current stop and leaves the
   conversations behind under the old id.

**What the lock is.** It stops the app from editing or sending a signed tour. It does not hide the
contents: the file is readable text, can be forwarded from the chat it arrived in, and the screen can
be photographed. Guides must be told that in those words.

---

## P1 — A tour file that opens with a tap (both senders)

**The file.** A type of the app's own, `.avenkintour` (`com.openglasses.app.tour`, rank Owner),
declared as `.ogjob` and `.avenkinsetup` are. Plain JSON with its own small schema,
`avenkin.tour/1`, **not** a `ProjectBundle`:

- `tourId`, `revision` and `basedOn` (P2 uses them; they must be there from the first file sent)
- name, `plannedOn`
- stops: id, title, date, place, document ids
- documents: an id that stays the same on every phone, name, source type, text, digest
- since version 2 (Plan [OH](OH-languages-to-listen-for.md)): the language spoken, for the tour and for
  any stop with its own. A tour without one is still written as version 1, so an app from before
  version 2 opens it; one with a language is refused there as made by a newer version. The review
  names the language.

A persona cannot be in it because the schema has no field for one. Strict decoding: an unknown field
or a newer version is refused by name. Proposed limits, to be checked against real tours: 10 MB, 100
stops, 200 documents, titles of 80 characters (NZ's limit). Size is checked before the file is read.

**Sending.** "Send this tour" first shows what will go: the stops, every document with a switch to
leave it out, and one line: "Anyone you send this to can read it, change it and send it on. Pictures
in your PDFs don't travel, only their text." Then the share sheet.

**Opening.** A tap in Messages, Mail, WhatsApp or Files raises a review. Nothing is saved before the
button:

> **Rome, 5 stops** · 12–16 May · 7 documents
> "This file doesn't say who made it. Add it only if you know who sent it."
> Stops and documents, each readable here first
> **Add this tour** · Not now

- The receiving phone makes the persona itself with `Persona.makeTour`: Travel Guide preset, **the
  model this phone uses now**, its own wake phrase. If another persona already has that phrase, the
  tour gets none, and the review says so.
- The name and titles go through NZ's checks (`MemoryInstructionCheck`, one line, 80 characters). One
  that reads as an instruction is replaced by "Shared tour" or "Stop 3", and the review says so.
  Documents are kept as written and stay framed as data. `tour` joins the untrusted-output list.
- Adding never starts the tour. "Use it now" is a second tap.
- Documents are saved first and the persona last. If a document fails, the result says which, and
  offers to keep the rest or remove it all.
- **No AI that can answer on this phone:** "You can read this tour and move through its stops now. To
  ask questions about it, set up an AI first", with a button to that screen. The sender's AI is never
  named.
- The same `tourId` already here: P1 says "You already have this tour" and offers to open it or add a
  second copy. P2 replaces this.

**Managed and clinic phones** (decision 10). In Medical Compliance a tour can't be sent or received, and
the app says so. An organisation's profile gains a switch that turns receiving off; absent means
allowed.

**Files already sent.** An `.ogproject.json` opened by a tap is recognised by its contents before the
team-learning intake and goes to the same review, cut down to what the new schema carries. Import
under Personas keeps working and uses that review too, so there is one way in. A plain project (no
tour) still exports as `.ogproject.json`, but its import stops taking the sender's model id.

**Needs the same app.** Someone without Avenkin, or on Android, can't open the file.

**Tests:** round trip; nothing of the persona, model or current stop in the bytes; unknown field, newer
version and oversize refused; a hostile title replaced; a missing model id leaves the active model
alone; wake phrase clash; a failed document; old bundles through the new review; refused in
Medical Compliance and where the profile says so.
**Phone check:** open from Messages, Mail, WhatsApp, Files and AirDrop, in the phone-only build too.

### P1 · As built (2026-12-19)

- **Where it is.** `TourFile.swift` (the schema, `TourFileCodec`, the limits), `ReceivedTour.swift`
  (a file cut down to what this phone takes, and `TourSharingPolicy`), `TourSending.swift` (making the
  file), `TourFileService.swift` (opening and adding), `TourFileReviewSheet.swift` and
  `TourSendSheet.swift`.
- **Days travel as days.** A stop's date is "2026-05-12" in the file, not an instant, so a tour made in
  Auckland and opened in Rome keeps its days.
- **What each phone remembers** is `TourPlan.share`: the tour's id, its revision, a digest of what was
  last sent or received (`version`), the version that one was changed from, and which of its documents
  is which in the file. Sent again unchanged, a tour is the same revision; changed, it rises by one and
  `basedOn` names the version before. P2 reads this. The documents left out last time start left out
  the next time.
- **A second copy is a tour of its own**, with no tie to the file, so P2 can only ever update the
  first. So is a tour from an earlier version's file, which had no id to keep.
- **If the app is closed while a tour's documents are being saved**, they are removed at the next
  launch: no tour holds them.
- **An empty wake phrase is now allowed.** Personas shows "No wake phrase" and its editor offers None;
  the listener skips it.
- **Any persona naming a model this phone doesn't have leaves the model in use alone**
  (`Config.adoptPersonaModel`), at every place a persona is picked. Projects imported before this had
  their sender's model id, and picking one changed the phone to its first saved model.
- **A plain project opened by a tap** is sent to Import project in Settings › Assistant › Personas; it was refused
  as an unreadable team file before.
- **The organisation's switch** is `organizationAllowsReceivedTours`, absent meaning allowed. The portal
  has no control for it yet.

### P1 · After a look in the simulator (2026-12-20)

- **A tap in Files didn't open the app.** It showed the file's raw JSON. Files opens a file in an app
  only where the app can open it in place, so `LSSupportsOpeningDocumentsInPlace` is now on. It is one
  setting for every type the app opens: each reader already asks for access to the original, none
  writes to it, and none deletes it. The type no longer conforms to `public.json`, so a preview can't
  show the raw file either.
- **A shared file's copy stayed behind.** A share sheet copies into `tmp/<bundle id>-Inbox`, and every
  reader cleared only `Documents/Inbox`. `OpenedFileCopy` now knows both, and it is the only code that
  decides (tours, jobs, handovers, expert cards, van stock, team learnings, office setup, add-ons).
- **Documents from the tour's own screen.** It lists the documents but had no way to add one; only a
  stop's editor did. It now has both buttons, and then asks where the document belongs: the whole trip,
  or any of the stops. A document's own menu asks again later. Works on a received tour; a signed one
  stays read only.
- **Tour screens say "tour", not "project".** Import project in Personas keeps its name: it also takes
  projects that aren't tours.
- The send screen shows each stop's year.

## P2 — Sent again, it updates (family)

A tour gets its `tourId` the first time it is sent. `revision` rises when it is sent with changes.
Each phone remembers, for a shared tour, the list of stops and documents as it last received or sent
them (ids and digests, no second copy of the text). That is what lets it tell "they changed this"
from "I changed this".

**Always the receiver's own, never touched by an update:** the current stop and today's hand move, the
conversations (the persona id stays the same), the persona's settings, and documents they added
themselves, in any stop. If the current stop is gone from the update, the nearest remaining one
becomes current.

**What the review says when a tour arrives that is already here:**

| This phone's copy | What happens |
|---|---|
| Same contents | "You already have this tour." Nothing to do |
| Not edited here | Lists what changed ("2 stops changed, 1 document added"). **Update** · Add as a separate copy · Not now |
| Edited here | Merged item by item, shown before anything is saved. **Update and keep my changes** · Replace mine with this one · Add as a separate copy · Not now |
| Newer here than the file | "Yours is newer." Add as a separate copy · Not now |

**The merge,** per stop and per document: changed only by them, take theirs; changed only here, keep
mine; changed by both, keep mine and add theirs beside it, named "… (from the update)"; removed by
them and not edited here, remove it; removed here, leave it removed. Nothing anyone wrote is lost
without being listed first. If the file was not made from a version this phone knows, nothing is ever
removed: new items are added and the rest is kept.

So two people can plan together by taking turns: one sends, the other changes a stop and sends it
back. It is not live editing, and the screen should not suggest it.

**An unsigned file proves nothing about who sent it,** and anyone holding a tour knows its id. That is
why an update is always a review and never automatic, and why an unsigned file can never update a
signed tour.

**Saving is all or nothing:** new documents are ingested first, the plan switched, then the replaced
documents forgotten. A failure leaves the old tour as it was.

**Tests:** each row of the table; each merge case; a three-phone chain; own documents and current stop
kept; an interrupted update. **Phone check:** two phones, sent back and forth twice.

### P2 · As built (2026-12-20)

- `TourUpdate` works out the whole change, `TourVersion` is what a phone remembers of one sending (the
  stops, and a digest of each document), and `TourFileService.update` saves it. The table above is
  what the review does, with these differences.
- **Each phone remembers the last five versions, not one.** A reply made from an older one is compared
  with that one, so two people who answer at the same time are merged and not duplicated.
- **One thing changed by both is settled per thing.** If one person renames a stop and the other moves
  its day, both are taken. Only the same thing changed in two ways gives two stops.
- **A version this phone missed.** A later file made from a version that never arrived here is read
  against the last one that did: what nobody changed here is updated, and nothing is removed. An older
  or equally old file of unknown origin keeps both wherever the two differ.
- **The tour's name stays the receiver's,** as the rest of the persona does.
- **Replace mine with this one** asks first. Documents added here and never sent stay even then.
- A document's text is compared without its spacing, because saving a document rebuilds its line
  breaks. A day that came in a file stays that day after the phone has crossed a time zone.
- **The text a tour sends is rebuilt from the document's passages** (`DocumentTextRebuild`), by the rule
  that cut them: lines it repeats are all kept, and a long sentence is written once.
- **The language spoken** (Plan OH) is merged like the rest: a stop's is part of the stop, and the tour's
  own is taken when only they changed it, listed as "Language spoken". Changed on both phones, mine stays.
- **Interrupted updates** are taken back or finished at the next launch.
- **A tour shared before this was built** has no remembered version: the first update keeps both
  wherever the two differ, and removes nothing.

**A tour that was removed and comes back (owner, 2026-12-20).** Removing a tour deletes its documents
and leaves its conversations in History, but a re-import got a new id, so they never met again. The
phone now keeps two ids for a removed tour it had sent or received (the tour's and the project's, no
name or contents), gives a returning one its old id, and says in the review how many conversations go
back with it. Deleting a tour from Personas now asks first and says what stays. A tour that was never
sent or received has no file to come back from, and the question says so.

Not done: a signed tour issued again still gets a new id, so its conversations don't follow. P3 brings
it under this update.

## P3 — A guide's signed tour, sent as a file

What the walker gets is what NV built: the guide's name, read-only, can't be sent on from the app, an
optional end, and a re-issue that replaces it. This phase supplies what comes before.

### How a guide gets a key

| | How it works | New guide needs an app update? | Server? | Verdict |
|---|---|---|---|---|
| A. Compile each guide's key in | As `productionKeys` stands | **Yes, every time** | No | Reject |
| **B. We certify the guide** | One key of ours is in the app, once. With it we sign a small certificate: guide's id, name, public key, end date (about 90 days). The guide's phone makes its own key and signs tours. Every tour carries the certificate | No | No | **Chosen** (decision 4) |
| C. Trust on first scan | The walker accepts whatever key the first file carries | No | No | Reject: the name on it is unproven, which is the point of signing |
| D. We sign each tour | The guide uploads the tour and our server signs it | No | Yes, for every issue | Reject: we would hold every tour in the clear |
| E. The app fetches a list of guides | As A, with the list online | No | Yes, at every check | Reject: fails without signal, and it is something to host |

With B, checking a tour works offline: our key vouches for the certificate and the certificate for the
tour.

- **The guide's key** is made on the guide's phone and stays in its Keychain, on that device only. A
  lost phone means a new certificate for the same guide id, so re-issues still replace old tours.
- **The name shown is the certificate's,** never one the tour claims. We check it by hand before
  signing (decision 5).
- **Replacing** matches guide id and tour id together, with a higher revision, and runs through P2's
  all-or-nothing update, keeping the walker's current stop and conversations.
- **Our key** is a new one for this purpose, with its own signing domain. The profile key could do it
  with no new secret, as supplier cards do, but a leak of either should not give away the other.

**Ending a guide's right to issue.** Only the certificate's own end date does it. There is no withdrawn
list, because that would be one more thing to host (decision 8), and P3 must work without one. What
that means:

- **Certificates are short:** 90 days is proposed. Not renewing one is how we end a guide's right to
  issue, so 90 days is also the longest a guide we no longer vouch for can carry on. The price is a
  renewal by hand, per guide, four times a year. That is fine for a few guides and not for many.
- **The date is checked when a tour arrives.** After it, the guide's phone won't issue, and a tour not
  yet opened is refused ("Ask the guide for a new one"). The issue screen therefore says the last day
  the file can be opened, so a guide doesn't email a tour in March for a walk in July.
- **Tours already on phones are not affected** by the certificate ending. They run to their own end.
- **We can't take a tour back** from a phone. After a complaint, the guide can issue a corrected
  revision and send it again, or the tour runs out. So the issue screen proposes a term (30 days) and
  the guide has to choose "no end date" on purpose. Guides are told this in plain words.
- **If our own key leaked,** the only answer is an app update with a new key and new certificates.

*Later option, not now:* a small signed list of withdrawn guides and tours, published on the public site
and read by phones that hold a signed tour. It would end a certificate early and remove a tour after a
complaint. Leaving it out now closes nothing off: the certificate and the tour already carry the ids
such a list would name.

**The end date.** The term still counts from arrival. Two additions:
- The guide may also set a last day, the same for everyone.
- The phone remembers signed tours it has had (guide, tour, revision, first arrival), outside the tour
  and out of backups, so removing and reopening one does not restart it. Only a higher revision does.
  A phone that has been erased starts fresh; accept that.

### What a guide makes it with

The same tour screen as everyone else, on the phone. A guide with a certificate also sees **Issue this
tour**: name and key check, term, last day, then the share sheet. The guide keeps the editable original
and the phone raises the revision at each issue. No separate tool and no web editor until a guide asks
for one. Avenkin Office is not involved.

**Getting the certificate,** for the first few guides: the phone shows a request code, we run
`Scripts/make-tour-issuer.swift` as we do for licence codes, and the guide opens the certificate we
send back. No server.

### How a group receives it

As a file: one post in the group's WhatsApp or Messages thread, or an attachment to the booking email.
One message reaches everyone before the day, and the phone needs no signal on the walk except for the
AI.

**Tests:** chain good, expired, wrong key, wrong name, altered; another guide's tour with the same id;
a certificate that ends
before the tour is opened, and after; remove and reopen; P3 makes no network request; a failed re-issue keeps the old tour; a signed tour
is never exported. All with keys made in the test. **Phone check:** issue on one phone, open on two,
re-issue, expire.

## P4 — One QR code for the group: deferred

**Deferred by the owner, 2026-12-19:** no hosting for now, while the app is TestFlight only. Don't build
it, and reopen it only if the owner asks. The design below is kept for that day, including the question
of who pays, which returns with it. P1 to P3 depend on none of it.

For the walk-up case: twenty people at a meeting point who are in no chat together.

| Route | Cost to us | Cost to the guide | Verdict |
|---|---|---|---|
| File to a group chat or booking email (P3) | None | None | Works now; the default |
| AirDrop to each person | None | One at a time | Fine for two, not for twenty |
| The tour inside the QR code | None | None | Impossible: a QR code holds at most 2,953 bytes |
| QR to a file on the guide's own site or drive | None | Their own hosting, and several taps for each walker (browser, download, Files, open) | Allowed, as P3's file works from anywhere; not something we build |
| **QR to a sealed copy we host** | Storage of pennies; the real cost is running it | One tap to publish | The one to build if P4 is reopened. **Not now** |

**How it works.** The guide taps **Make a code**. Their phone encrypts the signed tour and uploads it.
The code is `https://<tour host>/t/<tour>#<key>`. The part after `#` is the key; a browser does not send
it to the server, so **we store a file we cannot read**. The iPhone Camera opens the app's review, as
it does for a supplier's printed code (NS §8); without the app, a page says what this is and links to
the App Store. The printed code never changes: a re-issue goes to the same address. Anyone with the
code, or a photo of it, can open the tour.

- **Check first on a phone:** that iOS hands the app the part after `#` from a Camera scan. If it does
  not, the page's button must carry it.
- **What the host learns:** that some phone fetched that tour. No account, no phone id. It keeps a daily
  count per tour for the guide, as supplier cards do. The privacy copy and route list
  (`NetworkRouteRegistry`) change in the same PR.
- **Staying current:** the phone asks that address for a newer revision once a day, only with the app
  open and only while it holds that tour, and offers it as P2 does.
- **Where it runs:** not on the licence service. Plan JS chose the vendor's own Mac for that, and a
  group at 9 am must not depend on it, nor the licences on tour traffic. Static storage with a small
  upload check in front fits. [Cloudflare's object storage](https://developers.cloudflare.com/r2/pricing/) includes 10 GB a month
  and free downloads (checked 2026-12-19, confirm before building); at a megabyte a tour that is about
  10,000 tours. A new host name needs the app's Associated Domains changed, so an app release, once.
- **The work that isn't storage:** uptime on weekends, taking a tour down on a complaint we cannot
  verify by reading it, support for guides, and the approval of names.

**If it is ever paid: by the guide, never the walker.** Nothing is charged while the app is TestFlight
only (decision 7). The suggestion to return to is a yearly subscription for guides, bought in the app,
covering the certificate and the codes. The service checks the purchase the way Plan OB's relay is
designed to (the App Store's signed transaction, sent by the phone). When it lapses, no new tours or
codes; tours already on phones run to their end. No price is
proposed here.

**A risk to settle before building.** Apple's [review guideline](https://developer.apple.com/app-store/review/guidelines/) 3.1.1 says an app may not unlock content
with its own mechanism, and names licence keys and QR codes. A tour that comes with a walk the guide
leads in person is our best case. A guide **selling** a self-guided tour elsewhere and unlocking it
here by QR code is what the rule forbids. So: no price, no shop and no purchase check on the walker's
side, and the guide's terms say a tour accompanies their own service. Read the current guideline again
at the time; this is our reading, not Apple's answer.

## P5 — A tour that stays in step by itself: not recommended

- **CloudKit sharing for a family: no.** It needs an iCloud entitlement the app doesn't have (it uses
  only iCloud's small settings store), puts trip documents in iCloud when the app says they stay on the
  phone, counts against the owner's storage, and needs live conflict handling on top of P2's. P2 covers
  the need at the cost of one message.
- **A file in a shared iCloud folder: no, for now.** Cheaper, with no entitlement: the app would keep
  a link to the file and re-read it. But it is set up per phone, fails quietly when someone moves the
  file, and still needs P2's review. Build it first if families tell us they resend every day.
- **A re-issue check for a guide: deferred with P4,** because it needs an address to ask. In P3 the guide
  sends the file again.

## Order

1. **P1**, then **P2**, each one PR. Both are useful with no guide in sight.
2. **P3** when a real guide is ready to try it.
3. **P4 deferred** until the owner asks. P5 is not planned.

P1 touches `OpenGlassesApp.swift`, `PersonasView.swift` and `ProjectDetailView.swift`, which other plans
also edit, so start from a fresh main.

Not in this plan: a gallery or search of tours, ratings, selling tours, live co-editing, Android, App
Clips, and tours of jobs sent by an office (NV, *Open*). A tour describes places and works, never
people (Meta's Acceptable Use Policy).

## Owner decisions

**All answered by the owner 2026-12-19:** "No hosting at the moment, it'll be testflight only at the
moment so your recommendations". Decisions 1 to 5, 9 and 10 are taken as recommended; 6, 7 and 8 are
not now. With those three set aside, the plan stays within what was decided on 2026-12-06 (NV decision
5: no paywall on tours; NV decision 6: no upload, no link hosted by us).

1. **A file type of our own, without the persona.** ✅ Yes. The file carries the tour only, and the
   receiving phone uses its own AI, prompt and wake phrase.
2. **Edited on both phones.** ✅ Keep the receiver's changes by default, put the sender's beside them,
   and list everything before saving.
3. **Can a received ordinary tour be changed and sent on?** ✅ Yes, as today. Only signed tours are
   locked.
4. **How guides get a key.** ✅ We certify each guide (option B), so a new guide never needs an app
   update.
5. **Who checks a guide's name.** ✅ We do, by hand, until there are too many to do that way.
6. **Hosting a guide's tour behind a QR code (P4).** ⏸ No, not for now. P4 is deferred, not designed
   out. Reopen it only if the owner asks. (Recommended had been yes in principle, once a guide asked.)
7. **Who pays.** ⏸ Nobody: nothing is charged while the app is TestFlight only. The question returns
   with P4. (Recommended had been the guide, by yearly subscription, from P4.)
8. **A published "withdrawn" list.** ⏸ Not now: it is also something we would host. P3 is built without
   it and relies on short certificates. The list stays a later option. (Recommended had been yes.)
9. **Staying in step for families (P5).** ✅ No iCloud sharing; sending again is enough.
10. **Managed and clinic phones.** ✅ In Medical Compliance, tours can't be sent or received; elsewhere,
    an organisation can switch receiving them off in its profile. Neither exists today (review §7 item
    4), so P1 builds both.

## What has not been checked

This plan was written from the code and published documents. Nothing was run on a phone: not what a
tapped `.json` does in each messenger, not the model change in item 2, not the `#` part of a scanned
link. Whether a small on-device model answers a shared tour well is unmeasured. No guide has
been asked whether they want any of P3 or P4.
