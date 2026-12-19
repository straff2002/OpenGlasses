# Plan OG — Sharing a Tour (a family sends one by file and can send it again; a guide issues a signed one to a group)

**Status:** 📝 Drafted 2026-12-19. Nothing built. Ten owner decisions open (§ Owner decisions).
**Track:** consumer, with one paid piece for guides (P4). Phone first; nothing here needs glasses.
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
  P3. One QR code for a whole group needs P4, the only phase with a server.

## What happens today (read in the code, 2026-12-19, main 9c787beed)

**Sending.** "Send this tour" writes `<name>.ogproject.json`: a `ProjectBundle` holding the whole
`Persona` and the text of every document in the project.

| In the file today | Should it travel? |
|---|---|
| Tour name, stops (title, date, place), which document belongs to which stop, `plannedOn` | Yes |
| Every document's name and text, including documents in no stop | Yes, after the sender has seen the list and can leave any out. Trip documents hold booking references and passport details |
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

**The file.** A type of the app's own, `.avenkintour` (`com.openglasses.app.tour`, rank Owner, opened
as a copy), declared as `.ogjob` and `.avenkinsetup` are. Plain JSON with its own small schema,
`avenkin.tour/1`, **not** a `ProjectBundle`:

- `tourId`, `revision` and `basedOn` (P2 uses them; they must be there from the first file sent)
- name, `plannedOn`
- stops: id, title, date, place, document ids
- documents: an id that stays the same on every phone, name, source type, text, digest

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

**Files already sent.** An `.ogproject.json` opened by a tap is recognised by its contents before the
team-learning intake and goes to the same review, cut down to what the new schema carries. Import
under Personas keeps working and uses that review too, so there is one way in. A plain project (no
tour) still exports as `.ogproject.json`, but its import stops taking the sender's model id.

**Needs the same app.** Someone without Avenkin, or on Android, can't open the file.

**Tests:** round trip; nothing of the persona, model or current stop in the bytes; unknown field, newer
version and oversize refused; a hostile title replaced; a missing model id leaves the active model
alone; wake phrase clash; a failed document; old bundles through the new review.
**Phone check:** open from Messages, Mail, WhatsApp, Files and AirDrop, in the phone-only build too.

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

## P3 — A guide's signed tour, sent as a file

What the walker gets is what NV built: the guide's name, read-only, can't be sent on from the app, an
optional end, and a re-issue that replaces it. This phase supplies what comes before.

### How a guide gets a key

| | How it works | New guide needs an app update? | Server? | Verdict |
|---|---|---|---|---|
| A. Compile each guide's key in | As `productionKeys` stands | **Yes, every time** | No | Reject |
| **B. We certify the guide** | One key of ours is in the app, once. With it we sign a small certificate: guide's id, name, public key, end date. The guide's phone makes its own key and signs tours. Every tour carries the certificate | No | Not for issuing or checking | **Recommended** |
| C. Trust on first scan | The walker accepts whatever key the first file carries | No | No | Reject: the name on it is unproven, which is the point of signing |
| D. We sign each tour | The guide uploads the tour and our server signs it | No | Yes, for every issue | Reject: we would hold every tour in the clear |
| E. The app fetches a list of guides | As A, with the list online | No | Yes, at every check | Reject as the main route: fails without signal. Used below for revocation |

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

**Ending a guide's right to issue.** Certificates last about a year, so doing nothing ends it. To end
it sooner, we publish a small signed list of withdrawn guides and tours. The phone reads it when a
signed tour arrives and at most daily while it holds one, and sends nothing about itself. Without
signal, the certificate decides. A withdrawn guide can issue nothing new; tours already on phones run
to their end. A withdrawn **tour** (a copyright claim, say) goes from phones at the next check, with a
line saying so. A static file on the public site is enough for this.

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
withdrawal online and offline; remove and reopen; a failed re-issue keeps the old tour; a signed tour
is never exported. All with keys made in the test. **Phone check:** issue on one phone, open on two,
re-issue, expire.

## P4 — One QR code for the group (guide, paid)

For the walk-up case: twenty people at a meeting point who are in no chat together.

| Route | Cost to us | Cost to the guide | Verdict |
|---|---|---|---|
| File to a group chat or booking email (P3) | None | None | Works now; the default |
| AirDrop to each person | None | One at a time | Fine for two, not for twenty |
| The tour inside the QR code | None | None | Impossible: a QR code holds at most 2,953 bytes |
| QR to a file on the guide's own site or drive | None | Their own hosting, and several taps for each walker (browser, download, Files, open) | Allowed, as P3's file works from anywhere; not something we build |
| **QR to a sealed copy we host** | Storage of pennies; the real cost is running it | One tap to publish | **Recommended, when a real guide asks** |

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

**Paid by the guide, free for the walker.** A yearly subscription for guides, bought in the app,
covering the certificate and the codes. The service checks the purchase the way Plan OB's relay is
designed to (the App Store's signed transaction, sent by the phone). When it lapses, no new tours or
codes; tours already on phones run to their end. P3 by hand is free for the first few guides. No price
is proposed here.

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
- **A re-issue check for a guide: yes, inside P4,** where the address already exists. Not for P3, where
  there is nothing to ask.

## Order

P1, then P2, each one PR; both are useful with no guide in sight. P3 only with a named guide ready to
try it, P4 only after P3 has been used on a real walk and a group chat was not enough. P1 touches
`OpenGlassesApp.swift`, `PersonasView.swift` and `ProjectDetailView.swift`, which other plans also
edit, so start from a fresh main.

Not in this plan: a gallery or search of tours, ratings, selling tours, live co-editing, Android, App
Clips, and tours of jobs sent by an office (NV, *Open*). A tour describes places and works, never
people (Meta's Acceptable Use Policy).

## Owner decisions

Decisions 6 to 8 go past what was decided on 2026-12-06 (NV decision 5: no paywall on tours; NV
decision 6: the existing export only, no upload, no link hosted by us). The others stay within it.

1. **A file type of our own, without the persona.** Recommended: yes. The file carries the tour only,
   and the receiving phone uses its own AI, prompt and wake phrase.
2. **Edited on both phones.** Recommended: keep the receiver's changes by default, put the sender's
   beside them, and list everything before saving.
3. **Can a received ordinary tour be changed and sent on?** Recommended: yes, as today. Only signed
   tours are locked.
4. **How guides get a key.** Recommended: we certify each guide (option B), so a new guide never needs
   an app update.
5. **Who checks a guide's name.** Recommended: we do, by hand, until there are too many to do that way.
6. **Hosting a guide's tour behind a QR code (P4).** Recommended: yes in principle, sealed so we can't
   read it, and only after a real guide has used P3 and asked. This reverses "no upload, no link hosted
   by us" for guides only. Families stay file only.
7. **Who pays.** Recommended: the guide, by yearly subscription in the app, from P4. Walkers, families
   and ordinary tours stay free. Price to be set then.
8. **A small signed "withdrawn" list on the public site, read by phones that hold a signed tour (P3).**
   Recommended: yes. Without it a certificate can't be ended before its date.
9. **Staying in step for families (P5).** Recommended: no iCloud sharing; sending again is enough.
10. **Managed and clinic phones.** Recommended: in Medical Compliance, tours can't be sent or received;
    elsewhere, an organisation can switch receiving them off in its profile. Today neither exists
    (review §7 item 4).

## What has not been checked

This plan was written from the code and published documents. Nothing was run on a phone: not what a
tapped `.json` does in each messenger, not the model change in item 2, not the `#` part of a scanned
link. Whether a small on-device model answers a shared tour well is unmeasured. No guide has
been asked whether they want any of P3 or P4.
