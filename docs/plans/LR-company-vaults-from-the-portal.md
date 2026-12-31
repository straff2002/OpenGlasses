# Plan LR — Company Vaults from the Portal (upload once, every phone has it, updates arrive by themselves)

**Status:** 🔨 P0, P1 and P2 built and merged 2026-11-13 (PR 1039), with the shared wire contract in
`Tools/LicenceIssuance` and [Contracts/company-vaults.md](../../Contracts/company-vaults.md) — see
[As built](#as-built); the strings synced in PR 1048. The service's first phase is built and deployed (private
repository); its go-live on the host is owed, then the P3 device pass. 2026-11-14: a newly bound phone starts
the vaults the moment the profile is applied, and every foreground re-reads the vault list, so an upload
arrives without waiting for the daily profile renewal. 2026-11-18, from a tester's first device run (a
company's manuals never arrived on an iPad, and the report could not say why): the pass now writes its steps to
the app's event log (`[transfer] channel=companyVault`, names fingerprinted, failures by case and HTTP status),
and an answer says why a listed manual is not on the phone — held for the open job, waiting for Wi-Fi or space,
or a failed download — instead of always "still downloading". 2026-11-18, from that log: no company manual
could be laid into its vault on any phone or iPad. The containment check standardised the re-lay folder under
`/private/var/…/tmp` as `/var/…` and the manual not yet copied into it as `/private/var/…`, so every manual was
refused as `missingFile`; it is now decided from the path's own components. And the hardened HTTP client
refused any response whose first read brought the headers with more than 32 KB of body as `badResponse`; only
the headers count against that limit now. All five
[decisions](#decisions-for-the-owner) taken 2026-11-13: decision 1 (manuals may be uploaded, with size limits) while
drafting, decisions 2–5 as recommended.
**Track:** Field Assist — fleet. The organisation profile, vault packs, manuals.
**Builds on:** Plan [CT](CT-org-configuration-profiles.md) (the signed profile, the daily renewal, *Managed by
⟨org⟩*, pack at enrolment), Plan [EG](EG-vault-packs.md) (signed packs, the catalog fetch/verify/install path,
the baseline re-push that keeps the technician's overlay), Plan [JS](JS-licence-sales-and-device-seats.md)
(the vendor-run service, one profile per company, the sealed activation file and its company secret, device
seats), Plan [FS](FS-subscriber-vaults-and-vault-links.md) (archive limits, staging, review-before-install).
**Sits beside:** Plan [HO](HO-office-delivery-phone-half.md) (manuals from Avenkin Office, for a firm that runs
one), Plan [FN](FN-vault-manual-removal.md) (removing a manual), Plan [HK](HK-controlled-document-revisions.md)
(document revisions).
**Service side:** planned in the private service repository; this plan carries only the contract the phone
reads.

---

## Trigger

A partner running pilots with technicians in other cities: installing and updating vaults on every phone by
hand is the bottleneck, and it is the customer's first impression. Taking a technician's phone to set it up,
or sending instructions to work through, makes the app feel complicated before it has shown its value. The
ask: upload a vault to the portal, assign it to a company, and have the phones download it and pick up each
new version by themselves. The partner, or the customer, may upload the company's own manuals too.

## Outcome

- A technician in another city enters the company's activation key once (or scans its code). Every vault the
  company has, with its manuals, arrives on the phone. Nobody touches the phone after that.
- The partner uploads version 4 of a vault on Tuesday morning. Each phone has it by its next profile check
  (launch, coming to the foreground, or daily). *Check for Updates* under *Managed by ⟨org⟩* fetches it now.
- A technician is on a job when version 4 lands → nothing changes under them. The update installs when the job
  closes, and the row says so: *"Version 4 ready — installs after this job."*
- The technician's own edits and notes on that vault survive the update (EG's baseline re-push, unchanged).
- A 60 MB wiring manual is added to a vault → phones download just that file, on Wi-Fi by default. The vault
  works in the meantime, and an answer that would have cited that manual says it is still downloading.
- The partner removes a vault from the company → it leaves each phone after the current job, with a notice.
- The licence lapses → the company's vaults lock and nothing is deleted (CT/JS, unchanged). The technician
  leaves the firm → they are erased with the rest of the firm's packs (CT PR 4, unchanged).
- *Managed by ⟨org⟩* lists each company vault: name, version, when it updated, and any failure by name
  (*"Not enough space for the Lennox manuals: 420 MB needed"*), retried at launch and foreground.

## What exists, and what doesn't

**Exists (verified against `main` at ed0d3ac66):**
- `ConfigProfile.vaultPack: VaultPackReference?` (`packId`, `documentsSource`), set from the portal by choosing
  among a vendor preset's packs. `OrgProfileManager` installs it at enrolment through `OrgPackInstaller`,
  holding back the default vault and the Field Assist switch until it lands, and reinstalls it after a lapse
  erasure.
- `OrgPackInstaller.install(packId:)` reads the one public signed catalog (`Config.vaultPackCatalogURL`) and
  **returns at once if any version of that pack is installed**. Nothing ever updates an org pack.
- `VaultPackCatalogService` takes the catalog URL and the public key as parameters. `install(_:)` downloads,
  checks the catalog's sha256, verifies the pack signature over every file, runs the structural checks and
  hands the pack to `VaultImporter`. `VaultPackRowState` already resolves *update available* from
  `installedVersion` vs the entry's `version`, but only for a tap on the Vault Packs screen.
- `VaultPackCatalogEntry` has `version`, `minAppBuild`, `sizeBytes`, `sha256`, `packSignature`.
- `OrgProfileManager.renewIfDue(force:)` runs at launch, on foreground, daily and on *Check for Renewal*.
  `seams.activeJobId()` already tells it whether a job is open (the lease's mid-job grace uses it).
- `OrgCredentialSeal`: AES-GCM under HKDF-SHA256 of the company secret, which reaches the phone only inside
  the sealed activation file. The Workiz key already travels this way in a public profile.
- Size caps today: a pack entry ≤ 20 MB (`VaultPack.maxEntryBytes`), a link archive ≤ 250 MB
  (`Config.vaultLinkMaxBytes`), with entries ≤ 96 MB; a PDF ≤ 128 MiB (`CapturedManualContract.maximumPDFBytes`);
  a Word manual ≤ 100 MB and its text copy ≤ 20 MB (`ManualFileUpload`).

**Doesn't exist:**
1. A company-owned vault. A profile can only name a pack in the vendor's public catalog, which lists none.
2. Updates. Nothing compares the installed version with the catalog, outside a tap on Vault Packs.
3. More than one vault per company: `vaultPack` is singular.
4. Manuals delivered to a phone. EG packs never carry OEM manuals by design, and the 20 MB entry cap would
   refuse most PDFs anyway.
5. Any way for the partner to see which phones have which version.

## Design

### The contract

The profile gains one optional field, a pointer and never content:

```json
"companyVaults": { "catalog": "https://…/c/<opaque>/vaults.json", "generation": 7, "minAppBuild": 680 }
```

`generation` rises with every change the partner makes. As drafted, the phone fetched the catalog only when the
generation was above the one it had applied, so the daily check cost one profile fetch. Since 2026-11-14 it reads
the catalog on every foreground as well (see As built).

The **company vault catalog** is signed by the vendor's pack-catalog key (the same verification as EG's, with a
different document type) and is bound to one company. It authenticates `profileId` and `generation`, so one
company's catalog cannot be served to another and an older catalog cannot be replayed. It lists:

- **vaults**: `id`, `vaultId`, `version`, `name`, `sizeBytes`, `downloadURL`, `sha256`, `packSignature`,
  `minAppBuild`. This is an EG pack in every byte (core files only, no manuals), so `VaultPackCatalogService`
  installs it unchanged.
- **manuals**: `vaultId`, `fileName`, `revision` (content hash), `sizeBytes`, `sealedSha256`, `downloadURL`,
  `kind` (pdf / docx / md). One row per file, so adding or changing a manual moves only that file.

Manual files are **sealed** with the company secret (`OrgCredentialSeal`'s construction, a new info string,
chunked so a 128 MB file never sits in memory twice). The catalog and the profile are as public as the profile
is today. A manual is useless to anyone without the activation file.

Older builds ignore `companyVaults`. The service never writes the old `vaultPack` field for a company vault, and
the portal shows the `minAppBuild` the company's phones need.

### On the phone

- **`CompanyVaultPlan`** (pure): installed state + the verified catalog + whether a job is open + the network
  + free space → a list of steps: *install*, *update*, *remove*, *download manual*, *remove manual*, *wait for
  the job*, *wait for Wi-Fi*, *not enough space (bytes)*. Every decision is in here and tested headless.
- **The renewal pass** runs the plan after a successful profile renewal, and on *Check for Updates*. Vaults
  first (small, any network), then manuals. Each manual downloads into protected staging, is checked against
  `sealedSha256`, unsealed, checked against `revision`, and handed to the existing manual import, which indexes
  it on the phone. Failures are named on the vault's row and retried at launch and foreground, as
  `packInstallError` is today.
- **Never mid-job.** An update or removal that would change a vault while `activeJobId` is set waits. A *new*
  vault, or a new manual in a vault the job isn't using, may install during a job.
- **Wi-Fi for manuals** by default ([decision 3](#decisions-for-the-owner)). A *Download now* on the row uses
  cellular once. The company's *Manuals on any network* setting, set by the partner in the portal, lifts the
  Wi-Fi wait for every phone in that company. Vault core files use any network.
- **Space:** before a manual set, the plan needs its size × 2 plus 1 GB free; otherwise it names the shortfall.
- **The technician's own manuals** added to a company vault are kept across updates. They are removed with
  the vault only after the removal notice.
- **Updating, removal, lapse and leaving** reuse what exists: EG's baseline re-push for an update, FN's
  removal for a manual the partner deletes, CT's lock on a lapse and erase on leaving or revocation.
- **Rights:** a manual comes down only to phones enrolled in the company it was uploaded for. The app never
  sends one anywhere (the FS rule that manuals never leave the phone through the app stands).

### What the partner sees (service side, outlined)

Upload a vault archive (the `make-vault-archive` format) for a company, or for every company on a preset.
Upload or replace manuals into a vault, by the partner or, in a later phase, the company's own administrator.
Each upload states that the uploader may give the file to that company's technicians. Every change raises the
generation. A per-company storage meter, and the limits below, enforced before anything is stored.

### Size limits ([decision 2](#decisions-for-the-owner))

| What | Limit | Why that number |
|---|---|---|
| One PDF manual | 128 MiB | the phone's own captured-manual PDF cap |
| One Word manual | 100 MB (text copy ≤ 20 MB) | `ManualFileUpload` today |
| One Markdown / text file | 20 MB | `ManualFileUpload` today |
| A vault's core files (one pack) | 250 MB, each file ≤ 20 MB | the link cap and the pack entry cap |
| Everything one company stores | 1 GB to start (lowered from 2 GB on 2026-11-13), the vendor can raise it | the vendor's disk and backups |
| What one phone downloads | the company's total | the free-space rule above decides, not a second cap |

The service refuses an over-limit upload with the limit in the message. The phone enforces the per-file caps
again, because a signed catalog is not a reason to trust a size.

### Later: which phone has what

The daily seat renewal (JS P2) could also carry the vault ids and versions installed, so the portal shows
*"7 of 9 phones on version 4"*. That is a new disclosed field, so the privacy manifest and in-app copy change in
the same PR ([decision 4](#decisions-for-the-owner)). Assigning a vault to specific phones rather than the whole
company hangs off the same seat identity, a seat-scoped catalog. Not planned until a pilot needs it.

## Phases

One PR each, headless first; the service has its own phases in the private repository, and the app's P1 is
useless until the service's first phase is deployed.

- **P0 — the contract and the plan (headless).** `ConfigProfile.companyVaults` (decode, absent → byte-identical
  apply), `CompanyVaultCatalog` (decode, verify, bound to `profileId`, generation high-water mark stored on the
  record, a replayed or lower generation refused), the manual seal/unseal (chunked, pinned by fixtures shared
  with the service package as `OrgCredentialTests` are), `CompanyVaultPlan` with every case above.
  **Exit:** the tests, plus a profile fixture with and without `companyVaults` applying identically otherwise.
- **P1 — delivery.** The renewal pass, *Check for Updates*, staging and per-file downloads, the job and Wi-Fi
  waits, the space check, the rows under *Managed by ⟨org⟩*, failures named and retried, the answer that says a
  manual is still downloading. `OrgPackInstaller` learns to update a public-catalog pack too (the same version
  comparison), so existing profiles get updates as well. **Exit:** an in-memory transport and a fixture company:
  v1 → v2 with an open job (waits, then installs), a manual added (only it moves), a manual replaced, a vault
  removed, a tampered manual refused, a replayed catalog refused, not enough space named.
- **P2 — the fleet view.** Installed versions on the seat renewal, with the disclosure in the same PR
  ([decision 4](#decisions-for-the-owner): yes, after P1).
- **P3 — device pass.** Two phones on different networks, one enrolled fresh from the activation key: every
  vault and manual arrives; v2 uploaded mid-job installs after the job; a 100 MB manual waits for Wi-Fi, then
  *Download now* on cellular; airplane mode mid-download resumes at the next foreground.

## Decisions for the owner

1. **Manuals in company vaults.** *Given 2026-11-13:* the partner or the customer may upload their own manuals,
   with size limits. They are delivered sealed to that company's phones only, never through the public catalog,
   and the app still never sends a manual off the phone.
2. **The limits** in the table. *Taken 2026-11-13 as recommended:* as written. The company total, the only one not already set by
   the app, started at 2 GB and was lowered to 1 GB by the owner the same day (the vendor raises it per company).
3. **Manuals over cellular.** *Taken 2026-11-13 as recommended:* Wi-Fi by default with *Download now* per vault, and a company
   setting the partner can switch to "any network" for crews who live on hotspots.
4. **The fleet view (P2).** *Taken 2026-11-13 as recommended:* yes, after P1. It answers "has everyone got the new version?" without
   a phone call, at the cost of one more disclosed field on the seat renewal.
5. **Customer self-upload.** *Taken 2026-11-13 as recommended:* the partner first; the company's own administrator uploads manuals
   in the service's second phase, limited to their own company and to manuals (not vault core files).

## As built

Built 2026-11-13: P0, P1 and P2 in four commits on one branch, the contract first.

**The contract** (`Tools/LicenceIssuance/Sources/LicenceIssuance/CompanyVaults.swift`, `CompanyVaultContract`;
written up for the service in [Contracts/company-vaults.md](../../Contracts/company-vaults.md)):
- `ProfileContract.CompanyVaults {catalog, generation, minAppBuild?}` on `Input` and `Document`, checked by
  `checkCompanyVaults` (HTTPS, generation ≥ 1). Omitted when nil, so a profile without it is the bytes it was.
- The catalog: envelope `{payload, signature}`, Ed25519 by the pack-catalog key over
  `openglasses.company-vault-catalog.v1\n` + payload; payload `format`, `version` 1, `profileId`, `generation`,
  `issued`, `manualsOnAnyNetwork`, `vaults` (EG pack rows, `sizeBytes` required), `manuals` (`vaultId`,
  `fileName`, `revision`, `sizeBytes`, `sealedSha256`, `downloadURL`, `kind`). `sign`, `open`, `check`,
  `checkPackFiles`.
- `ManualSeal`: AES-GCM under HKDF-SHA256(company secret, info `openglasses.company-manual.v1`), 1 MiB chunks,
  each authenticating company, vault, file name, revision, header, index and last-chunk flag. `seal`, `open`,
  the streaming `open(length:read:…)` and `sealFile(at:to:…)`, `sealedLength`.
- `Limits`: PDF 128 MiB, Word 100 MiB, text 20 MiB, pack 250 MiB with files ≤ 20 MiB, company 1 GiB (2 GiB until 2026-11-13), 64 vaults
  and 2,000 manuals a catalog.
- `SeatRenewRequest.vaults: [SeatInstalledVault]?`, `SeatRecord.vaults`, `SeatPolicy.renew(…, vaults:)` and
  `SeatPolicy.fleetVersions` for the portal.
- Golden fixtures in `Contracts/fixtures/company-vaults-v1/` (invented content; keys are SHA-256 of public labels),
  read by `CompanyVaultTests` in the package and `CompanyVaultContractTests` in the app.

**P0 (phone):** `ConfigProfile.companyVaults` (`CompanyVaultsReference`, decoded without failing);
`CompanyVaultCatalog` (verify, bound to the profile id; the generation high-water mark is on the enrolment
record, `OrgEnrolmentRecord.companyVaults.highWater`; a lower generation is a replay, one below the profile's
is "not caught up"; rows over a cap are left out and named); `CompanyManualSeal`; `CompanyVaultLimits`; and the
pure `CompanyVaultPlan` with every case listed above, plus `CompanyVaultRow` (the rows' wording) and
`CompanyVaultDownloads` (the prompt line for a listed manual not on the phone yet, worded by why: downloading,
held for the job, Wi-Fi, space, a newer app, or a failed download).

**P1 (phone):** `CompanyVaultService` runs after every renewal attempt (`OrgProfileManager.renewIfDue`, which
already runs at launch, foreground and daily), on *Check for Updates* (`OrgProfileManager.checkForUpdates`) and
when a job closes. Packs install through `VaultPackCatalogService` with the company row and the pack key;
manuals download through `BoundedHTTPClient` into protected staging (`VaultLinkStagingStore.companyVaults()`,
`Caches/CompanyVaultStaging`), are checked for length and `sealedSha256`, opened, checked against `revision`, and
laid into the vault by `VaultDocumentCarry.relay` then indexed by `VaultImporter.syncDocuments`. A pack update
keeps the vault's manuals (`VaultPackCatalogService.install(_:keepsInstalledManuals:)`), so the technician's own manuals and
overlay survive. `CompanyVaultRowsView` under *Managed by ⟨org⟩*. `VaultRegistry.isUnlocked` locks a company
vault with the organisation's content; the departure records `companyVaultIds` and erases them
(`OrgDepartureService.Seams.eraseCompanyVaults`); a lapse erasure forgets them on the record so a renewal
reinstalls them. `OrgPackInstaller` updates a public-catalog pack when the catalog's version is newer, keeping its
manuals, and `OrgProfileManager` asks only between jobs after a renewal.

**P2 (phone):** the seat renewal carries the installed company vaults (`DeviceSeatLease.renewRequest`), at most
16 and only while the request stays within 4,096 bytes; none, and the bytes are unchanged. Disclosed in the same
commit: `PrivacyInfo.xcprivacy` (header and seat comment; no new data type — the organisation's content
versions, like the build number already sent), both Privacy footers in `SettingsView`, the
`licenceSeatLease` route description, and `TelemetryOptOutGuardTests`.

**Decided differently, or left out:**
- A profile that stops carrying `companyVaults` changes nothing on the phone, rather than removing the vaults: the
  service removes a vault by publishing a catalog without it. Leaving the firm still erases them.
- The catalog and the downloads go through `BoundedHTTPClient` with no `NetworkRoute` case and no Medical Local
  Only refusal, exactly as the profile fetch does (they send nothing of the phone's).
- A manual row the phone refuses (over a cap, a bad name) is left out and named, and is not treated as a removal of
  that manual; the rest of the catalog is used.
- The space rule (size × 2 + 1 GB) is applied to vault packs as well as manual sets.
- *Download now* is held in memory for one pass, not stored.
- Company state lives on the enrolment record, so no new store was registered; the staging folder is registered
  under `vaultLinkStaging`.
- A re-lay revalidates every manual in the vault (the importer's own validator), which for a vault holding
  gigabytes of PDFs takes time on the phone; the P3 pass should time it.
- The pack must pass the phone's vault validator, so its `prompt_rules` must address fabrication and citation;
  the contract says so.
- The validator's structural part (the manifest's rules, the listed files, a pack's gating, documents and sites) is
  the licence core's `VaultPackRules`, the one core file the app compiles, so the service holds an upload to the same code.
- Not headless-tested: the `VaultRegistry` lock for a company vault and the production departure wiring (they
  read the shared manager); covered by review and P3.

**New UI strings (not synced to the catalog):** "Check for Updates"; "Download now"; "Downloads these manuals
over mobile data, this once."; "Version %@"; "Updated %@"; "%@ removed %@ from this phone, with the manuals in
it."; "Couldn't update %@: %@. It tries again at the next check."; "Version %@ ready — installs after this job.";
"Removed by your organisation — leaves this phone after this job."; "Manual changes ready — they install after
this job."; "Manuals (%@) download on Wi-Fi."; "Not enough space for the %@ manuals: %@ needed."; "Needs a newer
version of the app (build %lld or later)."; "Downloading %@."; "Downloading %lld manuals."; "Installing."; "Your
organisation's vault list can't be read by this phone."; "Your organisation's vaults need a newer version of the
app (build %lld or later)."; "Couldn't reach your organisation's vault list. It tries again when the app opens.";
"Couldn't install %@: %@."; "Couldn't add the new manuals to %@. It tries again when the app opens."; "The manuals
can't be opened on this phone. Enter your company's activation key again."; "%@ doesn't match your
organisation's vault list, so it was refused."; "%@ can't be opened on this phone. Enter your company's activation
key again."; "%@ didn't arrive whole. It tries again when the app opens."; "Couldn't download %@. It tries again
when the app opens."; "it did not finish installing"; "The vault list could not be read."; "The vault list isn't
signed by Avenkin, so nothing in it was used."; "The vault list needs a newer version of the app."; "The vault
list is for another company, so nothing in it was used."; "An older vault list was served, so nothing in it was
used."; "The vault list isn't up to date yet. It tries again later."; "%@ can't be installed: its entry in the
vault list is incomplete."; "%@ is larger than the %@ a vault may be."; "A manual can't be downloaded: its entry
in the vault list is incomplete."; "%@ is larger than the %@ this kind of manual may be."; "The vault is not
installed on this phone."; "%@ is missing from the vault on this phone."; and the changed Privacy footer sentence
(both builds): "…the app build, the profile id and the versions of your organisation's vaults on this phone;
never a name, device model or location."

**Strings:** synced into the catalog in PR 1048.

**2026-11-14 — the vaults start at enrolment.** `apply` records a renewal attempt, and enrolment ran only the
profile's pack, so a phone bound with an activation key, a profile link or office commissioning got its
company's vaults only at the routine pass of its next foreground or launch: a technician who stayed in the app
after typing the key had nothing. `OrgProfileManager.completeEnrolment()` (the pack, then a
`CompanyVaultSyncReason.enrolled` pass, which fetches the vault list whatever its generation) now follows both
`apply` callers. `CompanyVaultServiceTests` enrols through it alone, with no renewal or foreground, as the app
does.

**2026-11-14 — an upload arrives at the next foreground (owner's decision).** The phone renews the profile
at most once a day, so an upload used to wait for that renewal unless the technician tapped *Check for
Updates*. The routine pass now reads the vault list at launch and on every foreground whatever the
profile's generation; the verifier already took a list newer than the pointer. A failed re-read keeps the
verified list and the work it still owes, and is named only when the profile points past it. There is still
no background wake: a phone that is not opened takes the upload when it next is. `CompanyVaultServiceTests`
covers an upload reaching the phone with the profile a generation behind, a re-read with no signal, and a
re-read that fails when the profile names a newer list.

**Owed:** the service's go-live on the host (the pack-catalog key, the minimum app build, the company
administrators' access, disk); the P3 device pass.

