# Plan ND — Company Settings from the Portal (the administrator sets them once, every phone that joins follows)

**Status:** 🚧 P0–P3 built 2026-11-24, and P4 (the phone and the portal) and P5 2026-11-25 (see
[As built](#as-built)), on the recommended answer to each of the 15 [decisions](#decisions-for-the-owner), which stay
the owner's to change. Owed: P6, the device pass, with its [checklist](#p6--the-device-pass-checklist-owed).
**Track:** Field Assist — fleet. The organisation profile, the licence portal, onboarding, Managed App
Configuration.
**Builds on:** Plan [CT](CT-org-configuration-profiles.md) (the signed profile, `SettingKey` and its directions,
the layered `ProfileApplier`, the daily renewal, the `ProfileIngress` seam and the `.managedConfig` source it
built for a reader it deferred), Plan [JS](JS-licence-sales-and-device-seats.md) (one customer, one profile, one
key for life; partner configuration through vendor presets; every change re-signs the profile; device seats),
Plan [LR](LR-company-vaults-from-the-portal.md) (the portal-to-phone path: a change in the portal raises a
generation, the phone picks it up on its next pass, never mid-job), Plan [LS](LS-activation-keys-that-work-at-once.md)
(the key works the moment it is handed over), Plan [HA](HA-settings-hub-and-org-lockdown.md) (locked is hidden
from the technician; only the organisation's credential opens the administrator view).
**Sits beside:** Plan [FT](FT-organisation-administration.md) and the Avenkin Office plans (a firm that runs its
own office binds phones there; nothing here changes that path).
**Service side:** the portal and the signer live in the private service repository. This plan carries only the
contract the phone reads and the rules an edit must pass, with a one-line outline of each service step.

**Addendum 2026-12-03 — typed values.** A preset could offer an editable setting only as a list of values the vendor
wrote in advance, so a company's own report recipients or support address, though editable in principle, could not be
set in the portal at all. `ProfilePreset.SettingOption.typed` lets a preset offer a setting typed: any value of its type
the contract accepts (`Contracts/company-settings.md`, *Typed values*). The contract now checks the shape of
`supportReportEmail` and `pilotReportRecipients` too (`typedWhenPhoneChecked`), so a typo is refused in the portal rather
than dropped on the phone. The service side (the text field, the core pin, a preset version offering the two keys typed)
is in the private repository.

---

## Trigger

The sales partner, 2026-11-24: the main customers will be companies, and their administrators will want to
manage settings across their employees' phones from one back-office portal. That also makes onboarding and
support easier: a support call that starts "go to Settings, then…" ends instead with "I've changed it, open the
app".

Today a company's profile already carries the AI provider and model, sealed company credentials, 64 settings
the app accepts, locked settings categories and company vaults. But it is built by the vendor or the partner
from a preset, and the company's own administrator cannot change a single value. When they want the report to
go to a new office address, they ask the partner, who asks the vendor.

## Outcome

- The company's administrator signs in to the portal, opens **Settings**, changes the report recipients and the
  pressure unit refrigeration answers start in, and presses **Publish**. The portal says *"Version 13 published. Phones pick it up
  the next time they're opened."*
- A technician opens the app 10 minutes later. The new recipients are in force. If they are on a job, the change
  waits for it to close, and *Managed by ⟨company⟩* says *"Company settings updated. They apply after this job."*
- The pressure unit changed from kPa to psi. Technicians who never touched it now get psi. One who had picked
  bar themselves keeps bar, and their *Managed by ⟨company⟩* page says *"You chose bar. The company default is
  now psi."* with **Use company default**.
- A new hire enters the company's key on day one. Their whole setup is: allow the permissions, pick ChatGPT or
  the on-device model (or nothing, if the company pinned one), and confirm the language the app speaks. Every
  other choice is the company's and is already made.
- A company on Jamf or Intune pushes the app with its profile in the app's managed configuration. Nobody types a
  key. The phone enrols on first launch, and the MDM console shows which profile version each phone is on.
- The administrator publishes a mistake and presses **Revert to version 12**. The portal re-signs version 12's
  settings as version 14, and phones follow it the same way.

## What exists, and what doesn't

**Exists (verified against `main` at 762a3fe11):**

- **`SettingKey`** (`OpenGlasses/Sources/Services/OrgProfile/SettingKey.swift`): 64 cases, each with one `kind`.
  `profileOwned(type)` is organisation identity with no user surface (report recipients, accent, experts, stock
  system, the job-signing public key, the technician's name and ID on a per-person enrolment).
  `ceiling(pinnedTo:)` / `stringCeiling` may only pin a flag one way (privacy filter on, agent mode off, job
  recording forbidden, and so on). `startingValue(type)` is written once and the person may change it (Field
  Assist on, default vault and mode, units, trades, accent, support address, pilot reports). Each key carries its
  own content check (`contentProblem`), deny by default.
- **`ConfigProfile`** (`ConfigProfile.swift`): `profileId`, `issued`, `leaseDays`, `licenceCode`, `aiModel`
  (provider and model, never a key), `edition`, `adminPasscode` / `adminCard`, `lockdown` (`open`, `lock`,
  `closedTools`), `officeAuthority`, sealed `credentials`, `companyVaults` (`catalog`, `generation`,
  `minAppBuild`), and `settings`. Decoded lossily: an unknown key is a named drop, never a refused profile. Older
  builds ignore a top-level field they do not know, which is how LR added `companyVaults` without a schema bump.
- **`ProfileApplier`**: pure, layered (managed configuration > profile > the person), ceilings as a final clamp,
  **clamp on read**, so the person's own value is never overwritten by an owned value or a ceiling.
- **`OrgProfileManager`**: `renewIfDue` runs at launch and on foreground, but fetches the profile at most once a
  day (`ProfileLease.renewalInterval`, 24 h) unless forced by *Check for Updates*. A verified copy of the same
  `profileId` is applied without asking (`renew(with:)`).
- **Starting values on renewal:** `writeStartingValues(onlyNewKeys: true)` writes **only keys the profile has
  never written** on this phone. So a changed default never reaches a phone that already had the old one. The
  record keeps `priorStartingValues` (the person's value before enrolment, for removal) and `wroteStartingKeys`,
  but not the value the profile last wrote, so the phone cannot tell "the person changed it" from "the company
  changed it".
- **No order between profile copies.** Renewal accepts any verified document with the same `profileId`. An older
  signed copy, served by a stale edge cache or replayed, is applied as a renewal: it renews the lease, and it can
  bring back settings, or a phone missing from `revokedEnrolmentIds`, that a newer copy had changed. Only the
  company vault catalog has a generation high-water mark (LR P0).
- **Onboarding** (`OnboardingView.swift`, `OrgFirstRun.swift`): welcome → provider → key → services →
  permissions → assistant name → add device → ready. When the profile names a model, `pageAfterWelcome` skips the
  provider and key pages. Nothing else changes on a managed phone. The app's language is the phone's
  (`Config.preferredLanguageCode` reads `Locale.current`), and the reply follows the voice
  (`ReplyLanguagePolicy`).
- **The contract mirror** (`Tools/LicenceIssuance/Sources/LicenceIssuance/ProfileContract.swift`):
  `ProfileContract.allowList` lists **24 of the 64 keys**, and `checkSetting` repeats only three of the app's
  content checks. No test compares it with `SettingKey`. A portal editor built on the contract today could offer
  only 24 settings and would let through values the phone then drops.
- **Managed App Configuration:** `ProfileSource.managedConfig`, `ProfileSource.managedConfigProfileKey =
  "orgProfile"`, `isLocallyRemovable == false`, the `ProfileIngress` protocol, and the managed layer in the
  applier all exist and are tested with a synthetic layer. **No reader**: CT deferred it on 2026-09-24 until a
  customer deploys internally.
- **Presets** (JS): vendor-authored and versioned. The partner picks among a preset's enumerated values, and the
  signer builds, re-validates and signs. The company's administrator has one portal action today, the one-time
  passcode setup link.

**Doesn't exist:**

1. Any way for the company's administrator to change a setting.
2. A profile generation, and a phone that refuses a copy older than the one in force.
3. A changed default reaching the phones that already had the old one.
4. Picking up a change sooner than the next day.
5. A managed first run shorter than the unmanaged one, beyond skipping the model pages.
6. The MDM reader.

## Design

### Who may edit what

Three hands, one signer. The vendor writes presets. The partner and the company's administrator choose values
within them. The signer re-validates every choice against the same contract the phone applies, and alone holds
the profile key.

The contract gains one table, **`ProfileContract.administratorEditable`**: every profile field and `SettingKey`
a company's administrator may set, each with its value rule. A preset can narrow it (offer fewer keys, fewer
values) and can never widen it. The partner edits the same set, so support can make the change for a customer
who asks.

| Group | Administrator may edit | Stays vendor-only |
|---|---|---|
| **Starting values** | All of them: Field Assist on, the default vault (among the company's own and the preset's), the default mode, refrigeration units, trades, accent, support address, pilot reports and their recipients | — |
| **Company-owned values** | Display name, report channel and recipients, transcript rules for reports, expert list and handover rules, customer report shows expert time, the locked accent, photographed-manual policy, manual search model, stock place and clinical flag, the stock system's on/off, connector, send-back and reason, Workiz on/off and field names | `organizationJobSigningKey` (a key: it decides which job files the phone trusts; it comes from the company's office or the vendor), `organizationToolDefinitionsMode` (an engineering setting) |
| **Per-person values** | Never company-wide | `technicianFullName`, `technicianDisplayName`, `technicianID`: these belong to a per-person enrolment (Plan FP P3), and a company-wide profile carrying them would name every technician after one person |
| **Ceilings** (`ceiling`, `stringCeiling`) | Not in the first cut ([decision 2](#decisions-for-the-owner)) | All of them, from the preset. They only subtract, and some protect the wearer or a bystander |
| **AI** | `aiModel` among the preset's allowed providers and models; `aiChoices` (below) | Any provider or base URL the preset does not list |
| **Lockdown** | `lockdown.open` / `lockdown.lock` among the preset's categories; the pinned-open categories (Accessibility, Look & Feel, Diagnostics, Assisting) never ([decision 3](#decisions-for-the-owner)) | `lockdown.closedTools` |
| **Everything else** | — | `edition`, `leaseDays`, `eraseAfterLapseDays`, `undeliveredEraseDays`, `licenceCode`, `officeAuthority`, `revokedEnrolmentIds` (seats are JS P2's), `vaultPack`, `skillPacks`, `keyId`, `profileId`. The passcode keeps its own setup link (JS) |

Credentials are not settings. The Workiz key, and the company's AI key if [decision 9](#decisions-for-the-owner) is
taken, keep the sealed-credential path they already use.

### An edit becomes a signed profile

The profile gains one optional top-level field:

```json
"profileGeneration": 13
```

- **It rises by at least one with every re-sign of a `profileId`**, whoever made the change (partner,
  administrator, vendor, a new licence code, a seat change that re-signs). It is never reused.
- **The phone stores the highest generation it has applied**, on `OrgEnrolmentRecord`
  (`profileGenerationHighWater`), and refuses a lower one: not applied, the lease not renewed, nothing written,
  logged as `staleProfile`. The same generation is a renewal with no settings change (the lease renews).
- **A profile with no generation** applies as today until the phone has applied one with a generation. After
  that, a copy without one is older by definition and is refused. Every profile the signer issues after P4
  carries one, so the rollback gap above closes.
- **Revert** is a new generation with an old generation's settings, never the old bytes served again.
- **Concurrent edits.** An edit names the generation it was made against. The signer refuses it if that is no
  longer the latest, and the portal shows what changed in between. The rest of the edit flow (sign-in, history,
  who changed what) is service-side.
- **The portal refuses what a phone would drop.** The signer runs the same content checks as `SettingKey`
  (shared fixtures, P0), so an administrator learns of a bad address in the portal, not from a drop on someone's
  phone (CT: "an organisation should find out here, not at enrolment"). Where a key is newer than some phones in
  the company, the portal says which build it needs, as it does for `companyVaults.minAppBuild`.

The contract goes into **`Contracts/company-settings.md`**, written for the service the way
`Contracts/company-vaults.md` is: the new fields, the generation rule, the administrator-editable table, the
refusals, the revalidation rule, and the conditional fetch below.

### The phone picks it up

**When** (`ProfileRefreshPolicy`, pure: last full fetch, last check, now, trigger → *skip*, *conditional*,
*full*):

- **On launch and every foreground, at most once per 15 minutes: a conditional fetch** of the profile's address
  with `If-None-Match: "<generation>"`. The host answers `304 Not Modified` when nothing changed, and the
  edge's off-host copy does the same. A `304` is unsigned, so it renews nothing and changes nothing. It only
  saves a download.
- **Once a day, a full fetch** (no `If-None-Match`), as today. A verified copy renews the lease.
- ***Check for Updates*** under *Managed by ⟨company⟩* is always a full fetch.
- A `200` with a newer generation is applied by the path below. LR's vault pass runs after it as it does now.

**What applies, and when** (`OrgProfileManager.renew(with:)` with two pure helpers):

- **`ProfileGenerationGate`**: stored high-water mark and incoming generation → *apply*, *same* or
  *refuse as stale*.
- **Between jobs.** With a job open, a newer generation is verified, stored as pending, and applied when the job
  closes ([decision 5](#decisions-for-the-owner)), as LR holds a vault update. A revocation still applies at once,
  and the lease renews from the verified fetch either way. The row says *"Company settings updated. They apply
  after this job."*
- **Owned values and ceilings** follow the profile at once (once between jobs). They are clamped on read, so
  the person's own value underneath is untouched and returns if the company stops setting it.

### A setting the person already changed

The record gains `lastWrittenStartingValues`: for each starting value, the value the profile last wrote on this
phone. **`StartingValueFollow`** (pure) decides each key on a renewal from (the profile's value now, the value it
last wrote, the value stored now):

| The profile | Stored now | Result |
|---|---|---|
| Same value as last time | anything | Nothing |
| A new value | equal to what the profile last wrote (the person never changed it) | Write the new value: **the default follows** |
| A new value | different from what the profile last wrote (the person chose) | **Keep the person's choice**, and list it on *Managed by ⟨company⟩*: *"You chose ⟨x⟩. The company default is now ⟨y⟩."* with **Use company default** |
| A new value | equal to the new value | Nothing to write; the key follows again from here |
| A key it never set before | absent (the person never set it) | Write it, record the prior as absent |
| A key it never set before | set by the person | Keep it, list it as above |
| No longer set | anything | Leave the current value; it is now simply the person's. Removing the profile still restores `priorStartingValues` |

The **first enrolment** is unchanged: every starting value is written, and priors are recorded for removal.

**Migration.** Records from before P1 have no `lastWrittenStartingValues`. For each key in
`wroteStartingKeys`, the stored profile's current value is taken as the value written. Where the stored value
differs from it, the key is treated as the person's choice, and kept.

A company that needs everyone on one value locks it, where the app has a locked form (the accent has both), and
the person's own choice comes back when the lock lifts. A default stays a default ([decision 4](#decisions-for-the-owner)).

### The minimum per-person setup on a managed phone

**`ManagedOnboardingPlan`** (pure: managed or not, `aiModel`, `aiChoices`, what is already granted, whether the
edition uses glasses → the pages in order) replaces `OrgFirstRun`'s page arithmetic:

1. **Welcome**, with *Set up with my company* (the key or the code), then the enrolment review. On a phone the
   MDM enrolled, the review is skipped (the device is the company's).
2. **Assistant**, only when the company did not pin a model. The profile's new **`aiChoices`** lists what a
   person may pick: `openai` (with an API key the company gives them) and `local` (the on-device model,
   downloaded now). Until 2026-12-29 this was `chatgpt`, a person's own sign-in, now for personal phones
   only (Plan [MH](MH-app-store-compliance-gaps.md) P3). The portal sets both for a new company. Absent, the page is today's full provider list, so
   existing profiles change nothing ([decision 8](#decisions-for-the-owner)). A pinned key provider with the key
   sealed in the profile ([decision 9](#decisions-for-the-owner)) asks nothing.
3. **Permissions**, as today: only the person can grant them, and no MDM can grant camera or microphone access
   to an app on iOS.
4. **Language**: one line, *"Avenkin speaks English, like your phone."* with **Change**, which opens the app's
   language in iOS Settings. Usually it is one tap on Continue. The company sets no language
   ([decision 10](#decisions-for-the-owner)).
5. **Glasses**, only when the edition uses them, and *Not now* ends it: Meta AI's approval cannot be given from a
   portal.
6. **Ready**.

The services page and the assistant-name page are not shown on a managed phone: connections are the company's,
and the assistant keeps its default name, which the person can change in Settings later.

### Managed App Configuration (the reader CT deferred)

**`ManagedConfigReading`** (pure) reads the dictionary iOS keeps at `com.apple.configuration.managed`:

| Key | Value | Meaning |
|---|---|---|
| `orgProfile` | the signed profile, or the HTTPS address it is hosted at (recommended) | The same signed document as every other path. CT's rule stands: **never raw settings**, one trust path, one verification |
| `activationKey` | the company's short key | Optional. Opens the sealed activation file, so the company's sealed credentials and manuals open without anyone typing the key ([decision 11](#decisions-for-the-owner)) |

Anything else in the dictionary is ignored and named once in the event log.

- **`ManagedConfigIngress`** is the third `ProfileIngress`. It reads at launch, on every foreground, and on
  `UserDefaults.didChangeNotification`, because an MDM can change it while the app runs (CT trap: "read managed
  config once at launch"). It hands over a delivery and nothing else, and verification and apply stay in one
  place.
- **Same company, two paths.** A phone enrolled by key whose MDM then delivers the same `profileId` keeps its
  enrolment, and its source becomes `.managedConfig`. A different company's profile is the precedence case CT
  already tests: the managed layer wins, and it is reported.
- **Renewal.** The address form renews like a link, with the generation rules above. An inline document has no
  address: its lease runs from each push, and the portal's MDM page says so.
- **Removal.** When `orgProfile` disappears, the phone leaves the company only after the key has been absent at
  two reads at least 10 minutes apart, or across a relaunch ([decision 12](#decisions-for-the-owner)), so one empty
  read during an MDM sync does not erase a fleet's manuals. Leaving then runs CT PR 4's owner removal (records
  delivered first). *Remove Profile* is still not offered on the phone.
- **Feedback to the MDM** ([decision 13](#decisions-for-the-owner)): the app writes `profileId`,
  `profileGeneration`, `enrolmentState` and its build to `com.apple.feedback.managed`, so the company's own MDM
  console shows which version each phone is on. Nothing goes to the vendor.
- **For MDM administrators**, `Contracts/company-settings.md` carries the dictionary and an AppConfig-style
  key list. The portal's MDM page gives the values to paste.

### What the administrator sees (service side, outlined)

A **Settings** page grouped like the phone's own Settings, showing only what the preset and the
administrator-editable table allow, each value with the preset's choices. **Publish** re-signs with the next
generation. **History** lists generations with when, what changed and by whom (kept in the service, never sent to
a phone). **Revert** to any earlier generation. **Preview** shows what a phone will show on its *Managed by
⟨company⟩* page, and what an older build will drop. If [decision 14](#decisions-for-the-owner) is taken, it also
shows *"7 of 9 phones on version 13"*.

## Phases

One PR each, headless first. The phone's P1 does nothing visible until the service's P4 issues a profile with a
generation, and the P0 contract is what the service builds against.

- **P0 — the contract and the pure core (headless).**
  - `ProfileContract.allowList` brought to parity with `SettingKey` (all 64 keys, `stringCeiling` included),
    and a test in the app's bundle that fails on any key, kind or direction that differs.
  - The content checks as a shared fixture table (key, value, accepted?) run against both `SettingKey.contentProblem`
    and `ProfileContract.checkSetting`, as `OrgCredentialTests` pins the seal.
  - `ProfileContract.administratorEditable`, with tests that it is a subset of the allow-list and excludes every
    ceiling, every `technician*` key, `organizationJobSigningKey` and every vendor-only field.
  - `profileGeneration` and `aiChoices` on `ConfigProfile` and `ProfileContract.Document` (omitted when nil, so a
    profile without them is the bytes it was).
  - `ProfileGenerationGate`, `StartingValueFollow`, `ProfileRefreshPolicy`, `ManagedOnboardingPlan`,
    `ManagedConfigReading`.
  - `Contracts/company-settings.md`.

  **Exit:** the tests above; every row of the follow table; stale, equal, missing and newer generations; a
  profile fixture with and without the new fields applying identically otherwise.
- **P1 — the phone follows.** `renew(with:)` through the gate and the follow rule; the high-water mark and
  `lastWrittenStartingValues` on the record, with the migration; the conditional foreground fetch; the pending
  generation held for an open job; the *Managed by ⟨company⟩* rows (version and date, *apply after this job*,
  each kept choice with **Use company default**); the event log (`staleProfile`, `notModified`, `heldForJob`).
  **Exit:** the manager's existing seams with an in-memory fetch: v12 → v13 with a default changed (untouched
  phone follows, changed phone keeps), v13 → v12 replayed (refused, lease not renewed), v14 mid-job (held, then
  applied), a `304` (nothing renewed).
- **P2 — the short first run.** `ManagedOnboardingPlan` wired into `OnboardingView`; the assistant page offering
  `aiChoices`; the language line; the sealed AI key if [decision 9](#decisions-for-the-owner) is taken.
  **Exit:** a UI test from a fresh install to Ready on a managed fixture.
- **P3 — the MDM reader.** `ManagedConfigIngress`, the observation, the activation key, the removal rule, the
  feedback dictionary, and the in-app privacy line about the feedback in the same PR. **Exit:** a synthetic
  managed dictionary through enrol, change, empty-once (nothing happens), absent twice (leaves), and another
  company's profile under management.
- **P4 — the portal (private repository, outlined).** The administrator's Settings page, Publish, History,
  Revert, Preview, the generation on every re-sign, the `ETag` / `304` on the profile address and its edge copy,
  the MDM page. If [decision 14](#decisions-for-the-owner) is taken, the app sends its applied generation on the seat
  check-in, with the privacy manifest and in-app copy in the same PR.
- **P5 — catalog sync** for the new strings (the *Managed by* rows, the onboarding pages).
- **P6 — device pass.** Two phones on the same company: publish a change, foreground within 15 minutes, check it
  follows on one and is kept on the one whose person changed it; publish mid-job; revert; a new hire from a
  fresh install, timed; one device enrolled from an MDM trial with the address form, then the key removed in the
  console.

## Decisions for the owner

1. **Who edits.** *Recommended:* the company's administrator edits within the preset, narrowed by
   `administratorEditable`. The partner can edit the same set on the company's behalf. The vendor alone writes
   presets, ceilings, the edition and anything that is a key.
2. **Ceilings in the administrator's hands.** *Recommended:* not in the first cut. Later, only the
   *organisation policy* group (customer sign-off required, job recording forbidden, van stock off, add-on
   limits, table checks), as tighten-only switches the preset offers. Switching one off returns to the preset's
   own state, never further. The capability ceilings (privacy filter, AI cue, interpreter, replay, dictation,
   notes, private conversations, agent mode, remote invoke, MCP) stay vendor-only.
3. **Locked categories.** *Recommended:* the administrator may open or lock settings categories among the
   preset's, never the pinned-open four. Closing individual tools stays vendor-only.
4. **A changed default.** *Recommended:* it reaches everyone who never touched it, and a person's own choice is
   kept and shown with **Use company default**. Alternatives: never re-write (today, so edits reach only new
   phones), or always overwrite (a default that behaves like a lock and silently undoes people's choices).
5. **Mid-job.** *Recommended:* a whole new generation waits for an open job to close, one rule matching LR. A
   revocation does not wait, and the lease renews either way.
6. **How soon.** *Recommended:* a conditional fetch on launch and foreground, at most every 15 minutes, plus
   today's daily full fetch. Alternatives: daily only (today; an edit can take a day), or push (needs device
   tokens, which are a new disclosed identifier, and a push service).
7. **Generation or date.** *Recommended:* an integer `profileGeneration`, rising with every re-sign, with
   rollback refused. `issued` stays as it is. An integer is what the portal shows ("version 13"), and it does not
   depend on the signer's clock.
8. **Assistant choice on a managed phone.** *Recommended:* the new `aiChoices`, set to ChatGPT and the on-device
   model for every new company. Absent means today's full list, so no existing profile changes. Other providers
   stay reachable in an administrator session. *Changed 2026-12-29:* OpenAI by API key takes the place of ChatGPT
   here; the ChatGPT sign-in is for personal phones only.
9. **The company's AI key in the profile.** *Recommended:* yes, as the company's choice: a pinned key provider's
   key travels sealed under the company secret, as the Workiz key already does. The review says the company
   supplies the key, and the person types nothing. Without it, every phone on a pinned key provider still needs
   the key typed once.
10. **Language.** *Recommended:* no company setting. The app speaks the phone's language. The first run shows it
    in one line with **Change** (the app's language in iOS Settings).
11. **MDM.** *Recommended:* build the reader now (P3), with the address form recommended to MDM administrators,
    and accept `activationKey` as the one key beside `orgProfile`. It is the same short key a person would type,
    and it lives in the company's own MDM.
12. **MDM removal.** *Recommended:* leave the company only after `orgProfile` is absent at two reads at least 10
    minutes apart, or across a relaunch. One empty read erases nothing.
13. **MDM feedback.** *Recommended:* yes. The profile version, enrolment state and build go to the company's own
    MDM console, never the vendor, with one line in the in-app privacy copy.
14. **Fleet view.** *Recommended:* yes, after P1. The applied generation rides the existing seat check-in, so the
    portal shows who is on the latest version, disclosed in the privacy manifest and in-app copy in the same PR.
15. **Revert.** *Recommended:* revert re-signs the old settings as a new generation, so no phone ever has to
    accept an older generation.

## Traps

| Trap | Consequence |
|---|---|
| Re-serving an older generation's bytes for a revert | every phone refuses it as stale, or, without the gate, any stale copy can undo a newer policy and a revocation |
| Treating a `304` as a renewal | an unsigned answer extends the lease; only a verified copy renews |
| Comparing the stored value with the app default, not with what the profile last wrote, to decide whether the person changed it | a person who chose the app default is overwritten, and a person who never touched a key the company set is "kept" forever |
| Re-writing a company-owned value or ceiling into `UserDefaults` | breaks clamp-on-read: the person's own value is lost, and removal has nothing to restore |
| A company-wide profile carrying `technicianFullName` or `technicianID` | every phone in the company names its wearer after one person |
| An editor built on a contract allow-list that has drifted from `SettingKey` | the portal offers settings the phone drops, or misses ones it takes; the parity test is the only guard |
| Raw settings in the managed dictionary | a second, unsigned trust path beside the signed one (CT trap, unchanged) |
| Leaving the company on one empty managed-configuration read | an MDM sync hiccup erases a fleet's manuals |
| Applying a new generation under an open job | a technician's report route or sign-off rule changes mid-job |

## As built

### P0 and P1 (2026-11-24)

**The contract** (`Tools/LicenceIssuance/Sources/LicenceIssuance/ProfileContract.swift`):
- `allowList` now lists all 64 `SettingKey`s with their kind and direction, `stringCeiling:office` included
  (it listed 24). `ProfileContractParityTests` in the app's bundle fails on any key, kind or direction that
  differs, and on any of the contract's mirrored enumerations (delivery channels, tool-definition modes,
  transcript rules, stock places, connectors and reasons, manual search models, trades) that differs from
  the app's own type.
- `contentProblem` mirrors the app's value rules for every key outside `phoneCheckedSettings` (the expert
  list, the technician's name and ID, the default vault, the support and pilot addresses), and is at least as
  strict. A table of values in the parity tests holds it to the property that matters: the contract never
  accepts a value the phone's `ProfileApplier` drops. `checkSetting` runs it, so presets and the existing
  `make-org-profile` path get the same refusals.
- `administratorEditableSettings` (every starting value and the company's own values),
  `administratorEditableFields` (`aiModel`, `aiChoices`, `lockdown.open`, `lockdown.lock`) and
  `checkAdministratorEdit(from:to:)`, which names the first vendor-only field or key an edit changes.
- `profileGeneration` and `aiChoices` on `Input` and `Document`, omitted when nil; `nextGeneration(after:)`;
  `checkAIChoices` (non-empty, no repeats, only `openai`, `local`, `appleOnDevice` and the retired `chatgpt`, never beside `aiModel`).
- [`Contracts/company-settings.md`](../../Contracts/company-settings.md) for the service, linked from the
  contracts README.

**The phone** (`OpenGlasses/Sources/Services/OrgProfile/`):
- `ConfigProfile.profileGeneration` and `aiChoices` (lossy, like `credentials`).
- Pure: `ProfileGenerationGate`, `StartingValueFollow` (with the migration and `keptChoices`),
  `ProfileRefreshPolicy` and `ProfileConditionalFetch`, `ManagedOnboardingPlan`, `ManagedConfigReading` and
  `ManagedConfigAbsence`. The last two and the onboarding plan are not wired yet (P2, P3).
- `OrgEnrolmentRecord` gains `profileGenerationHighWater`, `lastWrittenStartingValues`, `heldProfileDocument`
  and `lastConditionalCheck`.
- `OrgProfileManager`: enrolment records the generation and the values it wrote, and a re-scanned older copy of
  the profile in force is refused (`Refusal.staleProfile`). `renewProfileIfDue` asks `ProfileRefreshPolicy`:
  the daily full fetch as before, and between them a conditional fetch through a new seam,
  `OrgEnrolmentService.boundedConditionalFetch` (the hardened client's one-hop `send` with `If-None-Match`).
  A stale copy is refused before anything in it is read, revocations included, and renews nothing. A newer
  generation with a job open is held and the lease renews from it; `applyHeldProfileIfFree` applies it on the
  next pass or when the job closes (`observeJobs`). `renew(with:)` runs `StartingValueFollow` instead of
  writing only new keys. `keptChoices` and `useCompanyDefault(_:)` back the page.
- The organisation's page (`OrgProfileViews.swift`): *"Company settings updated. They apply after this job."*,
  a *Your own choices* section with **Use company default** on each, and *Company settings version N*.
- `PrivacyLog` channel `companyProfile` with `staleRefused`, `notModified` and `held`. The only field is the
  generation number.

**Not done in P0 and P1:** the P2 pages (built next, below), the P3 reader, the service (P4), the strings in the catalog (P5: the stale
refusal, the held notice, the *Your own choices* section, its footer and button, the version line, the kept
choice line and its on / off / none words), and the device pass (P6).

### P2 (2026-11-24)

**The first run follows a route.** `OnboardingFlow.route(managed:)` is the page order, and the view walks it
(`advance(from:)`, `page(before:in:)`), replacing `OrgFirstRun`'s page arithmetic (`pageAfterWelcome`,
`pageBefore` and the two page constants are gone). A phone nobody manages walks `unmanagedRoute`, the eight pages
it always had, so its header still says *Page n of 8*. A managed phone walks `ManagedOnboardingPlan.pages`:
Welcome; the provider and connect pages only when the company pinned no model; Permissions; the new Language
page; *Add a device* only when this copy offers glasses; Ready. No services page and no assistant-name page. The
dots and *Page n of m* count the route, and the route is read live, so it changes under the welcome page the
moment *Set up with my company* puts a profile in force.

**The assistant page offers the company's choices.** With `aiChoices` and no pinned model the provider page is
*Choose your assistant — Your company offers these.*, listing only `ManagedOnboardingPlan.offered`: the
on-device model only where it can be downloaded, Apple Intelligence only where it runs. Nothing this phone can
offer falls back to the full list rather than a page with nothing to pick. The connect page that follows is
the existing one (the OpenAI key, or the model download).

**The language line** (decision 10): `OnboardingLanguage.line` names the app's language in itself (*English*,
*Deutsch*) and says *like your phone* only when the app speaks the phone's first language. **Change** opens the
app's page in iOS Settings, where its language is chosen.

**The company's AI key** (decision 9): a profile may seal the key for the provider `aiModel` pins, as
`credentials.aiModel`, under the company secret, exactly as the Workiz key travels. `ProfileContract` accepts the
name and refuses it without a pinned provider that takes a key (`checkSealedModelKey`). On the phone
`reconcileModel` opens it (`OrgCredentialSeal.modelKey`, through the `sealedModelKey` seam), runs the same format
check as a typed key, and installs the organisation's model with it, or replaces the key in the model already
installed. `OrgEnrolmentService.confirm` runs the model step again (`reconcileOrganizationModel`) once an
activation key's secret is kept, so nobody types the key. A phone set up from a link holds no secret and asks for
the key as before. A profile that stops sealing a key leaves the one in place until removal. The review says
*Your company supplies the AI model's key*.

**Tests:** `ManagedOnboardingRouteTests` (routes, back and forward, the offered choices, the language line),
four sealed-key cases in `OrgAIModelTests`, one in the contract package, and `ManagedOnboardingUITests`, a walk
from a fresh install to Ready on a managed fixture (`-OGUITestManagedOnboarding`, Debug only). A profile is
signed by a key the app cannot hold, so the fixture supplies only the route's inputs and no enrolment is faked;
every page is the shipping one. The new UI test is in the `conversation-setup` group of
`Scripts/accessibility-groups.py`, beside the onboarding audit.

**Strings owed to the catalog (P5):** *Choose your assistant*, *Your company offers these.*, *On this iPhone*, the
three choice details, *Language*, *Avenkin speaks …, like your phone.* and its plain form, *Change* and its hint,
and the review's sealed-key footer.

### P3 (2026-11-24)

**The reader** (`ManagedConfigIngress.swift`). `ManagedConfigIngress`, the third `ProfileIngress` (the protocol is
now main-actor), reads `com.apple.configuration.managed` at launch, on every foreground, and on
`UserDefaults.didChangeNotification` when the dictionary itself changed (the app writes defaults all the time, so
an unchanged dictionary hands nothing over). It hands each `ManagedConfigReading` to `ManagedConfigEnrolment`,
started from `AppState` beside the profile's renewal.

**What a delivery does** (`OrgProfileManager.receiveManagedDelivery`). An MDM's profile applies with no review
sheet: device management is the company's decision for the phone. It goes through the same verification and
apply as every other path.
- An address already in force is not fetched again; it renews like a link. An inline document already in
  force does nothing. A new inline document renews the lease, so the inline lease runs from each push.
- The same company's profile keeps the enrolment in force, whatever path made it, and its source becomes
  `.managedConfig` (`OrgEnrolmentRecord.source` is now a `var`). It then renews like a fetched copy: the
  generation gate, the hold for an open job, and the follow rule.
- Another company's profile wins as a move. The one in force is left first, and the log reports it
  (`managedMoved`). An MDM may also move its own phone to another company. Every other path still refuses a
  device-managed phone (`managedByDevice`), and *Remove Profile* still does too.

**The activation key** (decision 11). When the phone holds no company secret, the key is looked up once per
reading. Its licence goes into a new enrolment as the entered licence, so a different company's key is refused
there. The secret is kept only if `acceptsCompanySecret(forLicence:)` finds the same licensee as the company in
force. The sealed credentials and the AI key then open without anyone typing the key. If the lookup fails
offline, it is tried again at the next read.

**Removal** (decision 12). `ManagedConfigAbsence` is stored at `managedConfigAbsence`. One empty read records
the time and the launch. The phone leaves (`leaveDeviceManagement`, which is the owner's removal, records
delivered first) only at a read 10 minutes later or in another launch. An `orgProfile` that is present but
unreadable is not absence, and an empty dictionary never removes a profile that a person enrolled.

**Feedback** (decision 13). `ManagedConfigFeedback` writes `profileId`, `profileGeneration`, `enrolmentState`
(`notEnrolled`, `enrolled`, `waitingForJob`, `awaitingModelKey`, `lapsed`, `revoked`, `notVerified`) and `build`
to `com.apple.feedback.managed`. It writes only on a phone an MDM configures or configured, and only when the
values changed, since a write is itself a change notification. Both Privacy footers in Settings say what is
sent and that it goes only to the company's MDM; `TelemetryOptOutGuardTests` holds both footers to it. The
data-store registry's organisation record names the two new stores.

**Log.** The `companyProfile` channel adds `managedEnrolled`, `managedRenewed`, `managedMoved`, `managedAbsent`,
`managedLeft`, `managedIgnoredKeys` (a count, never the names), `managedUnreadable`, `managedFetchFailed` and
`managedRefused`, each with a closed vocabulary in `operation`.

**Tests:** `ManagedConfigIngressTests` covers:
- an address that enrols and is not fetched again;
- the feedback, written only when it changes, and none on a phone no MDM configures;
- an inline change, then an older copy refused;
- a key enrolment that keeps its id when the MDM delivers the same company;
- a generation held for a job;
- one empty read, then two reads 10 minutes apart, which leave;
- absence across a relaunch;
- a profile that comes back, which resets the clock;
- an unreadable value, which is not absence;
- a person's enrolment, which an empty dictionary never removes;
- another company under management, which wins;
- the MDM moving its own phone;
- other paths, still refused;
- an activation key, kept for the same company only;
- ignored keys;
- the ingress handing over a reading only when the dictionary changed.

**Strings owed to the catalog (P5):** the Privacy footer's new sentence (both footers).

### P4, the phone half (2026-11-25)

[Decision 14](#decisions-for-the-owner), the fleet view. The seat renewal carries `profileGeneration`, the highest
settings generation the phone has applied (`OrgEnrolmentRecord.profileGenerationHighWater`), beside the installed
vaults. It is absent on a phone that has applied none, so that renewal is the bytes it was. A request too large
for its vaults drops the vaults, never the version.

- **Licence core.** `SeatRenewRequest` and `SeatRecord` gain the optional field. `SeatPolicy.renew` keeps a
  reported version on the granted seat and ignores a negative one, and a renewal without one keeps the last.
  `SeatPolicy.fleetGenerations` counts held seats by version for *"7 of 9 phones on version 13"*. The claim
  carries none.
- **Disclosure, in the same PR.** The privacy manifest's header and its DeviceID comment, both Privacy footers'
  seat sentence, and `TelemetryOptOutGuardTests`.
- **Contract.** `Contracts/company-settings.md`, *The fleet view*.

**Tests:** in the core, the bytes with and without the field, an older renewal decoding with none, the seat
keeping, replacing and ignoring a version, and the fleet count (a freed seat is not counted; one that never
reported is held). In the app, `DeviceSeatTests` (the renewal reports the applied version and the service keeps
it; a later renewal without one keeps it) and `CompanyVaultSeatContractTests` (the core's bytes, a negative
version dropped, the version kept when the vaults are dropped for size).

**Strings owed to the catalog (P5):** the Privacy footer's seat sentence, now naming the settings version (both
footers).

### P4, the portal (2026-11-25)

Built in the private repository, against this contract (`core.lock` at the commit that carries the seat
renewal's version):
- the administrator's Settings page, within the preset and `administratorEditable`;
- Publish, which re-signs with the next generation and refuses an edit made against an older one;
- History, and Revert as a new generation;
- Preview;
- `ETag` / `304` on the profile address and its edge copy;
- the MDM page, and the fleet line (*"N of M phones on version G"*).

### P5 (2026-11-25)

A catalog sync, add-only: the 26 keys P1–P4 owed, in the 13 complete languages, so no language drops under the
guard's floor. They are:
- the stale refusal and the held notice;
- *Your own choices*, its footer, **Use company default** and the version line;
- the kept-choice line and its *on* / *off* words;
- the stock-system setting names the kept-choice list shows;
- the managed first run's assistant page, its three choice details and the language line with *Change*'s hint;
- the review's sealed-key footer;
- both Privacy footers as they now read, with the settings version on the seat check and the sentence for a
  phone under MDM.

The phone-only footer is compiled only in that build, so the harvest could not see it; it was added by hand in
the same shape. The extension catalogs needed nothing.

### P6 — the device pass (checklist, owed)

It needs two iPhones on one test company, the portal (P4's service half live), and for the last part an MDM
trial (any vendor that does Managed App Configuration). The Developer panel and the support report show the
`companyProfile` events. Times are wall-clock.

1. **Follow a default.** Enrol both phones on one test company at version N. On phone B, change one starting
   value (e.g. units). In the portal, change that default and one company-owned value, then **Publish**
   (version N+1). Foreground both phones within 15 minutes.
   - Phone A follows both values.
   - Phone B keeps its own value, lists it under *Your own choices* with **Use company default**, and follows
     the company-owned one.
   - Both show *Company settings version N+1*.
   - A second foreground inside 15 minutes makes no request.
   - The next one is a `304` (`notModified`), and nothing renews.
2. **Mid-job.** Open a job on phone A, then publish N+2.
   - The phone shows *They apply after this job*.
   - Nothing changes until the job closes; then N+2 applies.
   - The lease renewed at once.
3. **Revert.** Revert to N in the portal.
   - Both phones receive N+3 carrying N's settings. No phone is ever handed an older version.
   - Replaying N's bytes by hand (the URL served earlier) is refused (`staleRefused`).
4. **Fleet view.** After both phones' next seat renewal, the company page reads *2 of 2 phones on version
   N+3*.
5. **New hire.** Erase phone B, install fresh, and scan the company's code. Time from first launch to Ready.
   - The pages are welcome, the company's assistant choices, permissions, the language line, and glasses if
     this copy has them.
   - There is no services page and no assistant-name page.
6. **MDM.** Enrol phone B in the MDM trial and push the app with `orgProfile` (the address form) and
   `activationKey`.
   - The phone enrols with no review sheet, and *Remove* is not offered.
   - The MDM console's feedback shows profileId, profileGeneration, enrolmentState and build.
   - Remove the key in the console. The first empty read changes nothing (`managedAbsent`). After 10 minutes,
     or a relaunch, the phone leaves (`managedLeft`), and its session logs and unsent reports reach the company
     first.
7. **Field reports to note.** Note anything the simulator could not show: the feedback dictionary's refresh
   in the console, and how long the MDM takes to deliver a changed dictionary.
