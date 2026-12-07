// Package dayrun defines the signed run an office sends a phone for one business day — the
// technician's stops in order — and the phone's signed receipt for it (Contracts/day-runs.md).
//
// A run is information: the day's jobs in the order the office planned them, with times and
// site addresses. Verifying one authorises keeping it and showing it as the day's run. It never
// edits, starts or reorders a job, and it changes nothing a phone is entitled to. Unlike a job
// update, a run names a day, not a job, and a higher revision for the same day replaces it.
package dayrun

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strconv"
	"time"
	"unicode/utf8"

	"avenkin.dev/mobilecore/officepreview"
	"github.com/syncthing/syncthing/lib/protocol"
)

const (
	// Domain and ReceiptDomain separate the two signatures from every other Avenkin signature.
	// The signed bytes are the domain, one zero byte, then the exact payload bytes.
	Domain        = "Avenkin.DayRun.v1"
	ReceiptDomain = "Avenkin.DayRunReceipt.v1"

	Kind        = "avenkin.day-run"
	ReceiptKind = "avenkin.day-run-receipt"

	OutcomeReceived = "received"

	// Where a received run stands to what the phone holds for its day.
	StandingCurrent    = "current"
	StandingSuperseded = "superseded"

	MaximumMessage       = 16384
	MaximumStops         = 30
	MaximumTitleBytes    = 200
	MaximumAddressBytes  = 500
	MaximumLifetime      = 2 * 86400
	MaximumIssueSkew     = 300
	MaximumOffsetMinutes = 18 * 60
	maximumSafeInteger   = int64(9007199254740991)
)

var (
	ErrMalformed = errors.New("malformed day run message")
	ErrSignature = errors.New("invalid day run signature")
	ErrAuthority = errors.New("day run is for another binding")
	ErrFields    = errors.New("invalid day run fields")
	ErrTime      = errors.New("day run is not currently valid")
	ErrOther     = errors.New("day run receipt is for another run")
)

// Stop is one job on the day's run. Every member is always present.
type Stop struct {
	// JobID is the office's identifier for the job: the `job_id` of its format-2 job file.
	JobID string `json:"jobID"`
	// Title is one line; Address may be empty.
	Title   string `json:"title"`
	Address string `json:"address"`
	// StartsAt is seconds since 1970, or 0 for a job with a day and no time. EndsAt is later
	// than StartsAt, or 0 when no end is known.
	StartsAt int64 `json:"startsAt"`
	EndsAt   int64 `json:"endsAt"`
	// Lead is 1 when the job file went to this phone, 0 when this technician is crew on a job
	// whose file went to another phone.
	Lead int64 `json:"lead"`
}

// Run is the closed payload. Every member is always present; Stops may be empty, which clears
// the day.
type Run struct {
	Version           int    `json:"version"`
	Kind              string `json:"kind"`
	RunID             string `json:"runID"`
	OrganizationID    string `json:"organizationID"`
	EnrolmentID       string `json:"enrolmentID"`
	OfficeID          string `json:"officeID"`
	Generation        int64  `json:"generation"`
	OfficeTransportID string `json:"officeTransportID"`
	PhoneTransportID  string `json:"phoneTransportID"`
	// Day is the business day, YYYY-MM-DD, and UTCOffsetMinutes the business zone's offset
	// from UTC that day, so a phone in another zone can say the office's clock time.
	Day              string `json:"day"`
	UTCOffsetMinutes int64  `json:"utcOffsetMinutes"`
	// Revision orders the runs for one day; a higher one replaces a lower one.
	Revision  int64  `json:"revision"`
	IssuedAt  int64  `json:"issuedAt"`
	ExpiresAt int64  `json:"expiresAt"`
	Stops     []Stop `json:"stops"`
}

// Receipt is the phone's signed statement that it verified one run and committed it durably.
// It is not the technician having looked at it.
type Receipt struct {
	Version          int    `json:"version"`
	Kind             string `json:"kind"`
	RunID            string `json:"runID"`
	RunSHA256        string `json:"runSHA256"`
	OrganizationID   string `json:"organizationID"`
	EnrolmentID      string `json:"enrolmentID"`
	OfficeID         string `json:"officeID"`
	Generation       int64  `json:"generation"`
	PhoneTransportID string `json:"phoneTransportID"`
	Day              string `json:"day"`
	Revision         int64  `json:"revision"`
	Outcome          string `json:"outcome"`
	Standing         string `json:"standing"`
	ReceivedAt       int64  `json:"receivedAt"`
}

var runFields = []string{"version", "kind", "runID", "organizationID", "enrolmentID", "officeID", "generation", "officeTransportID", "phoneTransportID", "day", "utcOffsetMinutes", "revision", "issuedAt", "expiresAt", "stops"}
var stopFields = []string{"jobID", "title", "address", "startsAt", "endsAt", "lead"}
var receiptFields = []string{"version", "kind", "runID", "runSHA256", "organizationID", "enrolmentID", "officeID", "generation", "phoneTransportID", "day", "revision", "outcome", "standing", "receivedAt"}

type envelope struct {
	Payload   string `json:"payload"`
	Signature string `json:"signature"`
}

// Trust must come from a freshly verified vendor-rooted office peer binding, never the message.
type Trust struct {
	OrganizationID, EnrolmentID, OfficeID, OfficeTransportID, PhoneTransportID string
	Generation                                                                 int64
	OfficeApplicationKey                                                       ed25519.PublicKey
}

// Verified is a run that passed every check, and the digest of its exact payload bytes.
type Verified struct {
	Payload       Run
	PayloadSHA256 string
}

// Digest is the lower-case hex SHA-256 of exact bytes.
func Digest(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}

// SigningInput is the exact bytes a signature covers: the domain, one zero byte, the payload.
func SigningInput(domain string, payload []byte) []byte {
	return append(append([]byte(domain), 0), payload...)
}

// closedRun is the run's own form check: one object holding exactly the run's members, each
// once, each a string or a plain integer — except `stops`, an array of at most MaximumStops
// objects that each hold exactly a stop's members on the same terms — and nothing after it.
// Office payloads are flat everywhere else; this is the one nested member, and it is held to
// the same closedness.
func closedRun(data []byte) bool {
	d := json.NewDecoder(bytes.NewReader(data))
	d.UseNumber()
	if t, e := d.Token(); e != nil || t != json.Delim('{') {
		return false
	}
	seen := map[string]bool{}
	allowed := map[string]bool{}
	for _, f := range runFields {
		allowed[f] = true
	}
	for d.More() {
		t, e := d.Token()
		name, ok := t.(string)
		if e != nil || !ok || seen[name] || !allowed[name] {
			return false
		}
		seen[name] = true
		if name == "stops" {
			if !closedStops(d) {
				return false
			}
			continue
		}
		if !scalar(d) {
			return false
		}
	}
	if t, e := d.Token(); e != nil || t != json.Delim('}') || len(seen) != len(allowed) {
		return false
	}
	_, e := d.Token()
	return e != nil
}

func scalar(d *json.Decoder) bool {
	t, e := d.Token()
	if e != nil {
		return false
	}
	switch v := t.(type) {
	case string:
		return true
	case json.Number:
		_, e = strconv.ParseInt(string(v), 10, 64)
		return e == nil
	default:
		return false
	}
}

func closedStops(d *json.Decoder) bool {
	if t, e := d.Token(); e != nil || t != json.Delim('[') {
		return false
	}
	count := 0
	for d.More() {
		count++
		if count > MaximumStops {
			return false
		}
		if t, e := d.Token(); e != nil || t != json.Delim('{') {
			return false
		}
		seen := map[string]bool{}
		for d.More() {
			t, e := d.Token()
			name, ok := t.(string)
			if e != nil || !ok || seen[name] || !contains(stopFields, name) || !scalar(d) {
				return false
			}
			seen[name] = true
		}
		if t, e := d.Token(); e != nil || t != json.Delim('}') || len(seen) != len(stopFields) {
			return false
		}
	}
	t, e := d.Token()
	return e == nil && t == json.Delim(']')
}

func contains(list []string, s string) bool {
	for _, item := range list {
		if item == s {
			return true
		}
	}
	return false
}

func seal(payload, signature []byte) (string, error) {
	if len(signature) != ed25519.SignatureSize {
		return "", ErrSignature
	}
	out, e := json.Marshal(envelope{base64.StdEncoding.EncodeToString(payload), base64.StdEncoding.EncodeToString(signature)})
	if e != nil {
		return "", e
	}
	if len(out) > MaximumMessage {
		return "", ErrMalformed
	}
	return string(out), nil
}

func open(text, domain string, key ed25519.PublicKey, closed func([]byte) bool) ([]byte, error) {
	if len(text) == 0 || len(text) > MaximumMessage || !officepreview.Flat([]byte(text), []string{"payload", "signature"}) {
		return nil, ErrMalformed
	}
	var e envelope
	if json.Unmarshal([]byte(text), &e) != nil {
		return nil, ErrMalformed
	}
	payload, err := base64.StdEncoding.Strict().DecodeString(e.Payload)
	if err != nil || base64.StdEncoding.EncodeToString(payload) != e.Payload {
		return nil, ErrMalformed
	}
	signature, err := base64.StdEncoding.Strict().DecodeString(e.Signature)
	if err != nil || len(signature) != ed25519.SignatureSize || base64.StdEncoding.EncodeToString(signature) != e.Signature {
		return nil, ErrMalformed
	}
	if len(key) != ed25519.PublicKeySize || !ed25519.Verify(key, SigningInput(domain, payload), signature) {
		return nil, ErrSignature
	}
	if !closed(payload) {
		return nil, ErrMalformed
	}
	return payload, nil
}

func flatReceipt(b []byte) bool { return officepreview.Flat(b, receiptFields) }

func safeIdentifier(s string) bool {
	if len(s) == 0 || len(s) > 80 || s == "." || s == ".." {
		return false
	}
	for _, c := range []byte(s) {
		if !(c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '.' || c == '_' || c == '-') {
			return false
		}
	}
	return true
}

func lowerHex(s string, n int) bool {
	if len(s) != n {
		return false
	}
	for _, c := range []byte(s) {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func transportID(s string) bool {
	id, e := protocol.DeviceIDFromString(s)
	return e == nil && id != protocol.EmptyDeviceID && id.String() == s
}

func instant(n int64) bool { return n > 0 && n <= maximumSafeInteger }

// line is valid UTF-8 within a byte limit with no control character at all. The empty string
// is a line.
func line(s string, max int) bool {
	if len(s) > max || !utf8.ValidString(s) {
		return false
	}
	for _, r := range s {
		if r < 0x20 || r >= 0x7f && r <= 0x9f || r == 0x2028 || r == 0x2029 {
			return false
		}
	}
	return true
}

// calendarDay is a date written YYYY-MM-DD.
func calendarDay(s string) bool {
	t, e := time.Parse("2006-01-02", s)
	return e == nil && t.Format("2006-01-02") == s
}

func (s Stop) valid() bool {
	return safeIdentifier(s.JobID) && s.Title != "" && line(s.Title, MaximumTitleBytes) && line(s.Address, MaximumAddressBytes) &&
		s.StartsAt >= 0 && s.StartsAt <= maximumSafeInteger && s.EndsAt >= 0 && s.EndsAt <= maximumSafeInteger &&
		(s.EndsAt == 0 || s.StartsAt > 0 && s.EndsAt > s.StartsAt) && (s.Lead == 0 || s.Lead == 1)
}

func (r Run) valid() bool {
	if !(r.Version == 1 && r.Kind == Kind && lowerHex(r.RunID, 32) && safeIdentifier(r.OrganizationID) &&
		safeIdentifier(r.EnrolmentID) && safeIdentifier(r.OfficeID) && instant(r.Generation) &&
		transportID(r.OfficeTransportID) && transportID(r.PhoneTransportID) && calendarDay(r.Day) &&
		r.UTCOffsetMinutes >= -MaximumOffsetMinutes && r.UTCOffsetMinutes <= MaximumOffsetMinutes &&
		instant(r.Revision) && instant(r.IssuedAt) && instant(r.ExpiresAt) && r.ExpiresAt > r.IssuedAt &&
		r.ExpiresAt-r.IssuedAt <= MaximumLifetime && r.Stops != nil && len(r.Stops) <= MaximumStops) {
		return false
	}
	jobs := map[string]bool{}
	for _, s := range r.Stops {
		if !s.valid() || jobs[s.JobID] {
			return false
		}
		jobs[s.JobID] = true
	}
	return true
}

// Sign signs a run with a key held in process.
func Sign(r Run, officeKey ed25519.PrivateKey) (string, error) {
	if len(officeKey) != ed25519.PrivateKeySize {
		return "", ErrSignature
	}
	if !r.valid() {
		return "", ErrFields
	}
	payload, e := json.Marshal(r)
	if e != nil {
		return "", e
	}
	return seal(payload, ed25519.Sign(officeKey, SigningInput(Domain, payload)))
}

// SignPayload signs exact payload bytes the caller built, so nothing is re-encoded between an
// office's record of a run and what a phone verifies. It is for a process that holds the office
// application key on behalf of one that does not: the payload is checked as a verifier would
// check it, must name officeID, be issued no later than a few minutes from now, and not have
// expired.
func SignPayload(payload []byte, officeKey ed25519.PrivateKey, officeID string, now int64) (string, error) {
	if len(officeKey) != ed25519.PrivateKeySize {
		return "", ErrSignature
	}
	if len(payload) == 0 || len(payload) > MaximumMessage || !closedRun(payload) {
		return "", ErrMalformed
	}
	var r Run
	if json.Unmarshal(payload, &r) != nil {
		return "", ErrMalformed
	}
	if !r.valid() {
		return "", ErrFields
	}
	if officeID == "" || r.OfficeID != officeID {
		return "", ErrAuthority
	}
	if r.IssuedAt > now+MaximumIssueSkew || now >= r.ExpiresAt {
		return "", ErrTime
	}
	return seal(payload, ed25519.Sign(officeKey, SigningInput(Domain, payload)))
}

// Read is the phone's check: the office application key from the binding signed these exact
// bytes, they are for this binding, every field is in form, and the run is inside its window.
func Read(message string, trust Trust, now int64) (Verified, error) {
	var empty Verified
	payload, e := open(message, Domain, trust.OfficeApplicationKey, closedRun)
	if e != nil {
		return empty, e
	}
	var r Run
	if json.Unmarshal(payload, &r) != nil {
		return empty, ErrMalformed
	}
	if r.OrganizationID != trust.OrganizationID || r.EnrolmentID != trust.EnrolmentID || r.OfficeID != trust.OfficeID ||
		r.Generation != trust.Generation || r.OfficeTransportID != trust.OfficeTransportID || r.PhoneTransportID != trust.PhoneTransportID {
		return empty, ErrAuthority
	}
	if !r.valid() {
		return empty, ErrFields
	}
	if now < r.IssuedAt || now >= r.ExpiresAt {
		return empty, ErrTime
	}
	return Verified{r, Digest(payload)}, nil
}

// Standing is where an arriving run stands to the one a phone holds for the same day.
type Standing int

const (
	// Current: nothing is held for the day, or a lower revision is. The arriving run is the
	// day's run now.
	Current Standing = iota
	// Same: these exact bytes are held already. The same receipt is given again.
	Same
	// Superseded: a higher revision is held. The arriving run is kept as earlier and receipted,
	// and the held one stays the day's run.
	Superseded
	// Conflict: other bytes are held at this day and revision. The first stays; this is
	// refused and gets no receipt.
	Conflict
)

// Stands compares an arriving run with the revision and payload digest held for its day, or
// revision 0 and the empty string when none is held.
func Stands(heldRevision int64, heldSHA256 string, arriving Verified) Standing {
	switch {
	case heldSHA256 == "" || arriving.Payload.Revision > heldRevision:
		return Current
	case arriving.Payload.Revision < heldRevision:
		return Superseded
	case heldSHA256 == arriving.PayloadSHA256:
		return Same
	default:
		return Conflict
	}
}

// ---------------------------------------------------------------------------------------------
// The receipt
// ---------------------------------------------------------------------------------------------

func (r Receipt) valid() bool {
	return r.Version == 1 && r.Kind == ReceiptKind && lowerHex(r.RunID, 32) && lowerHex(r.RunSHA256, 64) &&
		safeIdentifier(r.OrganizationID) && safeIdentifier(r.EnrolmentID) && safeIdentifier(r.OfficeID) && instant(r.Generation) &&
		transportID(r.PhoneTransportID) && calendarDay(r.Day) && instant(r.Revision) && r.Outcome == OutcomeReceived &&
		(r.Standing == StandingCurrent || r.Standing == StandingSuperseded) && instant(r.ReceivedAt)
}

// ReceiptFor is the receipt a phone gives for a run it has verified and committed. standing is
// StandingCurrent unless a higher revision for the day was already held.
func ReceiptFor(v Verified, standing string, receivedAt int64) Receipt {
	r := v.Payload
	return Receipt{1, ReceiptKind, r.RunID, v.PayloadSHA256, r.OrganizationID, r.EnrolmentID, r.OfficeID, r.Generation,
		r.PhoneTransportID, r.Day, r.Revision, OutcomeReceived, standing, receivedAt}
}

// ReceiptPayload is the exact bytes a phone signs. The phone application key lives in
// device-only storage outside the transport, so signing is in two steps: these bytes, signed
// under ReceiptDomain (see SigningInput), then SealReceipt.
func ReceiptPayload(r Receipt) ([]byte, error) {
	if !r.valid() {
		return nil, ErrFields
	}
	return json.Marshal(r)
}

// SealReceipt wraps a receipt payload with the signature the phone application key made.
func SealReceipt(payload, signature []byte) (string, error) {
	var r Receipt
	if !flatReceipt(payload) || json.Unmarshal(payload, &r) != nil || !r.valid() {
		return "", ErrMalformed
	}
	return seal(payload, signature)
}

// SignReceipt does both steps for a key held in process.
func SignReceipt(r Receipt, phoneKey ed25519.PrivateKey) (string, error) {
	payload, e := ReceiptPayload(r)
	if e != nil || len(phoneKey) != ed25519.PrivateKeySize {
		return "", ErrFields
	}
	return seal(payload, ed25519.Sign(phoneKey, SigningInput(ReceiptDomain, payload)))
}

// Sent is the office's own record of the run a receipt must be for.
type Sent struct {
	RunID, RunSHA256                      string
	OrganizationID, EnrolmentID, OfficeID string
	Generation                            int64
	PhoneTransportID, Day                 string
	Revision                              int64
}

// SentFor is the record an office keeps of a run it signed.
func SentFor(v Verified) Sent {
	r := v.Payload
	return Sent{r.RunID, v.PayloadSHA256, r.OrganizationID, r.EnrolmentID, r.OfficeID, r.Generation, r.PhoneTransportID, r.Day, r.Revision}
}

// ReadReceipt is the office's check: signed by the phone application key from the binding,
// never from the receipt, and for exactly the run the office sent.
func ReadReceipt(message string, phoneKey ed25519.PublicKey, sent Sent) (Receipt, error) {
	var r Receipt
	payload, e := open(message, ReceiptDomain, phoneKey, flatReceipt)
	if e != nil {
		return r, e
	}
	if json.Unmarshal(payload, &r) != nil {
		return Receipt{}, ErrMalformed
	}
	if !r.valid() {
		return Receipt{}, ErrFields
	}
	if r.RunID != sent.RunID || r.RunSHA256 != sent.RunSHA256 || r.OrganizationID != sent.OrganizationID ||
		r.EnrolmentID != sent.EnrolmentID || r.OfficeID != sent.OfficeID || r.Generation != sent.Generation ||
		r.PhoneTransportID != sent.PhoneTransportID || r.Day != sent.Day || r.Revision != sent.Revision {
		return Receipt{}, ErrOther
	}
	return r, nil
}
