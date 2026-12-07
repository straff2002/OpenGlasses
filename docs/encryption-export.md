# Encryption and export compliance

What the app's encryption declaration rests on. This is a record of the facts and of the rules as
read on 2026-12-07, not legal advice. Check it again before changing where the app is sold, or when
an encryption library is added.

## What the app declares

`ITSAppUsesNonExemptEncryption` is `false` in `OpenGlasses/Info.plist`. In
[Apple's words](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations),
that is for an app that uses no encryption, or only forms exempt from uploading export compliance
documentation.

## Encryption the app carries beyond Apple's

| Where | What |
|---|---|
| WebRTC (expert streams) | DTLS-SRTP |
| Meta glasses SDK | Its own transport security (not in the phone-only build) |
| Office transport (Go, embedded Syncthing) | TLS 1.3 and QUIC from Go's standard library and `quic-go`; Ed25519 and ECDSA identities; AES-GCM, ChaCha20-Poly1305, SHA-2 |
| Office transport, linked but not used | Syncthing's untrusted-device folder encryption: AES-SIV (RFC 5297), XChaCha20-Poly1305, scrypt, HKDF. The office transport configures no encrypted folder |

## Apple

[Apple's table](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption):
an industry-standard algorithm not provided by the operating system needs a French encryption
declaration, and that "is only required if you're distributing your app on the App Store in France".
The app is offered in every EU and EEA storefront except France
([EU AI Act review](eu-ai-act-review-2026-10.md)), so no document is needed and the declaration
stays `false`.

**Before making the app available in France:** upload the French declaration in App Store Connect,
then set `ITSAppUsesNonExemptEncryption` to `true` and add the `ITSEncryptionExportComplianceCode`
Apple issues. `true` without the code is refused at upload.

## United States export rules

- A product meeting the mass market note is classified 5A992 or 5D992 once self-classified
  ([15 CFR 740.17](https://www.law.cornell.edu/cfr/text/15/740.17)).
- The yearly self-classification report in 740.17(e)(3) applies, for mass market items, to
  encryption *components* and *executable software* as defined there (software from an existing
  hardware component, not "complete binary images" on an end item). Read plainly, a finished app is
  neither, so no yearly report appears to be owed. Records are still to be kept (15 CFR 762).
- Publicly available encryption source code needs an email notice only when it performs
  "non-standard cryptography" ([15 CFR 742.15(b)](https://www.law.cornell.edu/cfr/text/15/742.15)).

## Open question

XChaCha20-Poly1305 is widely used but, as far as we know, was never published as a final standard.
It comes with upstream Syncthing and the office transport does not use it. Whether linking it
affects either reading above is for someone who can give that advice. Removing it would mean
patching Syncthing's protocol package.
