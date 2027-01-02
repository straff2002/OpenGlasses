# Plan QB — Company Sign-In for Field Assist (a company on Microsoft Entra is matched to its licence, and its staff join by signing in with their work account)

**Status:** 🚧 Drafted 2027-01-02; P0 (the shared rules), P1 (the licence service) and P2 (the phone) built the same day. The owner set the direction:
when a company uses Entra sign-on, match it to the company's licence, using the licence and Office servers we already
run; then said to build it. What is built follows the recommendation on each decision below; each can still be changed. The
app was registered with Microsoft on 2027-01-02, and the build carries its client id (`AVENKIN_COMPANY_SIGN_IN_CLIENT_ID`), so
the phone offers the sign-in. It works once the licence service holds the same id (`ENTRA_CLIENT_ID`) and is deployed. Still
owed: a try with a real directory, and Microsoft's publisher verification. Until that is done, a company's Microsoft
administrator has to approve Avenkin before its staff can sign in.
**Track:** Field Assist for companies.
**Builds on:**
- Plan [JS](JS-licence-sales-and-device-seats.md): the licence service, its customers, seats and signed leases.
- Plan [CT](CT-org-configuration-profiles.md): the signed company profile and its review sheet.
- Plan [ND](ND-company-settings-from-the-portal.md): the company administrator's own pages in the portal.
- Plan [NK](NK-clinic-stock-in-the-clinics-own-workbook.md): `EntraOAuth`, the app's Microsoft sign-in.
- Plan [NR](NR-the-companys-own-ai.md): the same staff sign-in, used for the company's approved AI.

**Amends** Plan [FG](FG-workflow-vaults-and-enterprise-auth.md) P2, which says signing in does not activate a team
licence. That stays true of signing in to a company's tools. This plan adds one exception: a sign-in the licence
service has checked, from a directory the company itself connected, may take one of the seats the company bought.

---

## The promise

- **To the company's IT:** "Connect your Microsoft directory once. Choose who may use Field Assist in Entra, as you do
  for any other app. Close someone's account and their phone stops."
- **To the technician:** "Tap *Sign in with your work account*. There's no key to type."
- **To the partner:** nothing changes. The company still buys a number of seats, and a seat is still a phone.

## What exists today (read 2027-01-02: this repository at `8e662e6c9`, the licence repository at `9203ba6`)

| Piece | State |
| --- | --- |
| A company on the licence service (`Customer`: licensee, organisation, profile address) | Built |
| Counted seats and signed leases (`SeatPolicy`, `/seats/nonce`, `claim`, `renew`, `release`) | Built |
| A login for the company's own administrator (`companyAdmin`: password and authenticator code) | Built |
| Microsoft sign-in on the phone (PKCE, tokens in the Keychain) | Built for the clinic workbook only. The build's client id is empty, because the app isn't registered with Microsoft yet |
| Joining a company | By activation key, QR, link or device management. No sign-in |
| Which Microsoft directory belongs to which company | **Missing** |
| A person on a seat | **Missing**, on purpose so far: a seat holds ids, a key and dates, and no person |

Two things follow from that:

1. This is an addition to the seat service, not a new server.
2. Today a seat doesn't know who holds it. Someone who leaves keeps working until somebody frees their phone in the
   portal and its lease runs out: up to 30 days plus 14 days' grace.

## How it works

### 1. The company connects its directory, once

1. The company's administrator signs in to the portal as now and chooses **Connect Microsoft**.
2. A Microsoft administrator signs in. If that's another person, the portal gives a link to send them. The service checks
   the token it gets back, reads the directory id (`tid`) from it, and checks they administer that directory. Otherwise
   any member of staff who is also an administrator of some other company here could claim their employer's directory.
3. They approve the app for the whole company.
4. The portal shows the directory connected and offers three settings:
   - **Off**
   - **Allowed**: staff may join by signing in or with the key.
   - **Required**: no new seat without a sign-in, so a copied key gets nobody in.

The directory id always comes from a checked token. Microsoft's approval page also returns one in the address, and
its documentation warns never to trust that value.

### 2. Who may use it stays in Entra

The company turns on **Assignment required** for the app in Entra and adds its people or a group. Microsoft then
refuses anyone else before they reach us. We ask for no directory permission, read no staff list and keep no copy of
a group. Microsoft documents one exception: a Global Administrator isn't held to the assignment.

### 3. A technician joins

```
phone    Sign in with your work account → Microsoft → a token for our service
phone →  licence service: join (token, phone's public key, one-time sealing key)
         checks the token → finds the company by directory id
      ←  company name, licence code, profile address, company secret sealed to this phone
phone    the usual review sheet: who it is from, what it sets, what it locks → confirm
phone →  licence service: claim a seat (as today, plus the token)
      ←  a signed lease, or "every seat is in use"
```

Everything after the join is the path an activation key already takes, so the review, the settings and the company's
manuals need no second version. Joining takes no seat; the claim does.

- **Not connected:** "Your company hasn't set up sign-in for Avenkin yet", with the key as the other way in.
- **One directory, several companies on our books** (a group with branches): the phone asks which. The names are sent
  only after the token has been checked.

### 4. Renewal proves the person still works there

The phone already renews about once a day. For a seat taken by sign-in it also sends a fresh token, which the phone
gets from Microsoft without asking the person. If Microsoft refuses, because the account is closed or its sessions
were revoked, there is no renewal. The app asks them to sign in again and keeps working until the lease ends. Work
already on the phone is never erased by this; finished jobs can still be sent.

## Rules the service holds to

- **Match on `tid`, recognise a person by `tid` and `oid`.** Never by email, domain or user name. Microsoft's guidance
  is that those can change, can be reused and can be set by a directory's own administrator.
- **Check every token in full:** signature, issuer for that directory, audience (our service), expiry and scope. An
  access token for our own service, never an ID token, as FG P1 requires.
- **No personal Microsoft accounts.** They all share one directory id, which can never be connected.
- **Guests are refused** unless the company allows them (the `acct` claim).
- **A directory connects to a company only through that company's own administrator.** A partner can't do it for them,
  and a directory connected elsewhere isn't taken over silently.
- **The token travels inside the envelope the phone already signs,** with the service's single-use nonce.
- **Tokens are never stored or logged** by the service.
- **The signer has no internet access,** so the portal fetches Microsoft's public keys and checks the token, as it
  already does for the portal's own sign-in. The signer trusts that answer but still decides the company, the seat
  count and the lease. A compromised portal could therefore hand out seats up to the number bought; it could not mint
  a licence.

## What this adds to what we hold

`SeatRecord` has held no person until now, and the claim is disclosed as exactly four fields. A seat taken by sign-in
adds the directory id and the person's id in it, and (decision 4) their name and work email so an administrator can
tell whose phone to free. The privacy manifest, the in-app copy, the privacy page and the guards on them change in the same pull
request. Nothing is added for a company that doesn't turn this on.

## Companies with an Avenkin Office

Their phones get the profile from the Office, not from the licence service, so they can't use this join as it stands
(`OrgEnrolmentService.LicenceRoute.office`). Two separate pieces, in P4:

- **Signing in to the Office in a browser.** The hosted Office signs people in through Cloudflare Access with an
  emailed code, and its notes already expect Microsoft to be added there. It recognises people by **email**. Adding
  Microsoft for any directory at all would let another directory's administrator claim someone's address, so it has to
  be one provider per connected company, or the gateway has to match on `tid` and `oid` instead.
- **Adding a phone from the Office by signing in.** The Office would ask the licence service to check the sign-in, so
  there is still one place that knows which directory belongs to which company.

## Phases

- **P0 — The contract, headless. Built 2027-01-02.** [`Contracts/company-sign-in.md`](../../Contracts/company-sign-in.md). In `Tools/LicenceIssuance`: the directory connection, the join request and reply, the
  optional sign-in on a claim and a renewal, the new refusals, and
  the rules as pure functions. A claim without a sign-in keeps today's bytes. Fixtures both repositories test against.
- **P1 — The licence service. Built 2027-01-02, in the licence repository; not deployed.** Connect, disconnect and the three settings in the portal; the token check; join; the
  sign-in on claim and renew. Tested with our own signing key standing in for Microsoft's.
- **P2 — The phone. Built 2027-01-02.** "Sign in with your work account" beside "Set up with my company"; `EntraOAuth` generalised with
  NR P2 (the clinic workbook keeps its exact requests); the silent renewal; the wording for each refusal; the privacy
  changes; every language. `CompanySignInService` holds the sign-in, `DeviceSeatService` sends it, and
  `OrgEnrolmentService` joins with it. When Microsoft can't be reached nothing is sent, so no signal is never read as
  having left; when Microsoft says the sign-in is over, the check goes without one and the service decides.
- **P3 — A real directory.** Our own test directory, then the first customer's: consent by a separate administrator,
  assignment on and off, a closed account, a guest, a device-compliance policy, and a phone out of signal.
- **P4 — The Office**, as above.

P0 to P2 can be built and tested without a customer. P3 needs the app registered with Microsoft, which is the owner's to do.

## Decisions for the owner

1. **Registration.** *Recommended:* a registration of its own for company sign-in, separate from the clinic workbook's,
   so an IT department is asked only to let staff sign in and never sees a request for files. It also needs Microsoft's
   publisher verification (NR decision 8).
2. **How soon a leaver stops.** *Recommended:* for seats taken by sign-in, a 7-day lease, with the 14 days' grace every phone
   already gives, so at most 21 days. The cost: a phone with no signal for three weeks stops too. Keeping JS's 30 and 14 days suits long
   spells offline, and leaves a leaver up to 44 days unless an administrator frees the seat, which doesn't shorten a
   lease already given.
3. **What a seat counts.** *Recommended:* still a phone. When every seat is in use, signing in on a new phone offers to
   move the same person's seat from their old one, so a replacement never needs an administrator.
4. **Names in the portal.** *Recommended:* show the company's own administrator the name and work email on each seat,
   and show the partner only the count.
5. **Price.** *Recommended:* included with any seat-checked licence. Plan [F](F-field-assist.md) lists single
   sign-on under "Field Assist Pro"; if it's to be a paid extra, the licence has to say so and P0 is where that goes.
6. **Other sign-ins.** *Recommended:* Microsoft only for now. Google Workspace and Okta fit the same contract later,
   because a connection names its issuer as well as its directory id.

## Not in scope

- Microsoft's Intune app kit. Settings and the profile already reach managed phones through Managed App Configuration.
- Creating or removing people on our side from the company's directory (SCIM).
- Reading a company's staff list, groups, mail or files.
- Using the sign-in for the company's AI. That's NR, and it can share the account once both exist.

## To confirm before building

- That a refreshed token carries the claims we need, `acct` included, for a public client.
- How a device-compliance policy treats the plain browser sign-in. NR lists the same question.
- Cloudflare Access's own behaviour with one Microsoft provider per company. It hasn't been checked.

## Sources (read 2027-01-02)

- [Validating claims](https://learn.microsoft.com/en-us/entra/identity-platform/claims-validation) and
  [ID token claims](https://learn.microsoft.com/en-us/entra/identity-platform/id-token-claims-reference): what to match on, and what never to.
- [Admin consent](https://learn.microsoft.com/en-us/entra/identity-platform/v2-admin-consent): the approval link and the warning about its `tenant` value.
- [Restrict an app to a set of users](https://learn.microsoft.com/en-us/entra/identity-platform/howto-restrict-your-app-to-a-set-of-users): Assignment required, and its exception.
- [Refresh tokens](https://learn.microsoft.com/en-us/entra/identity-platform/refresh-tokens): lifetimes and what revokes them.
