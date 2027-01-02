# Company sign-in (Plan QB)

A company on Microsoft Entra is matched to its licence, and its staff join by signing in with their work account.
Reference code: `Tools/LicenceIssuance/Sources/LicenceIssuance/CompanySignIn.swift` and `Seats.swift`. Fixtures:
`fixtures/company-sign-in-v1/`, written by `CompanySignInTests`. They hold made-up values and protect nothing.

## 1. The token

The phone sends a Microsoft **access token for the seat service**, never an ID token and never a token for another
API. The service checks its RS256 signature against Microsoft's published keys, then `EntraSignIn.person` checks:
version 2.0, the issuer for that `tid`, our audience, our app in `azp`, our permission in `scp`, and the dates. A
personal Microsoft account is refused. A person is `tid` + `oid`; name and email are only shown. The registration has
to ask for the optional claim `acct`: a token that doesn't say is treated as a guest's. The service never stores or
logs a token.

## 2. Joining: `POST /seats/join`

A seat envelope (nonce, request, signature) whose signature names the action `join`. The request is at most 16 KiB and
carries `build`, `devicePublicKey`, `sealingKey` (X25519, made for this request), `signIn`, and `company` once the
person has chosen one. The answer has exactly one of:

- `sealed`: the licence code and the company secret, sealed to `sealingKey` (X25519, HKDF-SHA256, ChaCha20-Poly1305,
  domain `openglasses.company-join.v1`; ephemeral public key, nonce, ciphertext, tag). From here the phone does what it
  does after looking up an activation key, review included.
- `choices`: the companies this directory belongs to, when there are several.
- `refusal`: `signInRefused`, `notConnected`, `officeCompany`, `licenceLapsed`, `notSeatChecked`, `badNonce`, `badRequest`.

Joining takes no seat.

## 3. Seats

`claim` and `renew` gain an optional `signIn`; `claim` also gains `replaceMine`. Without them the bytes are what they
were. Both may weigh 16 KiB.

| Company's setting | New phone, no sign-in | New phone, signed in | Phone holding a seat by key |
| --- | --- | --- | --- |
| No directory, or off | as before | sign-in ignored, no person kept | as before |
| Allowed | as before | seat with a person | as before |
| Required | `signInRequired` | seat with a person | keeps it |

- A phone that took its seat by signing in needs a sign-in every time, after the seat is freed or lapses too.
- A token that doesn't pass is `signInRefused`, never treated as no token.
- A signed-in seat's lease runs 7 days. The grace stays 14, so the lease format doesn't change.
- `full` carries `yours` when the person holds seats on other phones. Claiming again with `replaceMine: true` frees the
  one seen longest ago, only if that makes room.
- As with every refusal, a phone keeps the lease it holds. A build from before this reads the two new refusals as no answer.

## 4. Connecting a directory

The directory id comes from a checked ID token (our portal's client id and the nonce it sent), never from the address
Microsoft's approval page returns to. The person must be a member of the directory and hold Global, Application or Cloud
Application Administrator (`wids`, which the registration has to ask for). A directory another company has is refused;
only the vendor may add a second company to it.
