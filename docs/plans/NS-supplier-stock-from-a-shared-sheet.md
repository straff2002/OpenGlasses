# Plan NS — Supplier Stock from a Shared Sheet (what the distributor's branch has, read from the Google Sheet the distributor keeps, with one Google connection per company account)

**Status:** 📝 Drafted 2026-12-03. Nothing built. Docs only. Decision 0 (one Google connection per
company account) was taken by the owner on 2026-12-03. Decisions 1–9 have recommendations and are not
yet taken; decision 8's is a live read of the sheet on every question (§4).
**Track:** Field Assist stock.
**Builds on:**
- Plan [IH](IH-van-stock.md): `VanStockMatcher`, `SpokenPartNumber`, `CSVReader` and the header words
  of `VanStockSheet`. This plan reads parts with them and changes none of them.
- Plan [LZ](LZ-spreadsheets-somebody-else-wrote.md): reading a sheet somebody else laid out (titles above
  the header, section rows, totals). A supplier's sheet is that kind of sheet; this plan uses LZ's
  reader once it is built and IH's header search until then.
- Plan [MM](MM-stock-in-the-business-system.md): the connector pattern (a pinned host, a transport that
  refuses redirects and foreign hosts, a snapshot with its time, answers that say how old the figure
  is) and the office route ceiling that hands a connector to the office.
- Plan [CT](CT-org-configuration-profiles.md) and Plan [ND](ND-company-settings-from-the-portal.md): the
  company profile, its sealed `credentials` and the portal's typed settings.
- Plan [HF](HF-office-stock-and-capture-contracts.md): the office stock snapshot, which a hosted or
  desktop office could later send in place of the phone's own read (§7).

---

## Trigger

The sales partner presented Field Assist to an HVAC contractor in Canada, which agreed to a pilot. The
local distributor that supplies the contractor keeps its parts list, by branch, in a Google Sheet. The
partner asked whether a technician could ask the glasses which parts the distributor's branch has, so a
trip to the counter is a trip that finds the part. The distributor is interested in Field Assist too,
after the contractor's pilot.

A search of public projects on 2026-12-03 found no glasses or field-service app that reads a supplier's
stock sheet. The Sheets API itself is one plain HTTPS read.

## The point, said once

A company account names a supplier's sheet. Each phone of that company reads the sheet straight from
Google, keeps the last copy with its time, and answers "what does the branch have" from it, always as
the supplier's figure at a time, never as the technician's own count and never as a hold.

## What exists (read on `origin/main` 06a2e2945 and the licence repository at e74c831)

- **No Sheets code.** Nothing under `OpenGlasses/Sources` calls `sheets.googleapis.com` or fetches a
  Google Sheet. Nothing signs a JWT: there is no RS256 or `SecKey` code.
- **A Google sign-in for a person**, not a company: `GoogleOAuth` (`Utils/GoogleOAuth.swift`) is a pure
  core over the user's own client with the `cloud-platform` scope for Vertex, and `GoogleOAuthService` is
  its edge. The `googleOAuthToken` route exchanges and refreshes that person's token.
- **Sealed company credentials.** `ConfigProfile.credentials` carries named boxes sealed under the
  company secret; `OrgCredentialSeal` opens them on the phone and `OrgCredentialSync` writes them to the
  Keychain. The names are `workiz` and `aiModel`. The licence core's `Credentials.names` mirrors them and
  bounds a value to **8–256 printable characters with no spaces**, which a Google service account key
  (a JSON file of about 2 KB, with a PEM private key and newlines) does not fit.
- **Typed portal settings** (licence PR 33, app PR 1341): `ProfilePreset.SettingOption.typed` lets the
  portal take a company's own value for a setting, checked by `ProfileContract`. Today only the two
  report addresses are typed.
- **Stock connectors.** `StockSystemTransport` sends adapter-built requests to one pinned host, refuses
  redirects and other hosts, and keeps the key out of every description. `NetworkRouteRegistry` names a
  route per connector (`squareStockAPI`, `workizAPI`, `clinicStockRecord`).
- **The tool.** `VanStockTool` is registered for every Field Assist phone. Its description and schema
  are computed from the place and from who holds the count (MK, MM).

## Goal

- A technician asks "does Northside have QMX90-12?" or "what's at the supplier for a 45/5 capacitor?"
  and hears the branch's figure, read from the sheet when they ask: "Northside's Eastgate branch list
  shows 6. That's their list, not a hold." When the sheet can't be reached, the answer comes from the
  last copy and says when that was: "…showed 6 as of 9:40 this morning."
- Nothing is set up on the phone. The company's sheet, branch and Google connection come from the
  portal with the profile.
- One company's Google connection never reads another company's sheets (decision 0).
- No data passes through a server of ours. The phone reads Google directly.
- Every question reads the sheet live. Offline, or when Google is slow, the answer comes from the last
  copy, with its time.

## Design

### 0 · Per company account (decision 0, taken 2026-12-03)

Every Google connection belongs to one company account in the portal. There is no partner-level
connection shared by several companies. A Google service account reads everything shared with it, so a
shared one would let one company's phones read a sheet another company shared for itself.

The distributor shares its sheet with each contractor's own address, view only, and can stop one
contractor without touching the others. That also suits a distributor who wants to watch one pilot
before letting more contractors in.

### 1 · Two ways to reach a sheet

| | **Link** | **Service account** |
|---|---|---|
| The distributor does | Sets the tab "anyone with the link can view" | Shares the sheet, view only, with the company's service account address |
| The portal holds | The link (a typed setting) | The link, and the account's key sealed as `supplierSheet` |
| The phone reads | The tab's CSV export | `spreadsheets.values.get` with an hour-long token |
| Google review | None | None: a service account has no consent screen |
| Exposure | Anyone with the link | Only the company's phones |

**Link** is the pilot's way, and the recommended starting point (decision 2). **Service account** is for
a distributor who won't share by link.

Either way, the distributor is asked to keep a tab for this purpose: part number, description, branch
and quantity, filled from its master sheet by a formula. Prices and anything else private then never
leave the distributor's master sheet.

**Unverified, checked in P4:** whether Google's CSV export answers directly or redirects to another
Google host. The transport refuses redirects today. If it redirects, the link adapter pins the
destination host pattern and allows that one hop only.

### 2 · The service account on the phone

- The portal takes the key file once, when the company's administrator or the vendor pastes or uploads
  it. It keeps the account's address in clear (it is not a secret, and the portal shows it so the
  company can give it to the distributor) and seals the key as the `supplierSheet` credential.
- `supplierSheet` gets its own value rule in both copies of the seal: a service account JSON of at most
  4096 bytes, with `type: service_account`, a `client_email` and a `private_key`. The 8–256 rule for the
  other names does not change.
- The phone opens the box, keeps only the address and the private key in the Keychain (device-only), and
  mints a token by signing a short JWT (RS256, scope `spreadsheets.readonly`, one hour) and exchanging it
  at Google's token endpoint. The token lives in memory only.
- Who makes the account (decision 3): the vendor, one per company in our Google Cloud project, by hand
  for the pilot and from the portal later. A company with its own Google Cloud may bring its own.

### 3 · The snapshot

- `SupplierStockSnapshot` (pure): the supplier's name, the sheet's identity, the time it was read, and
  lines of part number, description, branch and a figure. A figure is a whole number, "in stock" or "out"
  where the sheet says only that, or unknown ("TBD", "-", blank).
- Columns are found by header words (IH's synonyms plus "branch", "location", "store", "available",
  "on hand", "qty"). A typed setting may name the columns outright when the words don't find them.
- **Price columns are never read** (decision 7). The snapshot has no member for them.
- The copy is kept in the app's protected container and deleted when the company removes the sheet or
  the profile is forgotten.

### 4 · When the phone reads (decision 8, recommended: live on every question)

- **On every question** that needs the supplier's list, the phone reads the sheet live, waiting at most
  3 seconds. That read becomes the saved copy.
- If the read fails or takes longer, the answer comes from the saved copy and says how old it is. The
  read that was too slow still finishes and replaces the copy for the next question.
- A follow-up within a minute of a read reuses it, so a back-and-forth about the same part doesn't read
  the sheet again. Nothing older than a minute is answered as live.
- At launch and on foreground, when the copy is older than an hour, the phone reads once so an offline
  answer has a recent copy to fall back on.
- Never in the background.

### 5 · The answer

- A new tool, `supplier_stock` (decision 1), registered only when the profile names a sheet. Its
  description names the supplier. Actions: `check` (a part, by number or words) and `list` (what matches
  some words, eight lines at most).
- Matching uses `VanStockMatcher` and `SpokenPartNumber` over the snapshot.
- The company's default branch comes first (decision 5). Other branches are named when the default has
  none.
- Every sentence names the supplier and says it is the supplier's list. An answer from the saved copy,
  not a live read, also says when the copy was read. A figure is never added to or compared with the
  technician's own count.
- Up to three suppliers per company (decision 4); the tool asks which when the question doesn't say.

### 6 · Setup and what the person is told

- **Portal, per company:** a "Supplier stock" card with the supplier's name, the sheet link, the default
  branch, optional column names, and optionally the service account key. With a key, the card shows the
  address to give the distributor.
- **Phone:** Settings › Field Assist › Supplier stock shows the supplier, the branch, the last read and
  its result, and a Test button that reads once and shows the columns it found. Nothing there is
  editable on a company phone. A phone with no company may paste a link (decision 6).
- **Privacy copy:** the route's description says what is fetched and from where; no prompt text, no
  person and no job is sent.

### 7 · When an office takes over

A company whose office (desktop or hosted) reads the sheet itself and sends stock to phones through
HF's snapshot sets the office route, and the phone stops reading the sheet directly, as with Workiz.
Nothing in this plan waits for that.

## Phases

| Phase | What | Where |
|---|---|---|
| **P0** | Pure core: snapshot, column finder (CSV and Sheets JSON), figure reading, matcher join, sentences, the freshness policy; invented fixtures only | app, headless |
| **P1** | Link reading: the route, the link adapter on the common transport, the snapshot store and triggers, `supplier_stock`, the settings screen and Test, the profile keys | app |
| **P2** | Service accounts: `supplierSheet` in both copies of the seal with its own value rule, the JWT signer, the token exchange route, the Sheets API adapter | app + licence core |
| **P3** | Portal card and contract checks; catalog sync of the new strings | licence service + app |
| **P4** | Live checks: a link-shared test sheet (and the redirect question), a service account on a privately shared sheet, the distributor's own tab, then a week of the pilot's questions | phone |

## Not in this plan

- Ordering, reserving or holding a part at the supplier.
- Writing to the sheet.
- Prices.
- A person's own Google sign-in to read a sheet (sensitive-scope review, seven-day tokens while unreviewed).
- Microsoft Excel workbooks for suppliers (Plan NK's Graph route could serve them later).
- The office's side of §7.

## Questions for the partner (before P1)

1. Is the sheet shared by link today, or only with named accounts? Would the distributor share a tab
   for this, by link or with an address we give them?
2. Is branch a column, or does each branch have its own tab?
3. Is quantity a number, or only in or out of stock?
4. How often is it updated?

## Decisions for the owner

Decision 0 was taken by the owner on 2026-12-03. Decisions 1–9 are recommendations awaiting the owner.

0. **Whose connection.** *Taken 2026-12-03:* one per company account, never shared across companies.
1. **A new tool or a `van_stock` action.** *Recommended:* a new `supplier_stock`, registered only when a
   sheet is set. It keeps the supplier's figure apart from the technician's count in both wording and
   code, and adds no tool to a phone without a supplier.
2. **Where the pilot starts.** *Recommended:* the link, on a tab made for it. The service account follows
   in the same plan for a distributor who won't share by link.
3. **Who makes a company's service account.** *Recommended:* the vendor, in our Google Cloud project,
   one per company; bring-your-own allowed. A Google Cloud project holds 100 service accounts unless a
   higher limit is asked for, and new Google Cloud organisations block key creation by a default policy
   the project would need lifted.
4. **How many suppliers per company.** *Recommended:* up to three.
5. **Branch.** *Recommended:* a default branch per company, with other branches named when it has none.
6. **A phone with no company.** *Recommended:* may paste a link (the link way only). No service account
   without a company account.
7. **Prices.** *Recommended:* never read, even when the sheet has them.
8. **Freshness.** *Recommended:* a live read on every question, waiting at most 3 seconds, else the
   saved copy with its time; a follow-up within a minute reuses the read. The alternative reads on a
   question only when the copy is over 15 minutes old, which saves reads but can answer from a copy up
   to 15 minutes old without the technician knowing it isn't live.
9. **The private key on phones.** *Recommended:* accept it, as the sealed company AI key is accepted: one
   account per company, view-only shares, rotated from the portal and revocable in Google Cloud. The
   alternative, a portal that mints tokens for phones, keeps the key off phones but adds an endpoint to
   the licence service; it can follow if a customer asks.

## Risks

- **The distributor's layout changes.** A renamed column stops the read; the Test button and the last
  read's result say so, and answers fall back to the old copy with its time.
- **A stale figure taken as current.** Only a read from the last minute is answered as live; anything
  older carries its time, and a copy older than a day says so before the figure.
- **Read volume.** A live read per question is one request per question per phone. The Sheets API
  limits reads per minute for a whole Google project and for each account in it (300 and 60 when
  last published; check before P2), and every company's service account shares our project. A pilot
  is far below that; P4 counts a pilot day's reads before more companies are added, and a refused read
  answers from the saved copy like any other failed read.
- **A key copied off a phone.** It reads only what was shared with that company's account, view only.
