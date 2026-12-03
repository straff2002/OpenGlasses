# Plan NS — Supplier Stock from a Shared Sheet (what the distributor's branch has, read from the Google Sheet the distributor keeps, set up once by the partner for every company it supplies)

**Status:** 🚧 P0–P2 built on the app side 2026-12-03 (branch `feat/plan-ns-supplier-stock`): the pure
core, link reading, the `supplier_stock` tool, Settings › Field Assist › Supplier stock, the token
client and Sheets API adapter, and in the licence core the profile's `suppliers` section with its
checks, the per-company resolution, the sealed sheet links and the `supplier-token` seat contract.
**P5's app side built 2026-12-03** (branch `feat/plan-ns-p5-store-qr`, §8 "As built"): the supplier card
contract in the licence core (`SupplierCard.swift`, its signature, addresses, endpoint statuses and the
anonymous daily count's shape, with golden fixtures), the scan, review and add flow, the on-phone
supplier store, the daily refresh and withdrawal, the company's `organizationAllowsSupplierCards`, the
`supplierCard` route and the privacy copy. Owed: the licence service's `supplier-token` action and key
storage (P2, licence side), the portal's Suppliers page and the catalog sync (P3), the live checks (P4),
and P5's licence side (the card endpoint and its daily count, the card's page, the portal's "In-store
QR" button) and its catalog sync. Built with the owner's changes of 2026-12-03 below.
**The owner's changes of 2026-12-03, after the decisions were taken:** up to **ten** suppliers per
company (decision 4), each with a short "supplies" line the tool's description gives; with no supplier
named every supplier's list is read at once and the answer names only those that list the part (§5);
answers ordered by straight-line distance from the technician (§5); branches with an address, city,
region, country and tags, assigned to companies by region, tag or one by one (§3, §6); and a supplier
may keep as many sheets as branches, a company receiving only the sheets that cover its branches (§0,
§1, §6).
**Drafted** 2026-12-03. Decision 0 (a company's own Google
connection is per company account) was taken by the owner on 2026-12-03. The same day the owner
suggested that the partner be able to offer one distributor's sheet to several companies without them
seeing its key or link, set up in the partner's own Google Cloud: that is decision 10 and §0–§2.
The owner took decisions 1–10 as recommended on 2026-12-03: among them a live read of the sheet on
every question (8, §4), and service account keys kept on the licence service, with phones given
hour-long tokens through the seat channel (9, §2). Decision 11, the same day: build a seam for a
later sign-in without key files, not the sign-in itself (§2).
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
  (a JSON file of about 2 KB, with a PEM private key and newlines) does not fit. A sheet link (about
  100 printable characters, no spaces) does.
- **A signed phone channel to the licence service.** `POST /seats/:action` takes requests signed by
  the phone's own seat key and checked by the signer (seat check, team learning candidates). No
  session and no Cloudflare Access in front of it.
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
- Nothing is set up on the phone. The supplier, branch and Google connection come from the portal with
  the profile.
- The partner sets a distributor up once and offers it to every company that buys from it (decision
  10). Neither those companies nor their technicians ever see the sheet's link or key.
- Taking a company off a supplier stops its reads within the hour, without touching other companies.
- One company's own Google connection never reads another company's sheets (decision 0).
- No data passes through a server of ours. The phone reads Google directly.
- Every question reads the sheet live. Offline, or when Google is slow, the answer comes from the last
  copy, with its time.

## Design

### 0 · Whose connection: one per sheet owner

A Google service account reads everything shared with it. So each account belongs to exactly one owner
of sheets, and nobody else's sheet is ever shared with it:

- **A supplier connection** (decision 10) belongs to one distributor. The partner makes it, in his own
  Google Cloud (decision 3), and the distributor shares its stock tab with that one address. In the
  portal the partner assigns the supplier to any number of his companies. Every assigned company reads
  the same tab, which is what the distributor meant to share. A distributor serving several contractors
  shares once, and gains a list that its customers check before they drive to the counter.
- **A company's own connection** (decision 0, taken 2026-12-03) belongs to one company account, for a
  sheet that company keeps or that a supplier shares with that company alone. It is never assigned to
  another company.

Never one account for two owners: a supplier connection with a company's private sheet shared to it
would let every other assigned company read that sheet. The portal shows each connection's address
with whom it is for ("Northside Supply's stock tab only").

**Several sheets per supplier (the owner's change of 2026-12-03).** A distributor spanning several
provinces or states may keep one sheet per region (or per branch): up to as many sheets as branches.
Each sheet says which branch names it covers (all, or some). A company's profile carries **only the
sheets that cover at least one of the branches it was given** — the licence core resolves this
(`SupplierContract.resolve`), and the phone reads what it is given. Each sheet has its own sealed link
and, for a service account, may name its own connection, so a distributor can use one account per
regional file.

### 1 · Two ways to reach a sheet

| | **Link** | **Service account** |
|---|---|---|
| The distributor does | Sets the tab "anyone with the link can view" | Shares the tab, view only, with the connection's address |
| The portal holds | The link | The link, and the account's key (never sent to a phone) |
| The phone gets | Each sheet's link, sealed as a `supplierSheetN` credential | An hour-long read-only token from the licence service (§2) |
| The phone reads | The tab's CSV export | `spreadsheets.values.get` with the token |
| Google review | None | None: a service account has no consent screen |
| Exposure | Anyone who has the link | Only phones of assigned companies, for an hour after removal at most |
| Taking one company off | Its phones drop the link at the next profile refresh; a copied link works until the distributor changes the sharing | Its phones get no new token |

**Link** is the pilot's way (decision 2): one company, nothing to set up in Google Cloud. A supplier
offered to several companies should use a **service account**, because a link, once on a phone, can't
be taken back from one company alone.

**What restricts what.** Choosing a company's branches controls what its phones *say*: the phone keeps
only the rows for those branches. It is not by itself a restriction on what can be *read*. A real
per-region restriction needs separate spreadsheets, shared separately: with links, a company is
restricted by which sheets it receives (it never gets another region's link); with service accounts,
one account per regional file, assigned only to the companies given that region.

The link travels sealed, not as a typed setting, because the profile is public and a link to a
link-shared sheet is as good as the key. It fits the existing credential rule (8–256 printable
characters). Each sheet's link is its own credential, `supplierSheet1`…`supplierSheet20` by the slot
the profile's sheet names: at most **20 sealed supplier links per company profile**, across all its
suppliers. The phone never shows a link: screens name the supplier only.

Either way, the distributor is asked to keep a tab for this purpose: part number, description, branch
and quantity, filled from its master sheet by a formula. Prices and anything else private then never
leave the distributor's master sheet.

**Unverified, checked in P4:** whether Google's CSV export answers directly or redirects to another
Google host. The transport refuses redirects today. If it redirects, the link adapter pins the
destination host pattern and allows that one hop only.

### 2 · The key stays on the licence service (decision 9)

- **Who makes the account (decision 3):** the partner, in his own Google Cloud project: one account per
  distributor, and one per company that needs its own. He uploads the key file once to the portal. A
  company with its own Google Cloud may bring its own for its own connection.
- **Where the key lives:** in the licence service's protected state, encrypted at rest like the company
  secrets. The portal shows the account's address (not a secret; it is what the distributor shares the
  tab with) and the last four characters of the key's id, never the key. No phone, company administrator
  or technician ever receives it.
- **How a phone reads:** it asks the licence service for a token over the existing seat channel, a new
  action `POST /seats/supplier-token`, signed by its seat key. The signer checks that the seat is active
  and that its company is assigned the supplier (or owns the connection), signs a short JWT with the
  key (RS256, scope `spreadsheets.readonly`, one hour), exchanges it at Google's token endpoint and
  returns the token and its expiry. The phone keeps the token in memory and reads Google directly with
  it. No sheet data passes through the licence service.
- **Taking a company off** a supplier stops new tokens at once; a token already issued lasts its hour.
- **When the licence service is unreachable** a phone with no token answers from its saved copy with
  the copy's time, as for any failed read. A phone asks at most once an hour per connection.
- **Rotating a key:** the partner uploads a new key once, on the supplier's page, and deletes the old
  one in Google Cloud; it applies to every company assigned the supplier, and no phone changes.
- **Assignment:** the partner assigns a supplier to several companies in one save (licence side).
- **A connection per regional file:** a sheet may name one of the supplier's connections; the token
  request then names it, and the service mints only for companies assigned that connection.
- **Per technician, later.** Choosing branches per technician is not built: there is no per-seat
  settings channel yet. When there is (Plan FP P4), it can ride the signed seat channel — the
  `supplier-token` reply could carry a seat's branch list.
- **Later, without key files (decision 11):** the partner could instead let our own Google identity
  act as his service account (the Service Account Token Creator role on that one account), and the
  licence service would ask Google's IAM Credentials API for the token. He would never download a key
  and could withdraw it in one click. It needs a Google identity of our own for the licence service,
  so it is not built now. The token minting sits behind one seam with two sources, `keyFile` (built)
  and `impersonation` (a stub that refuses), so it can be added without touching phones or the
  portal's assignment.

### 3 · The snapshot

- `SupplierStockSnapshot` (pure): the supplier's name, the sheets' identity (a digest, never a link),
  the time it was read, and lines of part number, description, branch and a figure. A figure is a whole number, "in stock" or "out"
  where the sheet says only that, or unknown ("TBD", "-", blank).
- Columns are found by header words (IH's synonyms plus "branch", "location", "store", "available",
  "on hand", "qty"). A typed setting may name the columns outright when the words don't find them.
- **Price columns are never read** (decision 7). The snapshot has no member for them.
- **Branches (the owner's change of 2026-12-03).** A supplier's branches each have a name (as the
  sheet's branch column gives it, matched without regard to case or spacing), and optionally an address,
  a city, a region (province, state or region: the field is `region` whatever it is called), a country
  (ISO 3166-1 alpha-2) and up to five short tags (a district, a city). Up to 50 per supplier. The
  profile carries only the branches the company was given; **the phone ignores every row for another
  branch** and keeps none of them. A row with no branch (one list, or one tab per branch) is kept.
- **Branch places.** Each branch address is placed once with Apple's geocoder and kept by its text;
  only the address is sent, and it is placed again only when it changes.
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
  description names each supplier with its "supplies" line ("Southgate Parts (Furnaces and furnace
  parts)"), so the model can pick the right distributor; for the on-device model with more than five
  suppliers, names only. Actions: `check` (a part, by number or words) and `list` (what matches some
  words, eight lines at most).
- Matching uses `VanStockMatcher` and `SpokenPartNumber` over the snapshot.
- The company's default branch comes first (decision 5). Other branches are named when the default has
  none.
- Every sentence names the supplier and says it is the supplier's list. An answer from the saved copy,
  not a live read, also says when the copy was read. A figure is never added to or compared with the
  technician's own count.
- Up to ten suppliers per company (decision 4). **When the technician names no supplier** (the owner's
  change of 2026-12-03, replacing "the tool asks which"), every supplier's list is read live at once,
  within the same three seconds overall, each falling back to its own saved copy with its time; the
  answer names only the suppliers whose list has the part, and when none does, says none of them lists
  it, naming them. A named supplier: only its list is read. All of it within the company's branches.
- **Nearest first (the owner's change of 2026-12-03).** At question time the phone reads its own last
  location through the app's location service (when in use; never asked for in the background; never
  sent anywhere; not logged). Branches with the part in stock go nearest first, across every supplier
  read; at most three are named, then "and N more"; nearer branches with none are not named; a branch
  with no address or no place goes after those with a distance, the company's own branch first among
  them. With no location (denied, unavailable, or older than ten minutes) the answer falls back to the
  company's branch first. Distances are straight-line, rounded ("about 5 km", "140 km"), in the phone's
  measurement system (miles where miles are used), and never imply a driving distance or time.
- Spoken answers name a branch and its city, never its region.

### 6 · Setup and what the person is told

- **Portal, partner level:** a "Suppliers" page. Each supplier has a name, a short "supplies" line, its
  sheets (each with its link, the branches it covers and, for a service account, its connection), its
  branches (name, address, city, region, country, tags), optional column names, optionally its service
  account keys (showing each address to give the distributor; a key replaced once there applies to every
  assigned company), and the companies it is offered to — several at once in one save.
- **Region label.** Wherever a branch's region is shown, its label follows the branch's country: CA
  "Province", US and AU "State", NZ "Region", anything else or none "State or region"
  (`SupplierContract.RegionLabel.forCountry`, which the portal uses as is). The stored field is `region`.
- **Portal, per company:** the suppliers offered to it, each with the branches the company gets —
  selected all at once, by region, by tag or one by one; the profile carries the resolved list — the
  company's default branch, and optionally the company's own connection. Names only: no link or key is
  shown on a company's page.
- **Phone:** Settings › Field Assist › Supplier stock shows each supplier, what it supplies, the
  company's branches of it (with city and region under its label), the default branch, the last read and
  its result, and a Test button that reads once and shows the columns it found. Nothing there is
  editable on a company phone. A phone with no company may paste a link (decision 6).
- **Privacy copy:** the route's description says what is fetched and from where; no prompt text, no
  person and no job is sent.

### 7 · When an office takes over

A company whose office (desktop or hosted) reads the sheet itself and sends stock to phones through
HF's snapshot sets the office route, and the phone stops reading the sheet directly, as with Workiz.
Nothing in this plan waits for that.

### 8 · The in-store QR (decision 12; P5: app side built 2026-12-03, licence side owed)

The owner's addition of 2026-12-03, for solo users and for company phones unless the company turns it
off. The partner arranges it with the distributor.

- **The code.** On a link-shared supplier (never a service-account one: a service-account supplier can
  never be in a QR), the partner presses "In-store QR" in the portal. The code is an HTTPS address on the
  licence host for the **supplier card**, addressed by a stable card id, never by the sheet, so a printed
  code never changes. The card is signed by the licence service (vendor-rooted, like profiles) and holds
  the supplier's name, its supplies line, its branches (name, address, city, region, country, tags) and
  its sheets (link and branches covered). A browser gets a small page with "Open in Avenkin" (the
  `avenkin://` scheme) and the App Store link.
- **Editing.** The partner's edits in the portal (a new link, branches, the supplies line) re-sign the
  card at the same address.
- **Adding.** The app scans it with the vault-link scan and review pattern (`VaultLinkScannerSheet`,
  `VaultLinkSheet`, verified or unverified with `VaultLinkWarningBlock`), shows "Add <supplier>'s stock
  list?" with its branches, and keeps it on the phone, its links in the Keychain, device-only. Answers
  then work as on a company phone, nearest branch first. On a company phone such a supplier is marked
  "added on this phone".
- **Staying current.** A phone that added a supplier from a card fetches the card again daily, and at
  once when a sheet read fails, before reporting the supplier unreachable. The partner can withdraw a
  card; phones then remove that supplier at the next check and say so once.
- **Nothing about the user.** Card users hold no account or seat and send nothing about themselves. The
  card endpoint keeps only an anonymous daily count of fetches per card, shown to the partner and
  disclosed in the privacy copy (decision 13).
- **A plain link.** A Google Sheet link pasted or scanned without a signed card stays allowed, with the
  unverified warning, named by the sheet's own title, never by a name it claims.

**As built (app side, 2026-12-03).**

- **The contract** (`Tools/LicenceIssuance/Sources/LicenceIssuance/SupplierCard.swift`, Foundation only,
  compiled by the app): `SupplierCard` — `format` `openglasses.supplier-card`, `version` 1, `keyId`, a
  `cardId` of 26 lower-case base32 characters (130 random bits, `SupplierCardContract.newCardId`), name,
  supplies, branches (`SupplierContract.Branch`, same rules, at most 50), 1–20 sheets (a link
  `SupplierSheetReference` reads, at most 256 printable characters, a tab, the branches covered), columns,
  `issuedAt` (whole seconds) and `withdrawn` (no sheets). Decoded strictly: an unknown field is refused.
  The licence service signs it with the profile-signing key under the domain
  `openglasses.supplier-card.v1\n`, as `{"payload": base64(card JSON), "signature": base64(Ed25519 over
  domain + payload)}`, at most 64 KiB. The addresses: the code `https://<licence host>/s/<cardId>`, the
  card `…/s/<cardId>/card`, the page's `avenkin://add-supplier?card=<cardId>`. The endpoint serves 200
  with the document (a withdrawal is a signed card with `withdrawn: true`), 404 for an unknown id and
  410 for a withdrawn card it no longer signs, never a redirect; it keeps an anonymous count per card per
  UTC day (`SupplierCardEndpoint.DailyCount`: card, day, number) and nothing about the request. Golden
  fixtures in `Contracts/fixtures/supplier-card-v1/`, signed by a fixture key with no authority.
- **The phone.** Settings › Field Assist › Supplier stock › "Scan a supplier's code" (or a pasted
  address), and the app's link, raise one review: the card is fetched on the `supplierCard` route (one
  GET through the hardened client, no redirect, no cookie, nothing about the person or phone; the medical
  guard first), verified against the profile keys the app pins, and shown as checked with its supplies
  line and branches (region labelled by country) to choose, all to start with, nearest first where the
  phone knows where it is (up to ten unplaced addresses are placed first). A card that fails verification
  is refused outright and never named. Added suppliers live on the phone (`SupplierCardStore`: what is
  kept of each card in the protected container, excluded from backup; their links in one device-only
  Keychain item), count toward the ten with the company's (the company's first), read like the company's,
  and are marked "Added on this phone" with Remove. A company phone may add them unless the profile's
  `organizationAllowsSupplierCards` (owned, administrator-editable, absent = allowed) is false, which
  hides the row, refuses the link and stops reading those already added (kept, so turning it back on
  restores them). Each card is fetched again at most daily on launch or foreground, never in the
  background; a newer card replaces the one held and its links, a withdrawn or gone (404/410) card removes
  the supplier, its links and copy and is said once by the tool or Settings, and one that won't verify,
  or is older, keeps the old card and is logged by reason only.
- **One or two taps, or none (the owner's change of 2026-12-03).** A solo operator may not be technical,
  so a supplier is added in one tap or by voice: (a) the printed code's address is a universal link —
  the app claims `applinks:<licence host>` (Associated Domains; the App ID must carry the capability),
  the host serves `SupplierCardContract.appSiteAssociation` at `/.well-known/apple-app-site-association`
  claiming `/s/*` only (`/s/*/card` excluded), and the iPhone Camera opens the review directly;
  `avenkin://add-supplier` stays for the page's button; (b) "add this supplier" with the glasses:
  `qr_context` reads the code from an on-device still, and a supplier card's address is never loaded as
  context but fetched, verified and asked about by voice ("Add Northside Supply's stock list, with
  branches in Lakeland? Say yes to add it."); only a spoken yes within two minutes adds it, every
  branch, and a company phone with cards turned off is refused; (c) "Scan a supplier's code" sits on
  the Stock screen and first in an empty Supplier stock, one tap to the scanner.
- **Deviations.** (1) A plain sheet link is named by what the person types, not by the sheet's own title:
  the CSV export a link reads carries no title. (2) After a failed sheet read the card is fetched again at
  once (once per run of failures, and only for a failure a changed card could mend: link, sharing or
  layout, not the network), beside that read rather than before its answer; the next read uses the new
  card. (3) The voice yes is read from the person's own words for the turn when the turn carries
them (Direct mode); in a live session, where it doesn't, the model's second call is taken as the yes it
heard. (4) The review places up to ten branch addresses before it opens, so a card with more lists the
  rest in the card's order. (5) On a company phone with cards turned off, suppliers already added are
  kept but not read.

## Phases

| Phase | What | Where |
|---|---|---|
| **P0** ✅ | Pure core: snapshot, column finder (CSV and Sheets JSON), figure reading, matcher join, sentences, the freshness policy, company branch filter, nearest-first ordering; invented fixtures only | app, headless |
| **P1** ✅ | Link reading: the routes, the link adapter on a pinned transport, the snapshot store and triggers, branch places, `supplier_stock`, the settings screen and Test, the profile's `suppliers` section | app |
| **P2** 🚧 | Service accounts: key storage and the `supplier-token` seat action in the licence service (assignment check, JWT, token exchange) — **owed**; the phone's token client and Sheets API adapter, the seat contract, the token-source seam and `supplierSheet1`…`20` in both copies of the seal — built | licence service + app |
| **P3** | The portal's Suppliers page, assignment to companies and the company page's list; contract checks; catalog sync of the new strings | licence service + app |
| **P4** | Live checks: a link-shared test sheet (and the redirect question), a service account on a privately shared sheet, the distributor's own tab, then a week of the pilot's questions | phone |
| **P5** 🚧 | The in-store QR (decisions 12 and 13, §8): the supplier card's format and signature in Tools/LicenceIssuance — **built**; the app's scan, review and add flow, its on-phone supplier store, the daily refresh and withdrawal, the company's switch, the `supplierCard` route and privacy copy — **built** (app side, 2026-12-03); the licence host's card endpoint (with its anonymous daily fetch count), its small page and the portal's "In-store QR" button, and the catalog — **owed** | licence service + app |

## Not in this plan

- Ordering, reserving or holding a part at the supplier.
- Writing to the sheet.
- Prices.
- A person's own Google sign-in to read a sheet (sensitive-scope review, seven-day tokens while unreviewed).
- Microsoft Excel workbooks for suppliers (Plan NK's Graph route could serve them later).
- The office's side of §7.

## Questions for the partner (before P1)

0. Does he have a Google Cloud project, and is he happy to make the service accounts there? (Only
   needed for a distributor that won't share by link.)

1. Is the sheet shared by link today, or only with named accounts? Would the distributor share a tab
   for this, by link or with an address we give them?
2. Is branch a column, or does each branch have its own tab?
3. Is quantity a number, or only in or out of stock?
4. How often is it updated?

## Decisions for the owner

All taken by the owner on 2026-12-03: decision 0 first, 1–10 as recommended, and 11 as a seam only;
then the owner's changes of the same day (Status), decision 4 changed to ten suppliers, and decision 12
(the in-store QR) and 13 (an anonymous daily count of card fetches) taken.

0. **A company's own connection.** *Taken 2026-12-03:* one per company account, never assigned to
   another company.
1. **A new tool or a `van_stock` action.** *Taken as recommended 2026-12-03:* a new `supplier_stock`, registered only when a
   sheet is set. It keeps the supplier's figure apart from the technician's count in both wording and
   code, and adds no tool to a phone without a supplier.
2. **Where the pilot starts.** *Taken as recommended 2026-12-03:* the link, on a tab made for it. The service account follows
   in the same plan for a distributor who won't share by link.
3. **Who makes the service accounts.** *Taken 2026-12-03:* the partner, in
   his own Google Cloud project, one per distributor and one per company that needs its own; a company
   may bring its own for its own connection. Each partner's reads then count against his own Google
   quotas, not ours. A project holds 100 service accounts unless more are asked for, and new Google Cloud
   organisations block key creation by a default policy the partner would need to lift.
4. **How many suppliers per company.** *Taken as recommended 2026-12-03:* up to three. *Changed by the
   owner the same day:* up to ten, so a company can name each specialised distributor it buys from,
   with at most 20 sealed sheet links per company profile.
5. **Branch.** *Taken as recommended 2026-12-03:* a default branch per company, with other branches named when it has none.
6. **A phone with no company.** *Taken as recommended 2026-12-03:* may paste a link (the link way only). No service account
   without a company account.
7. **Prices.** *Taken as recommended 2026-12-03:* never read, even when the sheet has them.
8. **Freshness.** *Taken as recommended 2026-12-03:* a live read on every question, waiting at most 3 seconds, else the
   saved copy with its time; a follow-up within a minute reuses the read. The alternative reads on a
   question only when the copy is over 15 minutes old, which saves reads but can answer from a copy up
   to 15 minutes old without the technician knowing it isn't live.
9. **Where the key lives.** *Taken as recommended 2026-12-03:* on the licence service only, with phones given hour-long
   tokens through the seat channel (§2). A key shared by several companies can't be taken back from one
   company once it is on that company's phones, and the owner wants it out of companies' and users'
   sight. The cost is one seat action and a dependency on the licence service once an hour per phone;
   no sheet data passes through it. (The first draft recommended sealing the key to phones.)
10. **A supplier the partner offers to several companies.** *Taken as recommended 2026-12-03:* yes. The partner sets a distributor up once on a Suppliers page and assigns it to any
   of his companies, by link (one company, or a pilot) or by service account (several companies). The
   connection is used for that distributor's tab only (§0). Companies and technicians see the
   supplier's name, never its link or key.

11. **A sign-in without key files.** *Taken 2026-12-03:* not now; build the seam (§2) so it can be added
   if suppliers multiply.

12. **An in-store QR for a supplier.** *Taken by the owner 2026-12-03:* yes, as §8 and P5: a signed
   supplier card at a stable address on the licence host, for link-shared suppliers only, added on the
   phone with the vault-link review, kept device-only.
13. **A count of card fetches.** *Taken by the owner 2026-12-03:* the card endpoint keeps an anonymous
   daily count of fetches per card — counts only, no device id, no IP kept — shown to the partner so he
   can show a distributor rough usage, and disclosed in the privacy copy. Part of P5.

## Risks

- **The distributor's layout changes.** A renamed column stops the read; the Test button and the last
  read's result say so, and answers fall back to the old copy with its time.
- **A stale figure taken as current.** Only a read from the last minute is answered as live; anything
  older carries its time, and a copy older than a day says so before the figure.
- **Read volume.** A live read per question is one request per question per phone. The Sheets API
  limits reads per minute for a whole Google project and for each account in it (300 and 60 when last
  published; check before P2). A supplier's one account serves every assigned company's phones, so its
  per-account limit is shared by all of them. A pilot is far below it. P4 counts a pilot day's reads
  before more companies are assigned; if the limit nears, the partner asks Google for more or splits
  the supplier across two accounts. A refused read answers from the saved copy like any other failed
  read.
- **A token copied off a phone.** It reads only the tabs shared with that connection, view only, and
  expires within the hour. A copied link (link way) lasts until the distributor changes the sharing,
  which is why several companies use a service account.
- **The wrong sheet shared with a supplier's account.** Every assigned company could read it. The
  portal names each address's single purpose, and the questions to the partner ask the distributor to
  share only the stock tab.
- **A printed QR is a printed link.** A link-shared tab printed as a QR is readable by anyone who scans
  it; the distributor must accept that before the partner makes one (decision 12).
