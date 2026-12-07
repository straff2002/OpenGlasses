package dayrun

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"

	"github.com/syncthing/syncthing/lib/protocol"
)

// FixtureNow is the clock every day-run fixture is made at: 2027-01-15 08:00 UTC.
const FixtureNow = int64(1800000000)

func fixtureKey(label string) ed25519.PrivateKey {
	seed := sha256.Sum256([]byte(label))
	return ed25519.NewKeyFromSeed(seed[:])
}

// OfficeID is the office identifier derived from an office application key, as in the peer
// binding.
func OfficeID(officeApplicationKey ed25519.PublicKey) string {
	sum := sha256.Sum256(officeApplicationKey)
	return "office-" + hex.EncodeToString(sum[:12])
}

// FixtureTrust is the binding the fixtures are signed under: the check-in fixtures' own, as
// the job-update fixtures use.
func FixtureTrust() Trust {
	office := fixtureKey("Avenkin public fixture office key v1").Public().(ed25519.PublicKey)
	return Trust{OrganizationID: "fixture-organisation", EnrolmentID: "fixture-enrolment", OfficeID: OfficeID(office),
		OfficeTransportID: protocol.NewDeviceID([]byte("fixture-office-transport")).String(),
		PhoneTransportID:  protocol.NewDeviceID([]byte("fixture-phone-transport")).String(),
		Generation:        1, OfficeApplicationKey: office}
}

// FixtureRuns are the golden runs for one business day, 2027-01-15 in a zone at UTC-5:
// revision 1, sent at 02:50 that morning, with three stops (the golden job at 08:30 for 90
// minutes, a second job at 13:00 with no end, and an all-day stop on a job where this
// technician is crew), and revision 2, sent ten minutes later, after the afternoon job moved to
// 14:30 and the crew stop came off. Both expire at the end of the following day.
func FixtureRuns() []Run {
	t := FixtureTrust()
	// 2027-01-15 00:00 at UTC-5 is 05:00 UTC, three hours before FixtureNow.
	midnight := FixtureNow - 3*3600
	base := func(label string, revision int64, issuedAt int64) Run {
		return Run{Version: 1, Kind: Kind, RunID: Digest([]byte(label))[:32], OrganizationID: t.OrganizationID,
			EnrolmentID: t.EnrolmentID, OfficeID: t.OfficeID, Generation: t.Generation, OfficeTransportID: t.OfficeTransportID,
			PhoneTransportID: t.PhoneTransportID, Day: "2027-01-15", UTCOffsetMinutes: -300, Revision: revision,
			IssuedAt: issuedAt, ExpiresAt: midnight + 2*86400}
	}
	first := base("Avenkin public fixture day run revision 1 v1", 1, FixtureNow-600)
	first.Stops = []Stop{
		{JobID: "job-2031", Title: "Rooftop unit service", Address: "12 Example Street, Fictional Bay 1010", StartsAt: midnight + 8*3600 + 1800, EndsAt: midnight + 10*3600, Lead: 1},
		{JobID: "job-2044", Title: "Pump alarm check", Address: "4 Sample Lane, Fictional Bay 1011", StartsAt: midnight + 13*3600, EndsAt: 0, Lead: 1},
		{JobID: "job-2050", Title: "Heat pump install", Address: "88 Placeholder Road, Fictional Bay 1012", StartsAt: 0, EndsAt: 0, Lead: 0},
	}
	second := base("Avenkin public fixture day run revision 2 v1", 2, FixtureNow-60)
	second.Stops = []Stop{first.Stops[0], first.Stops[1]}
	second.Stops[1].StartsAt = midnight + 14*3600 + 1800
	return []Run{first, second}
}

// Fixtures returns the public golden fixtures of the day-run contract, by file name: two
// revisions of one day's run and the phone's receipt for the first. The office and phone keys
// are the check-in fixtures' own, derived from public labels, and have no authority.
func Fixtures() (map[string][]byte, error) {
	office := fixtureKey("Avenkin public fixture office key v1")
	phone := fixtureKey("Avenkin public fixture phone key v1")
	out := map[string][]byte{}
	names := []string{"day-run-v1.json", "day-run-revision-2-v1.json"}
	for i, r := range FixtureRuns() {
		message, e := Sign(r, office)
		if e != nil {
			return nil, e
		}
		out[names[i]] = []byte(message)
		if i != 0 {
			continue
		}
		verified, e := Read(message, FixtureTrust(), FixtureNow)
		if e != nil {
			return nil, e
		}
		receipt, e := SignReceipt(ReceiptFor(verified, StandingCurrent, FixtureNow+60), phone)
		if e != nil {
			return nil, e
		}
		out["day-run-receipt-v1.json"] = []byte(receipt)
	}
	return out, nil
}
