# Plan NU — Office Edition in the Signed Profile (which edition of Avenkin Office a company has bought, carried where nobody at the company can change it)

**Status:** 📝 Drafted 2026-12-06; nothing built in this repository. The Avenkin Office side (private plan FX34, step ED) is being built to read the field, and treats a profile without it as the full edition.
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
| P0 | The field in `Contracts/company-settings.md` and `ProfileContract.swift`: the value list, absent means `complete`, on the never-editable list; fixtures for a profile with each value, without it, and with an unknown value | This repository | The contract tests pass, and an administrator edit that changes `officeEdition` is refused by name |
| P1 | The profile issuer script takes an optional `--office-edition` and emits the field only when given | This repository | A profile issued without the flag is byte-identical to today's |
| P2 | The portal sets the edition from the customer's purchase; changing it re-signs | Private service repository | A test customer moved between editions gets a new generation each time |

Office (private) will read the field from the verified profile and gate its pages and commands by it; it needs only P0's fixtures to pin its reader.

## Decisions for Greig

1. The value names: `connect`, `knowledge`, `complete` (Office's working names), or the selling names once chosen.
2. May a partner set the edition through a preset, or only the vendor?
3. When a company moves down an edition, Office hides pages and keeps their records. Should the portal warn before a downgrade is signed?
