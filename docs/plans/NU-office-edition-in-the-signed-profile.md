# Plan NU — Office Edition in the Signed Profile (which edition of Avenkin Office a company has bought, carried where nobody at the company can change it)

**Status:** 🟡 P0 built 2026-12-06, with the office customers below (presets, the partner's switch, desktop licences) and online office activation (P0c); P1 and P2 open. Avenkin Office reads the field (private plan FX34, step ED) and treats a profile without it as the full edition.
**Track:** Field Assist — fleet and commercial. The organisation profile, the licence issuer, Avenkin Office.
**Builds on:** Plan [CT](CT-org-configuration-profiles.md) (the vendor-signed organisation profile), Plan [ND](ND-company-settings-from-the-portal.md) (optional top-level fields that older builds ignore; what an administrator may and may never edit), Plan [EE](EE-field-assist-commercial-licensing.md) (the phone's own tiers, which this does not change), Plan [JS](JS-licence-sales-and-device-seats.md) (one customer, one profile; every change re-signs it).
**Service side:** the portal and the signer live in the private service repository. This plan carries only the field, its rules and a one-line outline of each service step.

---

## Why

Avenkin Office is sold in three editions on one core:

| Edition | What it opens in Office |
|---|---|
| `connect` | Devices (pairing, the technician map, job files to phones) and connections to a field-service system: jobs in, reports back |
| `knowledge` | Everything in `connect`, plus manuals, vaults, the team's learnings, scenarios and equipment |
| `complete` | Everything: the full office, which can still connect to another system for import or for running both side by side |

Office has to know which edition a company bought. That must come from something the company cannot edit. The licence code's claims are a closed object in shipped Offices, so a new claim there would break them. The signed profile already carries vendor-only fields that older readers ignore (ND). So the edition goes in the profile.

## The field

| Field | Type | Rule |
|---|---|---|
| `officeEdition` | one of `connect`, `knowledge`, `complete` | Optional, top level, omitted when absent, so a profile without it keeps its exact bytes. **Absent means `complete`**, so every company that has an Office today keeps all of it. Any other value is refused by Office as a profile to fix; it is never read as some other edition. |

- **Who sets it.** The vendor's signer only, from what the customer bought. A partner may set it only through a vendor preset that allows it. It joins the *never* list of administrator edits beside `edition` and `officeAuthority` (`ProfileContract.checkAdministratorEdit` names it when refused).
- **Re-signing.** A change of edition is a change like any other: it re-signs the profile and raises `profileGeneration`.
- **Phones.** Phones ignore it. It is not the phone's `edition` (the phone's presentation) or its Field Assist tier (EE), and it changes nothing on the phone or the glasses.
- **Schema.** No new schema version: the field is optional and readers that predate it ignore it (ND's rule).

## Phases

| Phase | What | Where | Done when |
|---|---|---|---|
| ✅ P0 | The field in `Contracts/company-settings.md` and `ProfileContract.swift`: the value list, absent means `complete`, on the never-editable list; contract tests for each value, without it, and an unknown value | This repository | The contract tests pass, and an administrator edit that changes `officeEdition` is refused by name |
| ✅ P0b | Office customers in `LicenceIssuance` (below) | This repository | `OfficeCustomerTests` pass, and every existing ledger, grant, preset and profile keeps its bytes |
| ✅ P0c | Online office activation in `LicenceIssuance` (below) | This repository | `OfficeActivationTests` pass, and a customer no office has activated keeps its bytes |
| P1 | The profile issuer script takes an optional `--office-edition` and emits the field only when given | This repository | A profile issued without the flag is byte-identical to today's |
| P2 | The portal sets the edition from the customer's purchase; changing it re-signs | Private service repository | A test customer moved between editions gets a new generation each time |

Office (private) will read the field from the verified profile and gate its pages and commands by it; it needs only P0's fixtures to pin its reader.

## Office customers (P0b)

The service signs an Office company up, publishes its profile and issues its codes through `LicenceIssuance`, so the rules live here:

- **Office presets.** `ProfilePreset.office` marks a preset for companies with an Avenkin Office. The partner picks the edition (`PresetSelection.officeEdition`) at sign-up and may change it later; a change re-signs the profile like any other. An office preset needs an edition and no other preset takes one. A company stays on office presets, or off them, for its whole life (`PresetRefusal.officeChange`).
- **The partner's switch.** `PartnerGrant.officeAllowed`, absent meaning off. Only a grant with it signs a company up on an office preset or changes its edition (`PresetRefusal.officeNotAllowed`). Switching it off stops both; existing office companies keep publishing and renewing.
- **Desktop licences.** Every code issued to an office company, provisional, paid, renewed or raised, carries the signed `organizationID` and `profileID` claims an Office activates with. `IssuancePolicy` takes both or neither, and never beside a hosted `profile` (or a seat check, which needs one), as `Contracts/README.md` ("Inline desktop licence and profile") requires and the Office and the phone enforce: until 2026-12-10 it required the `profile`, so an Office refused its company's real code (`hosted_profile_route`). The company's profile is still published at its address; its phones get it from the Office, signed beside the code, and a phone that types the activation key alone is licensed but not enrolled. Every other company's codes are unchanged, `profile` included.

## Office activation (P0c)

An Office activates online by sending the vendor's service its own request with the company's activation key. The service
passes the key's activation-file name (`ActivationKeyMint.fileName`), never the key, and `SalesBook.activateOffice` decides,
in the office contract's order:

1. **The licence.** A code this ledger issued (`licenceInvalid`) to a company with an Office (`notDesktopLicence`), whose
   current code is neither credited away (`licenceRevoked`) nor lapsed (`licenceExpired`). An older code of the same company
   finds it too; the profile always carries the current code.
2. **The key.** The company's current activation file (`activationKeyWrong`). A rotated key retires the old one here as it
   does for phones.
3. **The office.** No office bound yet, or this same administrator key again; another key is `alreadyActivatedElsewhere`.
   Moving an Office to another computer is a later, deliberate step.
4. **The settings.** The request names this company's profile and organisation, and every setting passes
   `ProfileContract.checkSetting` (`settingsRefused`, with the contract's words). A setting the preset fixes or the partner
   chose keeps the vendor's value; the office's fill in only what those leave open. The lease, the AI model, the vault pack and
   the lockdown are the preset's and the partner's, and the office's values for them are not read.

A new binding is one `customerChange` row (`officeActivated`) with `Customer.office`: the administrator key, the transport
policy, the settings and the request id. The same request again records nothing. From then on `profileInput` adds the
`officeAuthority`, naming the company's own `organizationID` (the one its desktop licence carries, which phones match), and the
office's settings to every profile the company is issued, so a payment, a renewal or a change of edition keeps the Office
bound. A customer no office has activated encodes exactly as before.

## Decisions for the owner

1. The value names: `connect`, `knowledge`, `complete` (Office's working names), or the selling names once chosen.
2. ~~May a partner set the edition through a preset, or only the vendor?~~ Decided 2026-12-06: a partner whose grant the vendor switched on (`officeAllowed`).
3. When a company moves down an edition, Office hides pages and keeps their records. Should the portal warn before a downgrade is signed?
