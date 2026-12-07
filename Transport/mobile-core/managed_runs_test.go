package mobilecore

import (
	"crypto/ed25519"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"avenkin.dev/mobilecore/dayrun"
)

// runFixture is an inbox opened under the fixture binding, with the day-run fixtures.
type runFixture struct {
	*checkInFixture
	files map[string][]byte
	runs  []dayrun.Run
}

func newRunFixture(t *testing.T) *runFixture {
	t.Helper()
	files, err := dayrun.Fixtures()
	if err != nil {
		t.Fatal(err)
	}
	return &runFixture{checkInFixture: newCheckInFixture(t), files: files, runs: dayrun.FixtureRuns()}
}

func (f *runFixture) send(r dayrun.Run, signer ed25519.PrivateKey) string {
	f.t.Helper()
	message, err := dayrun.Sign(r, signer)
	if err != nil {
		f.t.Fatal(err)
	}
	f.put("runs/"+r.RunID+envelopeSuffix, []byte(message))
	return message
}

func (f *runFixture) listed(now int64) []string {
	f.t.Helper()
	pending, err := f.inbox.runsPending(now)
	if err != nil {
		f.t.Fatal(err)
	}
	var ids []string
	for _, p := range pending {
		ids = append(ids, p.ID)
	}
	return ids
}

func TestOnlyARunForThisPhoneThatIsCurrentIsListed(t *testing.T) {
	f := newRunFixture(t)
	now := dayrun.FixtureNow
	if got := f.listed(now); len(got) != 0 {
		t.Fatalf("listed %v from an empty folder", got)
	}
	f.put("runs/"+f.runs[0].RunID+envelopeSuffix, f.files["day-run-v1.json"])
	f.put("runs/"+f.runs[1].RunID+envelopeSuffix, f.files["day-run-revision-2-v1.json"])
	if got := f.listed(now); len(got) != 2 {
		t.Fatalf("listed %v", got)
	}

	change := func(id string, edit func(*dayrun.Run), signer ed25519.PrivateKey) string {
		r := f.runs[1]
		r.RunID = strings.Repeat(id, 32)
		r.Revision = 9
		edit(&r)
		f.send(r, signer)
		return r.RunID
	}
	notListed := map[string]string{
		"signed by another key":  change("a", func(*dayrun.Run) {}, f.phone),
		"for another enrolment":  change("b", func(r *dayrun.Run) { r.EnrolmentID = "another-enrolment" }, f.office),
		"for another generation": change("c", func(r *dayrun.Run) { r.Generation = 2 }, f.office),
		"for another phone":      change("d", func(r *dayrun.Run) { r.PhoneTransportID = r.OfficeTransportID }, f.office),
		"already expired":        change("e", func(r *dayrun.Run) { r.IssuedAt, r.ExpiresAt = now-7200, now-3600 }, f.office),
		"not yet issued":         change("f", func(r *dayrun.Run) { r.IssuedAt = now + 3600 }, f.office),
	}
	// Under another name than its own identifier, something that is not a run at all, and a job
	// update in the runs folder.
	f.put("runs/"+strings.Repeat("1", 32)+envelopeSuffix, f.files["day-run-v1.json"])
	f.put("runs/"+strings.Repeat("2", 32)+envelopeSuffix, []byte(`{"payload":"e30=","signature":"AA=="}`))
	f.put("runs/not-an-identifier"+envelopeSuffix, f.files["day-run-v1.json"])
	got := f.listed(now)
	if len(got) != 2 {
		t.Fatalf("listed %v", got)
	}
	for name, id := range notListed {
		for _, listed := range got {
			if listed == id {
				t.Fatalf("a run %s was listed", name)
			}
		}
	}
	// What can never verify is remembered once; what is only not current waits and is listed
	// when its time comes.
	if len(f.inbox.state.Refused) != 1 {
		t.Fatalf("remembered %d refusals", len(f.inbox.state.Refused))
	}
	if got = f.listed(now + 3600); len(got) != 3 {
		t.Fatalf("listed %v once the later run was current", got)
	}
}

func TestARunIsReceiptedOnceAndOnlyItsReceiptServed(t *testing.T) {
	f := newRunFixture(t)
	now := dayrun.FixtureNow
	first := f.runs[0]
	if _, err := f.inbox.runReceiptPayload(first.RunID, dayrun.StandingCurrent, now+60, now); err == nil {
		t.Fatal("a receipt was offered for a run that is not here")
	}
	f.put("runs/"+first.RunID+envelopeSuffix, f.files["day-run-v1.json"])
	if _, err := f.inbox.runReceiptPayload(first.RunID, "read", now+60, now); err == nil {
		t.Fatal("a receipt was offered for a standing the contract does not name")
	}
	if _, err := f.inbox.runReceiptPayload(first.RunID, dayrun.StandingCurrent, now+60, first.ExpiresAt); err == nil {
		t.Fatal("a receipt was offered for a run that has run out")
	}
	payload, err := f.inbox.runReceiptPayload(first.RunID, dayrun.StandingCurrent, now+60, now)
	if err != nil {
		t.Fatal(err)
	}
	if again, _ := f.inbox.runReceiptPayload(first.RunID, dayrun.StandingSuperseded, now+900, now); string(again) != string(payload) {
		t.Fatal("a second receipt was built for one run")
	}
	name := runReceiptName(first.RunID)
	if _, err = f.inbox.publishRunReceipt(first.RunID, ed25519.Sign(f.office, dayrun.SigningInput(dayrun.ReceiptDomain, payload))); err == nil || f.inbox.outbound(name) {
		t.Fatal("a signature that is not this phone's was accepted")
	}
	envelope, err := f.inbox.publishRunReceipt(first.RunID, ed25519.Sign(f.phone, dayrun.SigningInput(dayrun.ReceiptDomain, payload)))
	if err != nil {
		t.Fatal(err)
	}
	// With the fixture's clock and key it is the golden receipt, and the office reads it.
	if string(envelope) != string(f.files["day-run-receipt-v1.json"]) {
		t.Fatal("the receipt is not the golden receipt")
	}
	verified, err := dayrun.Read(string(f.files["day-run-v1.json"]), dayrun.FixtureTrust(), now)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = dayrun.ReadReceipt(string(envelope), f.phone.Public().(ed25519.PublicKey), dayrun.SentFor(verified)); err != nil {
		t.Fatal(err)
	}
	published, err := os.ReadFile(filepath.Join(f.inbox.records, filepath.FromSlash(name)))
	if err != nil || string(published) != string(envelope) || !f.inbox.outbound(name) {
		t.Fatal("the receipt is not published and in the outbound list")
	}
	for _, refused := range []string{"runs/" + f.runs[1].RunID + envelopeSuffix, "runs/../inbox.json", "runs/" + first.RunID + ".json", "updates/" + first.RunID + envelopeSuffix} {
		if f.inbox.outbound(refused) {
			t.Fatalf("%s would be served", refused)
		}
	}
	// Reopened, the receipt is still the one published.
	reopened := f.open(1, f.bindingSHA256)
	if !reopened.outbound(name) {
		t.Fatal("a relaunch forgot the receipt")
	}
}

func TestARunReceiptIsLetGoOnceTheOfficeHasTakenItsRunAway(t *testing.T) {
	f := newRunFixture(t)
	now := dayrun.FixtureNow
	first, second := f.runs[0], f.runs[1]
	for _, r := range []dayrun.Run{first, second} {
		f.send(r, f.office)
		payload, err := f.inbox.runReceiptPayload(r.RunID, dayrun.StandingCurrent, now+60, now)
		if err != nil {
			t.Fatal(err)
		}
		if r.RunID == second.RunID {
			continue // built and never signed: it is not published
		}
		if _, err = f.inbox.publishRunReceipt(r.RunID, ed25519.Sign(f.phone, dayrun.SigningInput(dayrun.ReceiptDomain, payload))); err != nil {
			t.Fatal(err)
		}
	}
	f.listed(now)
	if !f.inbox.outbound(runReceiptName(first.RunID)) {
		t.Fatal("a receipt went while its run was still in control")
	}
	for _, r := range []dayrun.Run{first, second} {
		if err := os.Remove(filepath.Join(f.inbox.control, "runs", r.RunID+envelopeSuffix)); err != nil {
			t.Fatal(err)
		}
	}
	f.listed(now)
	if f.inbox.outbound(runReceiptName(first.RunID)) {
		t.Fatal("the receipt is still served")
	}
	if _, err := os.Stat(filepath.Join(f.inbox.records, "runs", first.RunID+envelopeSuffix)); !os.IsNotExist(err) {
		t.Fatal("the receipt file is still in records")
	}
	if len(f.inbox.state.RunReceipts) != 0 {
		t.Fatalf("%+v", f.inbox.state.RunReceipts)
	}
}
