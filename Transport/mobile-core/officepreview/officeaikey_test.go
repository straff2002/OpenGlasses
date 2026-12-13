package officepreview

import (
	"crypto/ecdh"
	"crypto/ed25519"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const officeAIKeyFixtures = "../../../Contracts/fixtures/office-ai-key-v1"

type officeAIKeyRequest struct {
	Format                 string `json:"format"`
	Version                int    `json:"version"`
	ProfileID              string `json:"profileId"`
	AdministratorPublicKey string `json:"administratorPublicKey"`
	SealingPublicKey       string `json:"sealingPublicKey"`
	Action                 string `json:"action"`
	SealedKey              string `json:"sealedKey"`
	IssuedAt               int64  `json:"issuedAt"`
	Nonce                  string `json:"nonce"`
	BasedOnGeneration      int64  `json:"basedOnGeneration"`
	Signature              string `json:"signature"`
}

func (r officeAIKeyRequest) signedText() string {
	return strings.Join([]string{r.Format, fmt.Sprint(r.Version), r.ProfileID, r.AdministratorPublicKey,
		r.SealingPublicKey, r.Action, r.SealedKey, fmt.Sprint(r.IssuedAt), r.Nonce, fmt.Sprint(r.BasedOnGeneration)}, "\n")
}

func readFixture(t *testing.T, name string, into any) {
	t.Helper()
	raw, e := os.ReadFile(filepath.Join(officeAIKeyFixtures, name))
	if e != nil {
		t.Fatal(e)
	}
	if e := json.Unmarshal(raw, into); e != nil {
		t.Fatal(e)
	}
}

// The helper's signatures are the office's, byte for byte: the sealing key the desktop derives
// from the helper's signature is the contract's, and each signed request is the fixture's.
func TestTheHelperSignsAsTheContractsFixturesDo(t *testing.T) {
	var vectors struct {
		AdministratorSeed      string `json:"administratorSeed"`
		AdministratorPublicKey string `json:"administratorPublicKey"`
		OfficeSealingPublicKey string `json:"officeSealingPublicKey"`
		ProfileID              string `json:"profileId"`
		Requests               []struct {
			File string `json:"file"`
		} `json:"requests"`
	}
	readFixture(t, "vectors.json", &vectors)
	seed, e := base64.StdEncoding.DecodeString(vectors.AdministratorSeed)
	if e != nil {
		t.Fatal(e)
	}
	admin := ed25519.NewKeyFromSeed(seed)
	if public(admin) != vectors.AdministratorPublicKey {
		t.Fatal("the fixture's administrator seed does not give its public key")
	}
	sign := func(message []byte) []byte { return ed25519.Sign(admin, message) }

	signature := sealingSignature(sign)
	okm, e := hkdf.Key(sha256.New, signature, nil, officeSealingKeyMessage, 32)
	if e != nil {
		t.Fatal(e)
	}
	sealing, e := ecdh.X25519().NewPrivateKey(okm)
	if e != nil {
		t.Fatal(e)
	}
	if got := base64.StdEncoding.EncodeToString(sealing.PublicKey().Bytes()); got != vectors.OfficeSealingPublicKey {
		t.Fatalf("the sealing key from the helper's signature is %s, not the contract's", got)
	}

	if len(vectors.Requests) != 3 {
		t.Fatal("expected the three request fixtures")
	}
	for _, file := range vectors.Requests {
		var request officeAIKeyRequest
		readFixture(t, file.File, &request)
		text := request.signedText()
		if e := checkOfficeAIKeyText(text, vectors.ProfileID, admin.Public().(ed25519.PublicKey)); e != nil {
			t.Fatalf("%s: %v", file.File, e)
		}
		got := base64.StdEncoding.EncodeToString(sign(append([]byte(officeAIKeyDomain), text...)))
		if got != request.Signature {
			t.Fatalf("%s: the helper's signature is not the fixture's", file.File)
		}
	}
}

// Only a request for this profile and this administrator key, in one of the three actions, is
// signed.
func TestTheHelperRefusesAnythingButAnOfficeAIKeyRequestForItsOwnProfile(t *testing.T) {
	var request officeAIKeyRequest
	readFixture(t, "register.request.json", &request)
	admin, _ := base64.StdEncoding.DecodeString(request.AdministratorPublicKey)
	key := ed25519.PublicKey(admin)
	otherPublic, _, _ := ed25519.GenerateKey(rand.Reader)
	cases := map[string]func(r *officeAIKeyRequest) (string, ed25519.PublicKey){
		"another format": func(r *officeAIKeyRequest) (string, ed25519.PublicKey) {
			r.Format = "avenkin.other"
			return r.ProfileID, key
		},
		"another version":   func(r *officeAIKeyRequest) (string, ed25519.PublicKey) { r.Version = 2; return r.ProfileID, key },
		"another profile":   func(r *officeAIKeyRequest) (string, ed25519.PublicKey) { return "another-profile", key },
		"another key":       func(r *officeAIKeyRequest) (string, ed25519.PublicKey) { return r.ProfileID, otherPublic },
		"unknown action":    func(r *officeAIKeyRequest) (string, ed25519.PublicKey) { r.Action = "export"; return r.ProfileID, key },
		"register a key":    func(r *officeAIKeyRequest) (string, ed25519.PublicKey) { r.SealedKey = "box"; return r.ProfileID, key },
		"set without a key": func(r *officeAIKeyRequest) (string, ed25519.PublicKey) { r.Action = "set"; return r.ProfileID, key },
	}
	for name, change := range cases {
		r := request
		profile, administrator := change(&r)
		if checkOfficeAIKeyText(r.signedText(), profile, administrator) == nil {
			t.Errorf("%s: accepted", name)
		}
	}
	if checkOfficeAIKeyText(request.signedText()+"\nmore", request.ProfileID, key) == nil {
		t.Error("an extra line was accepted")
	}
	if checkOfficeAIKeyText(strings.Repeat("x", maximumOfficeAIKeyText+1), request.ProfileID, key) == nil {
		t.Error("an oversized text was accepted")
	}
}

// Through the authority: under a profile that names this computer's administrator key, and not
// under one that names another.
func TestTheSealingSignatureAndRequestNeedAProfileNamingThisAdministrator(t *testing.T) {
	root := t.TempDir()
	o, e := OpenOffice(root)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = AdministratorPublicKey(root, true); e != nil {
		t.Fatal(e)
	}
	admin, _ := administratorKey(root, false)
	vendorPublic, vendor, _ := ed25519.GenerateKey(rand.Reader)
	authority := o.AuthorityWithVendorKeys(map[string]string{"test-vendor": base64.StdEncoding.EncodeToString(vendorPublic)})
	profile := testProfile(t, vendor, admin, "2099-01-01T00:00:00Z")
	const now = int64(1790000000)

	signature, administratorPublic, e := authority.OfficeSealingSignature(profile, now)
	if e != nil || administratorPublic != public(admin) ||
		!ed25519.Verify(admin.Public().(ed25519.PublicKey), []byte(officeSealingKeyDomain+officeSealingKeyMessage), signature) {
		t.Fatal("the sealing signature is not the administrator key's", e)
	}
	again, _, _ := authority.OfficeSealingSignature(profile, now+1)
	if string(again) != string(signature) {
		t.Fatal("the sealing signature changed between calls")
	}

	text := officeAIKeyRequest{Format: officeAIKeyFormat, Version: 1, ProfileID: "profile-1", AdministratorPublicKey: public(admin),
		SealingPublicKey: "c2VhbGluZw==", Action: "register", IssuedAt: now, Nonce: "bm9uY2U=", BasedOnGeneration: 3}.signedText()
	requestSignature, e := authority.SignOfficeAIKeyRequest(profile, text, now)
	if e != nil || !ed25519.Verify(admin.Public().(ed25519.PublicKey), append([]byte(officeAIKeyDomain), text...), requestSignature) {
		t.Fatal("the request was not signed by the administrator key", e)
	}

	_, other, _ := ed25519.GenerateKey(rand.Reader)
	foreign := testProfile(t, vendor, other, "2099-01-01T00:00:00Z")
	if _, _, e := authority.OfficeSealingSignature(foreign, now); e == nil {
		t.Fatal("a profile naming another administrator key gave a sealing signature")
	}
	if _, e := authority.SignOfficeAIKeyRequest(foreign, text, now); e == nil {
		t.Fatal("a profile naming another administrator key got a request signed")
	}
}
