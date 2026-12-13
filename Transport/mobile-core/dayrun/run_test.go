package dayrun

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func must[T any](v T, e error) T {
	if e != nil {
		panic(e)
	}
	return v
}

func refused(t *testing.T, name string, e error, want error) {
	t.Helper()
	if e == nil || !errors.Is(e, want) {
		t.Fatalf("%s: got %v, want %v", name, e, want)
	}
}

var (
	office = fixtureKey("Avenkin public fixture office key v1")
	phone  = fixtureKey("Avenkin public fixture phone key v1")
)

// resign changes a signed message's payload as text and signs the result, so a case can carry
// something Sign itself would refuse.
func resign(t *testing.T, message, domain string, key ed25519.PrivateKey, old, new string) string {
	t.Helper()
	var e envelope
	if json.Unmarshal([]byte(message), &e) != nil {
		t.Fatal("not an envelope")
	}
	payload := string(must(base64.StdEncoding.DecodeString(e.Payload)))
	if !strings.Contains(payload, old) {
		t.Fatalf("%q is not in %s", old, payload)
	}
	changed := []byte(strings.Replace(payload, old, new, 1))
	return must(seal(changed, ed25519.Sign(key, SigningInput(domain, changed))))
}

func TestTheGoldenFixturesAreCurrentAndReadBack(t *testing.T) {
	files := must(Fixtures())
	for name, want := range files {
		path := filepath.Join("..", "..", "..", "Contracts", "fixtures", name)
		if os.Getenv("UPDATE_WRITE_FIXTURES") == "1" {
			if e := os.WriteFile(path, want, 0644); e != nil {
				t.Fatal(e)
			}
		}
		got, e := os.ReadFile(path)
		if e != nil || string(got) != string(want) {
			t.Fatalf("%s is not what Fixtures makes; regenerate with UPDATE_WRITE_FIXTURES=1 (%v)", name, e)
		}
	}
	if len(files) != 3 {
		t.Fatalf("%d fixtures", len(files))
	}
	first := must(Read(string(files["day-run-v1.json"]), FixtureTrust(), FixtureNow))
	second := must(Read(string(files["day-run-revision-2-v1.json"]), FixtureTrust(), FixtureNow))
	if first.Payload.Day != "2027-01-15" || first.Payload.Revision != 1 || len(first.Payload.Stops) != 3 ||
		first.Payload.Stops[0].JobID != "job-2031" || first.Payload.Stops[2].Lead != 0 || first.Payload.Stops[2].StartsAt != 0 {
		t.Fatalf("%+v", first.Payload)
	}
	if second.Payload.Day != first.Payload.Day || second.Payload.Revision != 2 || len(second.Payload.Stops) != 2 {
		t.Fatalf("%+v", second.Payload)
	}
	r := must(ReadReceipt(string(files["day-run-receipt-v1.json"]), phone.Public().(ed25519.PublicKey), SentFor(first)))
	if r.Standing != StandingCurrent || r.ReceivedAt != FixtureNow+60 || r.Outcome != OutcomeReceived {
		t.Fatalf("%+v", r)
	}
}

func TestARunIsTheOfficesForThisBindingAndInsideItsWindow(t *testing.T) {
	message := string(must(Fixtures())["day-run-v1.json"])
	trust := FixtureTrust()
	run := FixtureRuns()[0]

	_, e := Read(message, trust, run.IssuedAt-1)
	refused(t, "before it was issued", e, ErrTime)
	_, e = Read(message, trust, run.ExpiresAt)
	refused(t, "expired", e, ErrTime)

	other := trust
	other.OfficeApplicationKey = phone.Public().(ed25519.PublicKey)
	_, e = Read(message, other, FixtureNow)
	refused(t, "another office's key", e, ErrSignature)
	for name, change := range map[string]func(*Trust){
		"another organisation": func(t *Trust) { t.OrganizationID = "another-organisation" },
		"another enrolment":    func(t *Trust) { t.EnrolmentID = "another-enrolment" },
		"another office":       func(t *Trust) { t.OfficeID = "another-office" },
		"another generation":   func(t *Trust) { t.Generation = 2 },
		"another phone":        func(t *Trust) { t.PhoneTransportID = trust.OfficeTransportID },
	} {
		changed := trust
		change(&changed)
		_, e := Read(message, changed, FixtureNow)
		refused(t, name, e, ErrAuthority)
	}

	// Another domain's signature over the same bytes is not this one.
	wrong := resign(t, message, "Avenkin.JobUpdate.v1", office, `"version":1`, `"version":1`)
	_, e = Read(wrong, trust, FixtureNow)
	refused(t, "signed under another domain", e, ErrSignature)

	for name, c := range map[string][2]string{
		"an unlisted member":        {`"version":1`, `"version":1,"note":"x"`},
		"an unlisted stop member":   {`"lead":1`, `"lead":1,"phone":"x"`},
		"a stop member missing":     {`,"lead":0`, ``},
		"a fraction":                {`"lead":1`, `"lead":1.0`},
		"stops that are not a list": {`"stops":[`, `"stops":{"a":[`},
		"a member twice":            {`"version":1`, `"version":1,"version":1`},
		"a nested object in a stop": {`"lead":0`, `"lead":{}`},
	} {
		_, e := Read(resign(t, message, Domain, office, c[0], c[1]), trust, FixtureNow)
		refused(t, name, e, ErrMalformed)
	}
	for name, c := range map[string][2]string{
		"a version from later":      {`"version":1`, `"version":2`},
		"an empty title":            {`"title":"Pump alarm check"`, `"title":""`},
		"a title of two lines":      {`"title":"Pump alarm check"`, `"title":"Pump alarm\ncheck"`},
		"an end with no start":      {`"startsAt":0,"endsAt":0`, `"startsAt":0,"endsAt":5`},
		"a lead that is not 0 or 1": {`"lead":0`, `"lead":2`},
		"a day that is not a date":  {`"day":"2027-01-15"`, `"day":"2027-02-30"`},
		"an offset past 18 hours":   {`"utcOffsetMinutes":-300`, `"utcOffsetMinutes":-1081`},
		"one job twice":             {`"jobID":"job-2044"`, `"jobID":"job-2031"`},
		"a job identifier with a /": {`"jobID":"job-2044"`, `"jobID":"job/2044"`},
		"a lifetime past two days":  {`"issuedAt":1799999400`, `"issuedAt":1799980000`},
	} {
		_, e := Read(resign(t, message, Domain, office, c[0], c[1]), trust, FixtureNow)
		refused(t, name, e, ErrFields)
	}
	_, e = Read(resign(t, message, Domain, office, `"stops":[`, `"stops":null,"x":[`), trust, FixtureNow)
	refused(t, "no list of stops", e, ErrMalformed)
}

func TestAnEmptyRunClearsTheDayAndTheStopsAreBounded(t *testing.T) {
	run := FixtureRuns()[1]
	run.Stops = []Stop{}
	v := must(Read(must(Sign(run, office)), FixtureTrust(), FixtureNow))
	if v.Payload.Stops == nil || len(v.Payload.Stops) != 0 {
		t.Fatalf("%+v", v.Payload)
	}
	run.Stops = nil
	_, e := Sign(run, office)
	refused(t, "no stops member", e, ErrFields)

	run.Stops = make([]Stop, MaximumStops+1)
	for i := range run.Stops {
		run.Stops[i] = Stop{JobID: fmt.Sprintf("job-%d", 3000+i), Title: "Stop"}
	}
	_, e = Sign(run, office)
	refused(t, "more stops than the contract allows", e, ErrFields)
	run.Stops = run.Stops[:MaximumStops]
	must(Read(must(Sign(run, office)), FixtureTrust(), FixtureNow))
}

func TestTheKeyHolderSignsOnlyAPayloadItWouldAccept(t *testing.T) {
	trust := FixtureTrust()
	run := FixtureRuns()[0]
	payload := must(json.Marshal(run))
	message := must(SignPayload(payload, office, trust.OfficeID, FixtureNow))
	v := must(Read(message, trust, FixtureNow))
	if v.PayloadSHA256 != Digest(payload) {
		t.Fatal("the payload was re-encoded")
	}
	_, e := SignPayload(payload, office, "office-000000000000000000000000", FixtureNow)
	refused(t, "another office's identity", e, ErrAuthority)
	_, e = SignPayload(payload, office, trust.OfficeID, run.IssuedAt-MaximumIssueSkew-1)
	refused(t, "issued in the future", e, ErrTime)
	_, e = SignPayload(payload, office, trust.OfficeID, run.ExpiresAt)
	refused(t, "already expired", e, ErrTime)
	_, e = SignPayload(payload, office[:10], trust.OfficeID, FixtureNow)
	refused(t, "no key", e, ErrSignature)
	_, e = SignPayload([]byte(`{"version":1}`), office, trust.OfficeID, FixtureNow)
	refused(t, "not the closed payload", e, ErrMalformed)
	untitled := run
	untitled.Stops = append([]Stop{}, run.Stops...)
	untitled.Stops[0].Title = ""
	_, e = SignPayload(must(json.Marshal(untitled)), office, trust.OfficeID, FixtureNow)
	refused(t, "out of form", e, ErrFields)
}

func TestAHigherRevisionReplacesTheDaysRun(t *testing.T) {
	files := must(Fixtures())
	first := must(Read(string(files["day-run-v1.json"]), FixtureTrust(), FixtureNow))
	second := must(Read(string(files["day-run-revision-2-v1.json"]), FixtureTrust(), FixtureNow))
	if Stands(0, "", first) != Current {
		t.Fatal("nothing held: the run is the day's run")
	}
	if Stands(1, first.PayloadSHA256, second) != Current {
		t.Fatal("a higher revision replaces the held one")
	}
	if Stands(2, second.PayloadSHA256, first) != Superseded {
		t.Fatal("a lower revision arriving late does not replace the held one")
	}
	if Stands(1, first.PayloadSHA256, first) != Same {
		t.Fatal("the same bytes twice are one run")
	}
	other := FixtureRuns()[0]
	other.Stops = other.Stops[:1]
	conflicting := must(Read(must(Sign(other, office)), FixtureTrust(), FixtureNow))
	if Stands(1, first.PayloadSHA256, conflicting) != Conflict {
		t.Fatal("other bytes at a held revision are a conflict")
	}
}

func TestAReceiptIsThePhonesAndForExactlyTheRunSent(t *testing.T) {
	files := must(Fixtures())
	phoneKey := phone.Public().(ed25519.PublicKey)
	first := must(Read(string(files["day-run-v1.json"]), FixtureTrust(), FixtureNow))
	sent := SentFor(first)
	receipt := string(files["day-run-receipt-v1.json"])

	// Two steps, as a phone whose key is outside the transport signs.
	payload := must(ReceiptPayload(ReceiptFor(first, StandingSuperseded, FixtureNow+90)))
	sealed := must(SealReceipt(payload, ed25519.Sign(phone, SigningInput(ReceiptDomain, payload))))
	if r := must(ReadReceipt(sealed, phoneKey, sent)); r.Standing != StandingSuperseded {
		t.Fatalf("%+v", r)
	}
	if _, e := SealReceipt([]byte(`{"version":1}`), make([]byte, ed25519.SignatureSize)); !errors.Is(e, ErrMalformed) {
		t.Fatal("sealed something that is not a receipt")
	}
	if _, e := ReceiptPayload(ReceiptFor(first, "read", FixtureNow)); !errors.Is(e, ErrFields) {
		t.Fatal("a standing the contract does not name")
	}

	_, e := ReadReceipt(receipt, office.Public().(ed25519.PublicKey), sent)
	refused(t, "signed by another key", e, ErrSignature)
	// A run is not a receipt, whoever signed it.
	_, e = ReadReceipt(string(files["day-run-v1.json"]), office.Public().(ed25519.PublicKey), sent)
	refused(t, "a run offered as a receipt", e, ErrSignature)

	for name, change := range map[string]func(*Sent){
		"another run":          func(s *Sent) { s.RunID = strings.Repeat("0", 32) },
		"other bytes":          func(s *Sent) { s.RunSHA256 = strings.Repeat("0", 64) },
		"another organisation": func(s *Sent) { s.OrganizationID = "another-organisation" },
		"another enrolment":    func(s *Sent) { s.EnrolmentID = "another-enrolment" },
		"another office":       func(s *Sent) { s.OfficeID = "another-office" },
		"another generation":   func(s *Sent) { s.Generation = 2 },
		"another phone":        func(s *Sent) { s.PhoneTransportID = FixtureTrust().OfficeTransportID },
		"another day":          func(s *Sent) { s.Day = "2027-01-16" },
		"another revision":     func(s *Sent) { s.Revision = 2 },
	} {
		changed := sent
		change(&changed)
		_, e := ReadReceipt(receipt, phoneKey, changed)
		refused(t, name, e, ErrOther)
	}
	_, e = ReadReceipt(resign(t, receipt, ReceiptDomain, phone, `"outcome":"received"`, `"outcome":"read"`), phoneKey, sent)
	refused(t, "an outcome the contract does not name", e, ErrFields)
	_, e = ReadReceipt(resign(t, receipt, ReceiptDomain, phone, `"version":1`, `"version":1,"openedAt":1`), phoneKey, sent)
	refused(t, "an unlisted member", e, ErrMalformed)
}
