package officepreview

// The company AI key at an office (Contracts/office-ai-key.md): the two things the office needs
// the administrator key for, and only those. The key stays here; the desktop gets a signature.
import (
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"strings"
)

const (
	// officeSealingKeyDomain and officeSealingKeyMessage are what the administrator key signs to
	// derive the office's X25519 sealing key (Contracts/office-ai-key.md, "The office's sealing
	// key"). Ed25519 is deterministic, so the same key always gives the same sealing key.
	officeSealingKeyDomain  = "Avenkin.OfficeSealingKey.v1\x00"
	officeSealingKeyMessage = "avenkin.office-sealing-key.v1"
	// officeAIKeyDomain is the signature domain of a request to the licence service.
	officeAIKeyDomain = "Avenkin.OfficeAIKey.v1\x00"
	officeAIKeyFormat = "avenkin.office-ai-key"
	// maximumOfficeAIKeyText bounds the signed text: a set request's sealed key is the largest
	// field, and a few kilobytes is far above any real one.
	maximumOfficeAIKeyText = 16384
)

// OfficeSealingSignature is the administrator key's signature the office's sealing key is
// derived from, under a vendor-signed profile that names this computer's administrator key. It
// is the sealing key's seed: the desktop derives the key from it in memory and sends it nowhere.
func (a Authority) OfficeSealingSignature(profileDocument string, now int64) (signature []byte, administratorPublicKey string, e error) {
	administrator, e := a.Administrator(profileDocument, now)
	if e != nil {
		return nil, "", e
	}
	return sealingSignature(administrator.Sign), base64.StdEncoding.EncodeToString(administrator.PublicKey), nil
}

// SignOfficeAIKeyRequest signs a request's signed text (Contracts/office-ai-key.md, "Requests")
// with the administrator key, after checking it is one: the format and version, this profile,
// this administrator key, and one of the three actions. The desktop builds the text; what the
// key will put its name to is checked here.
func (a Authority) SignOfficeAIKeyRequest(profileDocument, signedText string, now int64) ([]byte, error) {
	administrator, e := a.Administrator(profileDocument, now)
	if e != nil {
		return nil, e
	}
	if e := checkOfficeAIKeyText(signedText, administrator.ProfileID, administrator.PublicKey); e != nil {
		return nil, e
	}
	return administrator.Sign(append([]byte(officeAIKeyDomain), signedText...)), nil
}

func sealingSignature(sign func([]byte) []byte) []byte {
	return sign([]byte(officeSealingKeyDomain + officeSealingKeyMessage))
}

// checkOfficeAIKeyText accepts only the ten-line signed text of a request for this profile and
// this administrator key.
func checkOfficeAIKeyText(text, profileID string, administrator ed25519.PublicKey) error {
	if len(text) > maximumOfficeAIKeyText {
		return errors.New("that office AI key request is too large")
	}
	lines := strings.Split(text, "\n")
	if len(lines) != 10 || lines[0] != officeAIKeyFormat || lines[1] != "1" {
		return errors.New("that is not an office AI key request")
	}
	if lines[2] != profileID {
		return errors.New("that office AI key request is for another profile")
	}
	if lines[3] != base64.StdEncoding.EncodeToString(administrator) {
		return errors.New("that office AI key request names another administrator key")
	}
	switch lines[5] {
	case "register", "remove":
		if lines[6] != "" {
			return errors.New("that office AI key request carries a key it should not")
		}
	case "set":
		if lines[6] == "" {
			return errors.New("that office AI key request has no key to set")
		}
	default:
		return errors.New("that office AI key request has an unknown action")
	}
	return nil
}
