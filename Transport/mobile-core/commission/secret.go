package commission

// The company secret in a version 2 approval (Contracts/commissioning.md §2.6). An office that
// holds its company's secret (opened from the profile's `credentials.officeCompanySecret`) seals
// it to the X25519 key the phone made for this one exchange, so the secret is never in clear in
// the approval, in a log or in a file carried by hand. The phone keeps it exactly as it keeps the
// secret from an activation file, and every credential the profile seals under it then opens.

import (
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"io"

	"golang.org/x/crypto/chacha20poly1305"
)

const (
	// SecretDomain is the HKDF info and the first line of the authenticated data. Never change it.
	SecretDomain = "avenkin.commission-secret.v1"
	// CompanySecretLength is the company secret's length in bytes.
	CompanySecretLength = 32
	// secretBoxLength: the ephemeral public key, the nonce, the secret and the tag.
	secretBoxLength = 32 + chacha20poly1305.NonceSize + CompanySecretLength + chacha20poly1305.Overhead
)

// SealingKey says whether text is an X25519 public key a box can be sealed to: standard padded
// base64 of 32 bytes that round-trips, and not a low-order point that would make the shared
// secret zero (those are refused when the box is sealed; here, the all-zero key).
func SealingKey(text string) bool {
	raw, e := base64.StdEncoding.Strict().DecodeString(text)
	if e != nil || len(raw) != 32 || base64.StdEncoding.EncodeToString(raw) != text {
		return false
	}
	_, e = ecdh.X25519().NewPublicKey(raw)
	zero := true
	for _, b := range raw {
		zero = zero && b == 0
	}
	return e == nil && !zero
}

func wellFormedSecretBox(text string) bool {
	raw, e := base64.StdEncoding.Strict().DecodeString(text)
	return e == nil && len(raw) == secretBoxLength && base64.StdEncoding.EncodeToString(raw) == text
}

// secretAuthenticated binds a box to one exchange and one enrolment: the domain, the invitation
// digest, the redemption digest and the enrolment identifier, one per line.
func secretAuthenticated(invitationSHA256, redemptionSHA256, enrolmentID string) []byte {
	return []byte(SecretDomain + "\n" + invitationSHA256 + "\n" + redemptionSHA256 + "\n" + enrolmentID)
}

// secretCipher is X25519, then HKDF-SHA256 with the ephemeral public key then the recipient's as
// salt and the domain as info, to a ChaCha20-Poly1305 key. A shared secret of zero is refused.
func secretCipher(own *ecdh.PrivateKey, peer *ecdh.PublicKey, ephemeral, recipient []byte) ([]byte, error) {
	shared, e := own.ECDH(peer)
	if e != nil {
		return nil, errors.New("invalid sealing key")
	}
	return hkdf.Key(sha256.New, shared, append(append([]byte{}, ephemeral...), recipient...), SecretDomain, chacha20poly1305.KeySize)
}

// SealCompanySecret seals the 32-byte company secret to a redemption's phoneSealingKey, for the
// approval of exactly that exchange. The box is standard base64 of the ephemeral public key, the
// 12-byte nonce and the ciphertext with its tag.
func SealCompanySecret(secret []byte, r Redemption, invitationSHA256, redemptionSHA256 string) (string, error) {
	return sealCompanySecret(secret, r, invitationSHA256, redemptionSHA256, rand.Reader)
}

func sealCompanySecret(secret []byte, r Redemption, invitationSHA256, redemptionSHA256 string, random io.Reader) (string, error) {
	if len(secret) != CompanySecretLength || r.Version != 2 || !SealingKey(r.PhoneSealingKey) ||
		!hexDigest(invitationSHA256) || !hexDigest(redemptionSHA256) || !safeIdentifier(r.EnrolmentID) {
		return "", errors.New("cannot seal the company secret for this redemption")
	}
	raw, _ := base64.StdEncoding.DecodeString(r.PhoneSealingKey)
	recipient, e := ecdh.X25519().NewPublicKey(raw)
	if e != nil {
		return "", errors.New("invalid sealing key")
	}
	// Read from `random` rather than GenerateKey, which ignores its reader: the fixtures need the
	// same box every time.
	seed := make([]byte, 32)
	if _, e = io.ReadFull(random, seed); e != nil {
		return "", e
	}
	ephemeral, e := ecdh.X25519().NewPrivateKey(seed)
	if e != nil {
		return "", e
	}
	key, e := secretCipher(ephemeral, recipient, ephemeral.PublicKey().Bytes(), raw)
	if e != nil {
		return "", e
	}
	aead, e := chacha20poly1305.New(key)
	if e != nil {
		return "", e
	}
	nonce := make([]byte, chacha20poly1305.NonceSize)
	if _, e = io.ReadFull(random, nonce); e != nil {
		return "", e
	}
	out := append(append(ephemeral.PublicKey().Bytes(), nonce...),
		aead.Seal(nil, nonce, secret, secretAuthenticated(invitationSHA256, redemptionSHA256, r.EnrolmentID))...)
	return base64.StdEncoding.EncodeToString(out), nil
}

// OpenCompanySecret opens an approval's companySecretBox with the private half of the phone's
// sealing key for this exchange (32 raw bytes). It returns nil and no error when the approval
// carries no secret (version 1, or an empty box), and an error when a box does not open.
func OpenCompanySecret(a Approval, phoneSealingPrivate []byte) ([]byte, error) {
	if a.CompanySecretBox == nil || *a.CompanySecretBox == "" {
		return nil, nil
	}
	raw, e := base64.StdEncoding.Strict().DecodeString(*a.CompanySecretBox)
	if e != nil || len(raw) != secretBoxLength {
		return nil, errors.New("invalid company secret box")
	}
	own, e := ecdh.X25519().NewPrivateKey(phoneSealingPrivate)
	if e != nil {
		return nil, errors.New("invalid sealing key")
	}
	ephemeral, e := ecdh.X25519().NewPublicKey(raw[:32])
	if e != nil {
		return nil, errors.New("invalid company secret box")
	}
	key, e := secretCipher(own, ephemeral, raw[:32], own.PublicKey().Bytes())
	if e != nil {
		return nil, e
	}
	aead, e := chacha20poly1305.New(key)
	if e != nil {
		return nil, e
	}
	nonce := raw[32 : 32+chacha20poly1305.NonceSize]
	secret, e := aead.Open(nil, nonce, raw[32+chacha20poly1305.NonceSize:],
		secretAuthenticated(a.InvitationSHA256, a.RedemptionSHA256, a.EnrolmentID))
	if e != nil || len(secret) != CompanySecretLength {
		return nil, errors.New("the company secret does not open with this phone's key")
	}
	return secret, nil
}
