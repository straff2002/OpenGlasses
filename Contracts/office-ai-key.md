# Avenkin.OfficeAIKey.v1 — the company AI key at an Avenkin Office

How an Avenkin Office holds the company's AI key, and how its administrator replaces or removes the key for the phones
and the office. Reference code: `OfficeAIKey.swift` in `Tools/LicenceIssuance` (the service's rules and the box), and
the office's own half. Fixtures: `fixtures/office-ai-key-v1/`, written by the office and checked byte for byte by
`OfficeAIKeyTests`. The keys in them are fictional and fixed; none is valid anywhere.

**Never change a fixture in place.** Add a case, or make `v2` beside `v1`.

## Two boxes for one key

Phones open the company AI key from `credentials.aiModel`, sealed under the company secret ([company
settings](company-settings.md)). An office never holds the company secret, so the same key is sealed a second time to
the office, as `credentials.officeAiModel` in the same signed profile. Phones ignore that name: the app looks
credentials up by name. Both boxes need a pinned `aiModel` whose provider takes a key (`checkSealedModelKey`); both
are set and removed together.

### The office's sealing key

An X25519 key the office derives from its administrator key: the administrator key signs the fixed message
`avenkin.office-sealing-key.v1` under the domain `Avenkin.OfficeSealingKey.v1\0`, and HKDF-SHA256 over the 64-byte
signature (no salt, info `avenkin.office-sealing-key.v1`) gives the private key. Ed25519 signatures are deterministic,
so an office always derives the same key; the signature is never sent. The office registers the public half (below).

At an Avenkin Office the administrator key is held by the connection helper
(`Transport/mobile-core/cmd/office-preview`), which gives out this signature (`office-sealing-signature`) and signs
requests (`sign-office-ai-key-request`, below) only under a vendor-signed profile that names its administrator key,
and a request only if it is one for that profile and key.

### The box

| Part | Value |
|---|---|
| Key agreement | X25519 between a fresh ephemeral key and the recipient's public key; an all-zero shared secret is refused |
| Key | HKDF-SHA256 over the shared secret, salt the ephemeral public key then the recipient's (64 bytes), info `avenkin.office-credential.v1`, 32 bytes |
| Cipher | ChaCha20-Poly1305 with a random 12-byte nonce |
| Authenticated data | `avenkin.office-credential.v1`, the profile id and the credential name, joined by `\n` |
| Box | Standard base64 of the ephemeral public key (32), the nonce (12), the ciphertext and the tag (16) |
| Value | 8 to 256 printable ASCII characters, no spaces (the phones' credential rule) |

The same box seals a new key to the service in a `set` request, under the name `aiModel` and the service's own X25519
sealing key, so nothing between the office and the service's signer sees it.

### The company secret for the office

Since 2026-12 (the office's Plan FX37 §6) every profile of a company whose office has registered its sealing key also
carries the company secret sealed to the office, as `credentials.officeCompanySecret`: the same box, its value the
standard padded base64 of the 32-byte secret (nothing else is sealed under that name). The office opens it and seals
the secret on to each phone it pairs ([commissioning](commissioning.md) §2.6), so a phone paired through the office
opens the company's credentials as one set up with the activation key does.

The service seals it deterministically: the ephemeral key and the nonce are HKDF-SHA256 of the secret, salt the
office's public key, info `avenkin.office-company-secret.v1`, a newline and the profile id (32 then 12 bytes). The same
secret, office and profile always give the same box, so a profile re-signed for another reason does not change it and
the service keeps nothing; a rotated secret or a new office key gives a new box. The box does not depend on a pinned
model. Vector: `fixtures/office-ai-key-v1/company-secret.vectors.json` (written by the office, a fixed ephemeral key
and nonce).

## Requests

`POST /office/ai-key` on the licence host. A body of at most 16 KiB with exactly these fields (`sealedKey` only on
`set`):

| Field | Value |
|---|---|
| `format` | `avenkin.office-ai-key` |
| `version` | `1` |
| `profileId` | The company's profile id |
| `administratorPublicKey` | The office administrator's Ed25519 public key, base64, the one `officeAuthority` names |
| `sealingPublicKey` | The office's X25519 sealing public key, base64 |
| `action` | `register`, `set` or `remove` |
| `sealedKey` | `set` only: the new key, sealed to the service (above) |
| `issuedAt` | Unix seconds; refused more than ten minutes from the service's clock |
| `nonce` | 16 random bytes, base64; refused if seen before |
| `basedOnGeneration` | The `profileGeneration` the office last verified; a `set` or `remove` is refused if the profile has moved on. A `register` is not (it changes no key and answers with the profile as published, so it is also how an office that is behind catches up) |
| `signature` | Ed25519 by the administrator key over `Avenkin.OfficeAIKey.v1\0` followed by every other field, one per line in this order, an absent `sealedKey` as an empty line |

| Action | What the service does |
|---|---|
| `register` | Records the office's sealing key (`OfficeBinding.sealingPublicKey`) and, if the company has a key, seals it to the office |
| `set` | Opens the new key, checks it as the portal does, seals it for phones and for the office, re-signs and publishes the profile |
| `remove` | Removes both boxes, re-signs and publishes |

A key set from the portal is sealed to a registered office too. Whichever was set last is the key.

## Reply

- **Done:** `200`, and the body is the new signed profile document. The office verifies it as its daily check does.
- **Refused:** the status below and `{"format":"avenkin.office-ai-key-refusal","refusal":"<code>","version":1}`
  (sorted keys). An office reads a code it does not know, or a body it cannot read, as a service error, so codes may be
  added. Never change or reuse one.

| `refusal` | Status | When |
|---|---|---|
| `badRequest` | 400 | Not a request this version reads |
| `signatureInvalid` | 403 | The signature does not hold under the key the request names |
| `notThisOffice` | 403 | No office is bound to the profile, or another administrator key is |
| `licenceNotActive` | 403 | The company's current licence is lapsed, revoked or credited away |
| `requestExpired` | 409 | `issuedAt` is more than ten minutes away |
| `replayed` | 409 | The nonce was seen before |
| `staleProfile` | 409 | `set` or `remove`: `basedOnGeneration` is not the current generation |
| `notRegistered` | 409 | `set` before the office registered its sealing key |
| `noKeyForModel` | 422 | No model is pinned, or its provider takes no key |
| `keyRefused` | 422 | The sealed key does not open, or is not a key |
| `tooManyAttempts` | 429 | Too many requests for this company or from this source |
| `serviceUnavailable` | 503 | The signer could not be reached |

## Fixtures

`vectors.json` names the fictional keys, the profile id and test key, both boxes (sealed with a fixed ephemeral key and
nonce, so they reproduce exactly), and the files: `register.request.json`, `set.request.json`, `remove.request.json` and
one `refusal-<code>.response.json` per code.
