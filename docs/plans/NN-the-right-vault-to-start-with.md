# Plan NN — The Right Vault to Start With (company phones use only their own vaults; a Solo user starts from their trade and their own manuals)

**Status:** 🚧 Drafted 2026-11-30. The owner took decisions 1–8 as recommended the same day.
The refrigeration vault's brand fault codes were removed 2026-11-30, ahead of their review (see
[as built](#brand-fault-codes-removed-first-the-owner-2026-11-30)). P0 is built in
[#1298](https://github.com/straff2002/OpenGlasses/pull/1298) (see
[P0 as built](#p0-as-built-2026-11-30)), with its phone checks owed. P1 is built in
[#1306](https://github.com/straff2002/OpenGlasses/pull/1306) (see
[P1 as built](#p1-as-built-2026-12-01)), which is merged. P2 and an app-side check on replies are
merged in [#1311](https://github.com/straff2002/OpenGlasses/pull/1311) (see
[P2 as built](#p2-as-built-2026-12-01)). P1's text and the check's two reply lines are translated in
[#1312](https://github.com/straff2002/OpenGlasses/pull/1312). P3's phone tests are written and
owed. The TestFlight build goes to testers with all four starters (the owner, 2026-12-01). **The trade
reviews come before the App Store release.** Both lists are in
[Field Assist vaults: phone tests and trade reviews](../field-assist-vault-checks.md).
**Track:** Field Assist, vaults and company setup.
**Builds on:** Plan [LW](LW-vault-authoring.md) (`VaultStarter`, `TradeTemplate`, New Vault), Plan
[LR](LR-company-vaults-from-the-portal.md) and [LV](LV-published-vaults.md) (company vaults), Plan
[CT](CT-org-configuration-profiles.md) (starting values, held until the pack lands), Plan
[ND](ND-company-settings-from-the-portal.md) (`StartingValueFollow`), Plan
[FS](FS-subscriber-vaults-and-vault-links.md) (`ownVaults`), Plan
[JJ](JJ-table-lookup-and-rule-chains.md) (the electrical starter).

---

## Trigger

A partner sets up customer tests. They asked for the built-in vaults to be replaced by the one vault
each customer is testing, or for the phone to start empty so they can add it first. Either way, the
customer tests the intended vault. The owner then asked what a Solo user should start from instead.

No report so far shows a job run in the wrong vault. The jobs in the support report of 2026-11-29 used
the vault under test. This plan removes the chance of a mix-up; it is not a fix for one that was seen.

## Outcome

- **A company phone starts with no vault.** It offers only vaults put on that phone: the company's, a
  pack, or one imported on the phone. Its first vault is ready to use without opening Settings.
- **A Solo user chooses a trade** and gets a vault they can edit, then adds their first manual.
- **No job starts in a vault nobody chose,** except when the phone has exactly one to offer. The
  vault's name is always shown before the job starts.
- **Nobody loses anything.** Everyone keeps the vaults they chose, the ones their purchase covers,
  and the ones their jobs used.

## What exists (checked 2026-11-30 on `origin/main` 24ef2b0c7)

**The vaults**

- `VaultRegistry.builtInManifests` compiles in five: `refrigeration`, `it_network`, `electrical`,
  `health` and `notes`. They ship with the app, so they can't be uninstalled.
- `allManifests` is the built-in vaults plus the installed ones, without My Manuals.
  - **Field Assist settings:** *Default Vault* lists all of them, locked ones included.
  - **The Field Assist tab:** lists the unlocked ones, which include `notes`.
  - **The model:** `FieldSessionTool.vaultSummary()` gives it the whole list, with locked vaults
    marked, and `VaultSelection` accepts any of their IDs or names.
- `FieldSessionService.startSession` checks that the vault exists and is unlocked. It doesn't check
  that the vault is meant for jobs.

**The default**

- `Config.fieldAssistDefaultVaultId` falls back to `refrigeration`. `FieldAssistModeTab` and
  `FieldAssistSettingsView` repeat that fallback in `@AppStorage`. The fallback is never stored, so
  there is no stored value to clear.
- These use the default:
  - **Starting a job:** the Job tab, the Field Assist tile, a procedure started on the lens,
    Field Assist settings, upcoming jobs and the voice tool.
  - **Other uses:** job briefs, dictation vocabulary, trade tiles, and the Experience Recorder and
    its coverage.
- `VaultSelection.resolve` fails when the default isn't installed. It can't represent "no default
  yet" or "the technician must choose".

**A company's default**

- A profile can set `fieldAssistDefaultVaultId` as a starting value. If no installed vault has that
  ID, it is dropped, unless the profile also names a `vaultPack`. In that case it's held, and
  `completePendingPack()` writes it once the pack lands.
- Company vaults (LR) don't use that hold. `completeEnrolment()` installs them after the profile's
  values have been written. *Check for Updates* also renews the profile before it installs vaults.
  So a default that names a company vault waits for a later renewal.
- A later renewal writes it if the phone has nothing stored, because `readDefaults` returns nil for
  the fallback. If anything is stored, `StartingValueFollow` takes it as the person's choice and
  keeps it. **So a default the app picks must never be stored.** Otherwise the company's default
  could never replace it. The same is true of a choice made before enrolment, when the company's
  default wasn't there to replace it.

**Who has what**

| Evidence | Capabilities relevant here |
|---|---|
| Field Assist subscription | `fieldWork`, `bundledVaults`, `ownVaults` |
| Retired one-time unlock | `fieldWork`, `bundledVaults` |
| Signed licence code | at least Team, which includes `bundledVaults` and `ownVaults` |

- `LicenseService`'s payload has `tier`, `plan`, `seats`, `organizationID` and `profileID`, and
  `resolvedTier` raises every signed code to at least Team. The issuance policy in this repo
  (`Tools/LicenceIssuance`, `Policy.swift`) accepts only the `team` tier, on a `team` or `pilot` plan.
  So those codes don't say that one is for a sole trader. One seat doesn't either: a company's test
  can have one seat. Codes made any other way haven't been checked (decision 1).
- The purchase text promises "the bundled vaults", and the app says nothing that was sold has been
  taken away. Only an organisation licence grants `orgConfiguration`.

**What a new Solo user could start from**

- **New Vault (LW P1):** makes an editable vault from a `TradeTemplate`: a `safety.md`, and files for
  models, fault codes and symptoms to fill in. It works from the first manual. It offers HVAC-R and
  General, needs `ownVaults`, and is in the vault manager, not in setup.
- **The built-in electrical vault:** already close to a starter. It has safety rules, empty fault-code
  and parts files, and an invented example chain.
- **The built-in refrigeration vault: not a safe base as it stands.** `error_codes.md` lists fault
  codes for named brands with no page references. This draft hasn't checked whether they are right.
  The vault also has EPA 608 material, which is US regulation. Its procedures' citations are to the
  vault's own files, never to a manual and page, and some cite `error_codes.md` or `epa_608.md`.
- **The built-in IT vault:** generic runbooks, an inventory form, and procedures that also cite only
  the vault's own files. Not reviewed.
- **My Manuals (JK):** a separate service, off while Field Assist is active. Moving it into a vault
  (LW §8) already works.

## Design

### 1 · One policy decides (`JobVaultPolicy`, pure)

Every picker and every way to start a job asks the same pure function. It never stores anything.

**Inputs:** each manifest's ID, its source (built-in, company, pack or imported) and whether it's
unlocked; the kind of phone (§2); the stored choice; a held company default (§4); and the bundled
vaults the user has kept or added (§6).

**Outputs:** the vaults a job may use, and one selection:

| Selection | When | What the user sees |
|---|---|---|
| `.use(id)` | A choice is in force, or exactly one vault can be used | The vault's name, before the job starts |
| `.choose(ids)` | Several can be used and none is chosen | "Choose a vault for this job" |
| `.waiting(id)` | The company's default hasn't landed, and it takes priority (§4) | "Your company's vault isn't on this phone yet", and *Check for Updates* |
| `.unavailable(id)` | The chosen vault is locked or missing, or every vault is locked | Why, what would fix it, and *Choose another* where that's allowed |
| `.none` | There are no vaults to offer | "Add a vault to start a job" |

Rules, in order:

1. **`health` and `notes` are never job vaults.** Their data, tools and editors stay as they are.
2. **`.waiting` comes first** when §4 says the held default takes priority. The only other vault on
   the phone never stands in for it.
3. **A stored choice wins** if it can be used.
4. **If the stored choice is locked or missing, the answer is `.unavailable`,** even when only one
   other vault is left. The app never switches for the user (decision 8). They can choose another,
   unless the company has locked the choice. Until then, the old choice stays stored.
5. **With no stored choice, one vault that can be used becomes the default.** It's worked out each time
   and never stored, so a second vault changes the answer to `.choose`.
6. **Otherwise:** `.choose` if several can be used, `.unavailable` if there are only locked ones, or
   `.none`.

A stored or company-named built-in trade vault is always offered, even where the others are hidden.
Locks, entitlement checks and the organisation's lock on the choice are unchanged.

### 2 · Which phones use the company rules

A phone uses the company rules when either is true:

- it's enrolled (`OrgProfileManager` holds an enrolment that hasn't ended, including one that has
  lapsed or can't be read just now); or
- a verified organisation licence code is stored on the phone, even with no enrolment. **An expired
  code still counts**, until it's removed. The exception is a phone with no enrolment, an expired
  code, and a personal Field Assist subscription or one-time unlock in force: that uses the Solo
  rules, so an old test code can't hide what its owner has bought.

A phone with a signed licence but no enrolment is a **licence-only** phone. It could be a customer's
test phone or a sole trader's, and the code doesn't say which. Its empty state offers both **Add a
vault** and **Make a vault** (§5), so it works for either without guessing (decision 1). An enrolled
phone's empty state offers only **Add a vault** and *Check for Updates*; New Vault stays in the vault
manager wherever it's allowed today.

Every other phone uses the Solo rules. Apart from that exception, the company rules win when a phone
also has a personal subscription. **They hide only the built-in vaults.** Vaults added by file, link or
QR code still show, so a partner can set up a test phone without Avenkin Office. A lapse alone never
brings the built-in vaults back, and nothing here unlocks a vault.

### 3 · Every way to start a job uses the policy

`allManifests` stays complete. Past jobs, manuals, learning review, exports and resuming a job need to
find any vault by ID. A new `jobVaults` list comes from the policy. The pickers, `vaultSummary()` and
`VaultSelection` use it, so the model can't start a job in a hidden vault by name or ID.

- **On the phone** (Job tab, Field Assist tile, settings, upcoming jobs): `.choose` opens a picker and
  carries on with the job. Picking a vault there is for that job; *Make this the default* is a
  separate switch.
- **By voice:** the tool asks which vault, and never guesses. For `.none`, `.waiting` and
  `.unavailable`, it says why and starts nothing.
- **On the lens:** starting a procedure when a vault must be chosen says "Choose a vault on your
  phone". It starts nothing.
- **In the service:** a *new* session in a vault the policy doesn't offer is refused, whichever screen
  asked. Resuming or reading an existing job never uses this check. The existing access and unlock
  checks still apply.

Without a vault, job briefs, dictation vocabulary, trade tiles and the recorder use none. They don't
fall back to Refrigeration. A chosen or company-set trade still applies. Upcoming jobs can still be
added without a vault, because they need one only when they start.

### 4 · A company's default waits for its vault

Use CT's hold for company vaults too, not only for packs.

- **Hold:** when a profile sets a default vault that isn't installed, keep that value on the enrolment
  record, with whatever was stored when the hold began (or that nothing was). This covers first setup
  and a renewal that names a new vault.
- **Write:** check the hold after each company vault sync and pack install, and at launch. When the
  vault lands, write the default once through the same starting-value path, so `priors`, `wrote` and
  `lastWritten` stay right and later renewals still follow the company.
- **First setup:** the company's default replaces a choice made before enrolment, just as it does now
  when its vault is already installed. Until it lands, the answer is `.waiting`, unless the person
  has chosen a vault since.
- **Renewal:** use `StartingValueFollow`. A default the person never changed follows the company. A
  choice of their own stays, so it's never `.waiting`.
- **A choice made while waiting** is the person's. The hold doesn't overwrite it, and the managed
  page offers the company's default, as it does now.
- **Clear:** drop the hold when the profile stops naming that vault, names another, or the phone
  leaves the company. A vault that the company no longer lists mustn't leave the phone waiting: say
  that the vault isn't available, and allow another choice.

When the company changes or removes a vault, an open job still keeps its own.

### 5 · Solo: trade first, then a manual

When Field Assist has no vault, a Solo subscriber sees **Set up your first vault**. On a licence-only
phone, **Make a vault** opens the same steps:

1. **Choose a trade.** Nothing is selected for them. General is there for trades not listed. This
   step doesn't change an explicit trade-tile choice.
2. **Name the vault.** The app suggests a name they can edit.
3. **Add equipment (optional).** They type a model or scan a nameplate, using LW's existing check
   before anything is saved. The scan never adds a model by itself.
4. **Add a manual.** They pick a file or take photos, as they can today. *Not now* keeps the vault and
   shows **Add your first manual** on the Field Assist tab.

It reuses `VaultAuthoring.createVault` and the existing manual screens. It doesn't add a second way
to build a vault. The vault is theirs, so a later app update never rewrites it. The new vault is the
only one, so it's used without being stored as the default. The vault manager still has New Vault.

**What a starter holds:**

| In the starter | Not in the starter |
|---|---|
| Safety guidance, reviewed by someone in the trade and edited by the user for their site | Another site's rules, or a claim that it meets a standard |
| Empty files for models, fault codes and symptoms | Brand fault codes, or any figure that comes from a manual |
| A few general procedures, reviewed and labelled as general | Limits, settings or tests for a particular model |
| Rules that answers use the vault and manuals, and say so when they can't | Regional rules with no region set, such as EPA 608 |

Calculators are app tools, so they stay available with no vault content. Until there's a manual for
the equipment, a model-specific question gets a short reply: the vault has no manual for it, add one.
Today's source checks and refusals still apply. General safety and general procedures still work, and
are always called general.

**Starting trades:** HVAC-R and General come first, because their templates exist. Electrical and IT
follow in P2. Electrical uses its starter content, not its `gating.iap`. IT's generic runbooks need
review first. Automotive stays in LW P2. A new trade needs someone who works in it, and a test on real
manuals (LW's rule), before it's offered.

### 6 · Keeping what people have

- **Stored choices stay.** On a company phone, that vault is marked as chosen on this phone, and the
  technician can change it unless the company has locked the choice.
- **Solo phones using the Refrigeration fallback keep it.** The first launch with this version
  records that once, separately from the default setting, for a phone that already had Field Assist
  on, isn't a company phone and has nothing stored. It's recorded before anything new is shown. It
  means "this phone already used Refrigeration", so it can't be mistaken for a person's choice if the
  phone joins a company. A new install, or a phone that never turned Field Assist on, doesn't get
  it. Choosing another vault ends it.
- **Company phones with nothing stored stop using the fallback.** There is nothing to delete.
- **`bundledVaults` still covers all three trade vaults on Solo phones.** A new **Reference vaults**
  list lets the user add or hide each one. Hiding never deletes the user's edits. Anyone whose purchase
  doesn't include `ownVaults` goes there from setup, because they can't make a starter.
- **Open, paused and past jobs keep their vault,** whether or not new jobs can use it. Exports and
  audit records don't change.
- **Edits stay with their vault.** Files edited in a built-in vault aren't copied into a starter.
- **Notes and Health stay in Settings.** Each already has its own entry there (Personal Notes and
  Health Vault), so Field Assist's lists can leave them out. Their locks and data don't change.

Update the purchase and paywall text with this change, and translate it, so it describes starters,
the user's own manuals and the reference vaults. It must still be true for people with the one-time
unlock. Any text used in App Store Connect must be updated too.

## Decisions (taken by the owner 2026-11-30, all as recommended)

1. **A phone with a signed licence but no enrolment.** It could be a customer's test phone or a sole
   trader's, and the claims in codes from the issuer in this repo don't say which. ✅ *Taken as
   recommended, 2026-11-30:* hide the built-in vaults there too, and offer both **Add a vault** and
   **Make a vault**. The test phone starts empty, and the sole trader can still make a starter. Neither
   choice changes what the licence unlocks. If we ever need to tell them apart, add a signed claim to
   new codes in a separate plan. *Not recommended:* guess from the seat count or the licensee's name,
   or use the Solo rules there, which would show the built-in vaults on a licence-only test phone.
2. **A company phone with exactly one vault.** ✅ *Taken as recommended, 2026-11-30:* use it, without
   storing it, and show its name before the job. *Not recommended:* ask every time.
3. **A company phone with several vaults and no default.** ✅ *Taken as recommended, 2026-11-30:* ask
   for each job, with a separate *Make this the default*. *Not recommended:* pick the first or newest.
4. **A built-in vault already chosen on a company phone.** ✅ *Taken as recommended, 2026-11-30:* keep
   it, and mark it as chosen on this phone. Test phones can be switched by hand. *Not recommended:*
   clear it; we can't tell a deliberate choice from an accidental one.
5. **Reference vaults on Solo phones.** ✅ *Taken as recommended, 2026-11-30:* keep all three available
   to everyone with `bundledVaults`, but select none for new users. *Not recommended:* remove them from
   subscribers, or offer them only to people with the one-time unlock.
6. **The refrigeration vault's brand fault codes.** ✅ *Taken as recommended, 2026-11-30:* before P1,
   have someone in the trade check each row against a manual. Add the manual and page where the row is
   right, and otherwise remove it. Give technicians' own edits priority, and don't rewrite them. *Not
   recommended:* put these rows in a starter.
7. **General procedures.** ✅ *Taken as recommended, 2026-11-30:* P1 includes only those reviewed by
   someone in the trade. If none are ready, ship the HVAC-R starter without procedures. *Not
   recommended:* copy the built-in ones without review.
8. **A chosen vault that's locked or missing.** This covers company and Solo phones. ✅ *Taken as
   recommended, 2026-11-30:* explain why and don't switch on the user's behalf. They can choose
   another, unless the company has locked the choice. *Not recommended:* use the only other vault.

### Brand fault codes removed first (the owner, 2026-11-30)

**Should the refrigeration vault's brand fault codes be removed before their review?** ✅ *Yes, taken
as recommended, 2026-11-30.* They had no page references, and this plan hadn't checked whether they
were right.

As built:

- **`error_codes.md`:** all five brand tables are gone, 39 different codes in all. The file now says
  that a code's meaning comes from the unit's manual, never from memory, and that every new row needs
  the manual and page.
- **`manufacturers.md`:** its brand code formats and ranges are gone too. Two of them disagreed with
  the old tables or with their own examples. The rest of the file is unchanged and hasn't been
  checked. It still needs decision 6's review, and that includes its model, controller and
  refrigerant claims.
- **The low-pressure procedure:** its description no longer names brand codes. The two airflow steps
  cite `superheat_subcool.md`, which covers them. The two pressure-switch steps have no citation,
  because nothing in the vault supports them. The steps' instructions and order are unchanged.
- **Job briefs and equipment lookup** no longer find those codes in the built-in vault. The app reads
  built-in files from its bundle, so phones get the change with the update. An edited copy is used
  whole, so it keeps any old codes in it.
- **Looking up a fault code now matches only the whole code.** Without the old rows, "E4" found
  `safety.md`, because that file cites a document numbered AE4-1387. `EquipmentLookupTool` now uses
  `CodeTokenizer`'s whole-code match for queries shaped like a fault code. Other queries match as
  before, including part of a model number.
- **`RefrigerationVaultContentTests`** fails if a removed code returns anywhere in the vault, or if a
  code row has no page reference. A later review that brings back a checked row must update its list
  of removed codes. `JobAheadFlowTests` checks that the brief takes no code meanings from the built-in
  vault, and still reads a technician's edited copy.

## Phases

One PR per phase. P0 goes first because it's what the customer tests need.

### P0 — company phones and one policy (headless)

`JobVaultPolicy`, the kinds of phone (§2), every way to start a job, the service check, no
default in the other users of it, the company default hold, and keeping the fallback on Solo phones.
Also the picker and the `.none`, `.waiting` and `.unavailable` states.

In P0, **Make a vault** on a licence-only phone opens today's New Vault. The full setup arrives in P1.

In P0, Solo phones keep offering the trade vaults their purchase covers. A new Solo phone has no
default and can choose one or use New Vault. **P0 doesn't hide them**, because the starter and the
reference list that replace them arrive in P1.

**Exit:** tests show that:

- an empty company phone can't start a job by tap, voice, tile, upcoming job or the lens;
- importing one vault, without Avenkin Office, makes it the default without storing it as the choice;
- a licence-only phone hides the built-in vaults and offers both **Add a vault** and **Make a vault**;
- a second vault means a choice, and the model can't use a hidden vault by name or ID;
- a company default set at first setup is in force **as soon as its vault lands**, with no second
  renewal. Also tested: a pre-enrolment choice, a choice made while waiting, a renewal that names a
  new vault, removal, leaving, re-enrolling, and restarting the app while waiting;
- a default the app works out never becomes a person's choice in `StartingValueFollow`;
- the one-time fallback record is made only on the right phones, survives a restart, and never
  overrides the company rules or counts as the person's choice;
- current, paused and past jobs in every built-in vault still open, resume and export, subject to the
  existing access checks;
- a chosen vault that's locked or missing never switches to the only other vault;
- `health` and `notes` never start a job, and both can still be edited.

Add a guard test that lists each place that reads the stored default or uses `allManifests` for a
picker. A new one must use the policy or say why it doesn't need to. Keep the phone-only build, the
locked-choice tests and the pack tests green.

#### P0 as built (2026-11-30)

- **The policy:** `JobVaultPolicy` is pure. `JobVaults` collects what it needs and answers every
  picker and start. `JobVaultPhone` decides which rules a phone uses from an enrolment, a verified code
  and a personal purchase. Only `JobVaults.choose` stores a person's choice. It is refused for a
  vault that jobs can't use, or when the company has locked the choice.
- **Starting a job:** the Job tab, upcoming jobs, the Field Assist tile and Field Assist settings ask
  with one picker, then carry on. The Field Assist tab's menu sets the default, and its scenarios need
  a settled vault. `FieldSessionService` checks every new job, and no existing one. Two routes
  weren't listed in this plan:
  - **The next machine's job:** "that job's finished" starts the next job in the same vault. If new
    jobs can't use that vault, the app says so. It doesn't use another vault or say the job started.
  - **`quick_action`:** this voice tool can run the Field Assist tile. It now says why no job
    started, where it used to say the tile had run.
- **By voice:** while the answer is `.waiting`, `.unavailable` or `.none`, naming another vault
  starts nothing and the model gets no list, so it can't offer a substitute. The technician can
  choose another vault on the phone.
- **The company default:** `HeldDefaultVault` is on the enrolment record. It's checked after each
  company vault step and pack install, after any other change to the installed vaults, and at
  launch. Details this plan left open:
  - It records that the person chose a vault, because choosing the vault that's already stored
    doesn't change the stored value.
  - If the company names another vault before its first default arrives, the new one still counts
    as the first default. It replaces a choice made before enrolment, but not one made since.
  - `.waiting` needs a pack still to install, or a company list that names the vault or can't be
    checked yet. Otherwise the answer is `.unavailable`. The hold stays, so the default still
    applies if the vault arrives later.
  - At launch, a phone also picks up a default that an older build dropped or was holding for a pack.
    If it was dropped, a stored choice stays. If it was held for a pack, it replaces the stored
    choice, as that build would have done.
- **The organisation's lock:** Custom Vaults is under Tools & Actions, which the standard edition
  locks. Where it's locked, the empty state doesn't offer **Add a vault**, because that button would
  get round the lock. New job no longer links to Field Assist settings when the company has locked
  them.
- **The kept fallback:** `KeptFallbackVault` is recorded at launch. A phone with only an expired
  code stays undecided until the App Store has answered, because a personal purchase makes it a Solo
  phone.
- **With no vault:** a brief says none is chosen. Dictation and trade tiles use none. A recording
  keeps an empty vault ID, because older builds can't read one with that field missing.
- **Other lists:** Reference Files, the locked preview and the stock list's parts book follow the
  same list. An open job's vault stays editable, and a parts book already in use stays listed.
- **Tests:** `JobVaultPolicyTests`, `HeldDefaultVaultTests`, `JobVaultStartTests` and
  `JobVaultGuardTests`, with more cases in `CompanyVaultServiceTests` and
  `ExperienceRecordingTests`. Each reader of the stored default or the full vault list must be on
  the guard's list, and so must each place that starts a job.

**Text:** the 26 new strings are translated into all 14 complete languages. They are machine
translations, and no native speaker has reviewed them. Job briefs are in English, so P0's new lines
in them aren't in the catalog.

**Owed:** the phone checks in P3.

### P1 — Solo setup (headless, plus a UI test)

Set up your first vault, with HVAC-R and General; Add your first manual; Reference vaults; and the
updated purchase text. Do decision 6's review before this ships. Include procedures only if decision
7's review is done.

**Exit:**

- a new subscriber can go from no vault to a question answered from an invented test manual;
- *Not now* leaves a usable vault, and cancelling or a failed import leaves no half-made one;
- a model-specific question with no manual gets no made-up figure or fault code;
- someone with the one-time unlock can add and use each reference vault, and is never sent to a
  starter they can't make;
- hiding and re-adding a reference vault keeps the user's edits;
- VoiceOver and the largest text sizes work in setup. New text is translated in a separate catalog PR.

#### P1 as built (2026-12-01)

- **Reference vaults:** `ReferenceVaults` records which built-in vaults a Solo phone shows.
  `JobVaultPolicy` uses it only on a Solo phone. Details this plan left open:
  - A new Solo phone shows none. A phone that had Field Assist on before this version keeps all
    three. This is recorded once, at the first launch, so hiding them all isn't undone later.
  - A stored choice, or the kept fallback, is shown whatever the list says. The vault new jobs use
    can't be hidden until another is chosen, because the app never switches it (decision 8).
  - A vault the purchase doesn't cover can't be added. The locked preview still lists all three.
- **Setup:** `VaultSetupModel` runs the steps and `VaultSetupView` shows them. The vault is made with
  `VaultAuthoring.createVault` after the equipment step, so leaving before then leaves nothing.
  From then on the vault is complete, and a manual that fails to import doesn't change it. The
  nameplate reader is the one *Add this model* uses. Only what the user taps is added.
- **Who sees what:** a Solo phone with no vault offers **Set up your first vault**, **Add a vault**
  and **Reference vaults**. Without `ownVaults` it offers only **Reference vaults**. **Make a vault**
  on a licence-only phone opens the same setup, and is hidden where the licence has no `ownVaults`.
  The organisation's lock on the vault manager also covers setup and adding the first manual.
- **No manual yet:** `NoManualYet` covers only a vault made on the phone, while it has no manual,
  photographed manual or published learning. A manual search returns the short reply. The cloud and
  on-phone models are both told to give it, with no figure or code from memory. #1306 only told the
  model; the app now checks the reply too (see
  [The app checks no-manual replies](#the-app-checks-no-manual-replies-2026-12-01)). A row the
  technician wrote can still be given.
- **Starters:** they use the existing HVAC-R and General templates, with no procedures (decision 7).
- **Text:** the in-app purchase text and the importer's message now say starter and reference vaults.
- **Largest text sizes:** the vault's name grows to show all of it, and Return adds nothing to it. On
  the setup and *Add this model* screens, each photo button has its own row. At the accessibility
  sizes, these buttons and *Add manual* put the icon above the text (`WrappingRowLabel`).
  Screenshots showed two cut-off labels that the audit had missed, so check both.
- **Tests:** `SoloVaultSetupTests`, more cases in `JobVaultPolicyTests`, and `VaultSetupUITests`. The
  UI tests audit each setup step, the no-vault rows and Reference vaults at the largest text size.
  They excuse only the navigation bar's own buttons: from text size, and from contrast while disabled.
  VoiceOver has been audited, but not used by hand.
  Tests about jobs in a built-in vault now say the phone has added it
  (`EntitlementTestScope.showReferenceVaults`).

**Owed before the App Store release:** decision 6's review, and a review of every starter's safety
text by someone in each trade. The website, the vault guide and any App Store Connect text still say "bundled
vaults", and change with the release. P1's new text is translated
in #1312, but nobody who speaks those languages has checked it. **Also owed:** P3's checks.

#### The app checks no-manual replies (2026-12-01)

A prompt can't guarantee what a model says. So on an open job whose vault has no manual,
`NoManualReplyCheck` checks each sentence, whether or not the blind reply check is on. It uses Plan
[NA](NA-blind-reply-safety-check.md)'s hooks. Typed and spoken replies are checked before they're
accepted or spoken, and the transcript and the model's history get the corrected reply. Live voice
answers are stopped and corrected, but **their first words may already have played**.

- **Model and fault-code questions:** when the vault says nothing about the code or the model, the
  whole reply becomes one line. Questions back to the technician are kept, unless they contain an
  unsupported figure or code meaning. This catches answers with no figure in them, such as "low
  suction pressure".
- **Figures:** a number with a technical unit needs a source: the vault's files, the technician's
  statements or recorded readings, or an allowed app tool. A question is never a source, so "is it
  400 psi?" can't be answered "yes". The unit must match, except that "40 degrees" matches either
  °F or °C.
- **App tools:** a result counts only when every number that went in has a source. A number in the
  question may go in. Web searches and manual lookups never count.
- **Pictures:** when the model has one, it may say what a gauge or label shows. The app can't check
  that the picture shows it.
- **Still given:** general safety steps with no figures, the job and van stock, timers and the weather.
- **Hazard words:** they don't let an unsupported figure through. If the same sentence also tells a
  blind wearer that a way is safe or clear, Plan NA's rules decide, and they may let the sentence play.
- **Privacy:** the technician's statements and the tool results are kept in memory only, with limits.
  They're cleared when the job changes, and never saved, sent or logged by this check.

It catches only what it recognises. Figures in digits are checked in any language, as are the models
and codes in a question (one with no question mark is recognised only in English). Figures in words,
agreeing with a figure, the safety exception, code meanings in a reply, and descriptions of a picture
are recognised only in English. Once a record or app tool has run, a model or code question no longer
replaces the whole reply, but its figures and code meanings are still checked. Tests:
`NoManualReplyCheckTests` and `NoManualEvidenceTests`.

### P2 — Electrical and IT starters

New `TradeTemplate`s, with starter tests and questions for LW's vault check. The plan had each trade's
review first. The owner chose on 2026-12-01 to show them to TestFlight testers, so the reviews now come
before the App Store release.
Each trade can ship on its own. Tests on real manuals happen outside the repo, and no licensed text
goes into the repo or a PR.

#### P2 as built (2026-12-01)

- **Offered in setup and New Vault:** HVAC-R, Electrical, IT, then General.
- **What they hold:** general safety reminders, empty files, symptom headings and vault check
  questions. There are no procedures, figures, fault codes or regional rules. The built-in Electrical
  vault's example chain is left out because its numbers are invented, and so are IT's unreviewed
  runbooks and procedures.
- **Safety text:** every starter, including HVAC-R and General, now begins by saying its reminders are
  general and don't replace site rules, training or the law. Nothing says they have been reviewed.
  Existing vaults don't change.
- **Electrical:** a rating such as 400VAC isn't read as a model. The model is told never to talk
  anyone through work on live parts.
- **IT:** a hexadecimal error is a code and not a model. The model is told never to ask for, repeat
  or record a password, a key or any other secret. IT has no trade tiles.
- **Tests:** the licence package's `VaultAuthoringTests`, plus cases in `SoloVaultSetupTests`,
  `VaultAuthoringPureTests` and `NoManualReplyCheckTests`.
- **Checked after it merged** (2026-12-01, the code on `main` at `25bb21201`): 5,125 focused unit
  tests passed and 9 were skipped. Two failed, both in `MyManualsStoreKitCatalogTests`, which fail
  on that Mac and passed in CI for #1311. Also passed: the vault setup and authoring UI tests, the
  five contract scripts, the licence package's tests and a signed Release build, which wasn't
  installed. The six largest-text screenshots have no cut-off labels, and all four trades fit.

**Owed before the App Store release:** each trade's review, and a test on real manuals outside the repo.

### P3 — device pass (owed)

Use the [phone tests](../field-assist-vault-checks.md#part-1-phone-tests), which cover the list below
and the no-manual check, with the TestFlight build.


On phones, with invented company data:

- enrol a clean phone while its default vault is still downloading, and confirm the default without
  a second *Check for Updates*;
- set up a licence-only test phone by adding a vault on the phone, then make a vault on another;
- start by tap, voice and lens with no vault, one vault and several;
- update a Solo phone that used the fallback, and one with the one-time unlock;
- set up Solo from a nameplate and a manual, and answer a question from that manual;
- restart offline while the company's vault is still waiting.

Record which build and kind of phone each check used. Checks on display glasses stay owed until
they're done.

## Risks

- **The wrong kind of phone.** A company phone could show the built-in vaults, or a sole trader could
  miss the starter. The rules use only an enrolment, a verified licence code and a personal
  purchase, and licence-only phones offer both ways to start. Tests cover each kind, a lapse, an
  expired code with and without a personal purchase, and a company phone with a subscription.
- **A company default that never applies.** Storing the app's own pick would count as the person's
  choice. The policy can't write, and §4 uses the existing starting-value path.
- **Waiting forever.** A failed download, a changed vault ID or a removed vault could block work.
  `.waiting` always gives a reason. It clears when the company changes its default or the vault is no
  longer available, and the technician can choose another unless the company has locked it.
- **Losing something people paid for.** P0 leaves Solo vault lists alone, and P1's reference list
  comes with the starter. The one-time unlock has its own tests.
- **A starter that sounds like a manual.** Starters contain no model-specific facts or brand codes,
  and general guidance is labelled. Tests include questions the starter can't answer.
- **Missing a way to start a job.** The service check and the guard test cover new ones.

## Out of scope

- Changing what any licence or purchase unlocks, or lowering a signed code's tier.
- Sending vaults in a different way, or changing what the portal can assign.
- Deleting built-in vaults, technicians' edits or job records.
- Filling a starter with text from a manufacturer, a standard or a code book.
- Having a model write a starter's technical facts.
- A demo vault used as a default. Plan [FR](FR-fictional-example-vault.md) remains the public example.
- Automotive (LW P2) and the My Manuals subscription.
