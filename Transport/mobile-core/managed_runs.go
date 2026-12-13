package mobilecore

import (
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"os"
	"path/filepath"
	"strings"

	"avenkin.dev/mobilecore/dayrun"
	"avenkin.dev/mobilecore/officepreview"
)

// A technician's run for one business day (Contracts/day-runs.md). The office puts a signed run
// in control/runs/; the native caller keeps the day's latest revision and gives a receipt, which
// is published at records/runs/. Listing is not acting, and this file never decides which run is
// the day's: it reads, offers exact bytes to sign, and publishes.

// maximumRunReceipts bounds the receipts kept. A receipt is let go once the office has taken its
// run out of control, which it does after reading the receipt.
const maximumRunReceipts = 256

type runReceiptRecord struct {
	RunID string `json:"runID"`
	// Payload is the exact receipt bytes, base64, built once.
	Payload   string `json:"payload"`
	Published bool   `json:"published,omitempty"`
}

func runReceiptName(runID string) string {
	return "runs/" + runID + envelopeSuffix
}

func (i *managedInbox) runTrust() dayrun.Trust {
	t := i.trust
	return dayrun.Trust{OrganizationID: t.OrganizationID, EnrolmentID: t.EnrolmentID, OfficeID: t.OfficeID,
		OfficeTransportID: t.OfficeTransportID, PhoneTransportID: t.PhoneTransportID, Generation: t.Generation,
		OfficeApplicationKey: t.OfficeApplicationKey}
}

func (i *managedInbox) runReceipt(runID string) *runReceiptRecord {
	for n := range i.state.RunReceipts {
		if r := &i.state.RunReceipts[n]; r.RunID == runID {
			return r
		}
	}
	return nil
}

func (i *managedInbox) runReceiptCount() int {
	i.mu.Lock()
	defer i.mu.Unlock()
	return len(i.state.RunReceipts)
}

// runsPending lists the runs in control that read as their own messages for this phone now,
// and lets go of the receipts whose runs the office has taken away. The native caller
// verifies each again through its own gate before it keeps one.
func (i *managedInbox) runsPending(now int64) ([]pendingEnvelope, error) {
	i.mu.Lock()
	defer i.mu.Unlock()
	out := []pendingEnvelope{}
	changed := false
	for _, id := range i.controlNames("runs", envelopeSuffix) {
		data, err := officepreview.ReadFile(filepath.Join(i.control, "runs", id+envelopeSuffix), dayrun.MaximumMessage)
		if err != nil {
			continue
		}
		digest := dayrun.Digest(data)
		if _, seen := i.state.Refused[digest]; seen {
			continue
		}
		verified, err := dayrun.Read(string(data), i.runTrust(), now)
		if err != nil {
			// Only what can never verify is remembered. One that is not current waits.
			if (errors.Is(err, dayrun.ErrMalformed) || errors.Is(err, dayrun.ErrFields)) && len(i.state.Refused) < maximumRefusedRemembered {
				i.state.Refused[digest], changed = err.Error(), true
			}
			continue
		}
		if verified.Payload.RunID == id {
			out = append(out, pendingEnvelope{id, base64.StdEncoding.EncodeToString(data)})
		}
	}
	// A receipt whose run is no longer in control has been read, or its run has run out
	// or been withdrawn: none of those needs it any more, published or not.
	var kept []runReceiptRecord
	var gone []string
	for _, r := range i.state.RunReceipts {
		if _, err := os.Stat(filepath.Join(i.control, "runs", r.RunID+envelopeSuffix)); errors.Is(err, os.ErrNotExist) {
			gone = append(gone, r.RunID)
			continue
		}
		kept = append(kept, r)
	}
	if len(gone) > 0 {
		previous := i.state.RunReceipts
		i.state.RunReceipts = kept
		// The record first: what is no longer in the outbound list is no longer served.
		if err := i.save(); err != nil {
			i.state.RunReceipts = previous
			return out, err
		}
		for _, id := range gone {
			_ = os.Remove(i.recordsPath(runReceiptName(id)))
		}
		return out, nil
	}
	if changed {
		return out, i.save()
	}
	return out, nil
}

// runReceiptPayload builds, once per run, the receipt for a run that verifies now. standing is
// where the native caller found the run stood to the one it held for the day ("current" or
// "superseded"); the first answer is the one kept.
func (i *managedInbox) runReceiptPayload(runID, standing string, at, now int64) ([]byte, error) {
	i.mu.Lock()
	defer i.mu.Unlock()
	if !lowerHex(runID, 32) {
		return nil, errors.New("no such day run on this phone")
	}
	if r := i.runReceipt(runID); r != nil {
		return base64.StdEncoding.Strict().DecodeString(r.Payload)
	}
	data, err := officepreview.ReadFile(filepath.Join(i.control, "runs", runID+envelopeSuffix), dayrun.MaximumMessage)
	if err != nil {
		return nil, errors.New("no such day run on this phone")
	}
	verified, err := dayrun.Read(string(data), i.runTrust(), now)
	if err != nil || verified.Payload.RunID != runID {
		return nil, errors.New("no such day run on this phone")
	}
	payload, err := dayrun.ReceiptPayload(dayrun.ReceiptFor(verified, standing, at))
	if err != nil {
		return nil, err
	}
	if len(i.state.RunReceipts) >= maximumRunReceipts {
		return nil, errors.New("too many day runs on this phone")
	}
	previous := i.state.RunReceipts
	i.state.RunReceipts = append(append([]runReceiptRecord{}, previous...),
		runReceiptRecord{RunID: runID, Payload: base64.StdEncoding.EncodeToString(payload)})
	if err = i.save(); err != nil {
		i.state.RunReceipts = previous
		return nil, err
	}
	return payload, nil
}

func (i *managedInbox) publishRunReceipt(runID string, signature []byte) ([]byte, error) {
	i.mu.Lock()
	defer i.mu.Unlock()
	r := i.runReceipt(runID)
	if r == nil || !lowerHex(runID, 32) {
		return nil, errors.New("no such day run on this phone")
	}
	payload, err := base64.StdEncoding.Strict().DecodeString(r.Payload)
	if err != nil {
		return nil, err
	}
	if len(signature) != ed25519.SignatureSize || !ed25519.Verify(i.phoneKey, dayrun.SigningInput(dayrun.ReceiptDomain, payload), signature) {
		return nil, errors.New("the day run receipt signature is not this phone's")
	}
	name := runReceiptName(runID)
	if r.Published {
		if existing, e := officepreview.ReadFile(i.recordsPath(name), dayrun.MaximumMessage); e == nil {
			return existing, nil
		}
	}
	envelope, err := dayrun.SealReceipt(payload, signature)
	if err != nil {
		return nil, err
	}
	if err = i.publish(name, []byte(envelope)); err != nil {
		return nil, err
	}
	if !r.Published {
		r.Published = true
		return []byte(envelope), i.save()
	}
	return []byte(envelope), nil
}

// outboundRunReceipt says whether name, in the records folder, is a day run receipt this
// phone published. The caller holds the lock.
func (i *managedInbox) outboundRunReceipt(name string) bool {
	rest, ok := strings.CutPrefix(name, "runs/")
	if !ok {
		return false
	}
	for _, r := range i.state.RunReceipts {
		if r.Published && rest == r.RunID+envelopeSuffix {
			return true
		}
	}
	return false
}

// ---------------------------------------------------------------------------------------------
// The bridge
// ---------------------------------------------------------------------------------------------

// ManagedDayRunsPending lists the day runs the office has put in control that read as their
// own messages for this phone now, as a JSON array of {id, envelope}. Listing is not acting: the
// native caller verifies each again through its own gate before it keeps one.
func (c *Client) ManagedDayRunsPending() (string, error) {
	c.mu.Lock()
	inbox := c.inbox
	c.mu.Unlock()
	if inbox == nil {
		return "[]", nil
	}
	before := inbox.runReceiptCount()
	pending, err := inbox.runsPending(officepreview.Now())
	if err != nil {
		return "", err
	}
	if inbox.runReceiptCount() != before {
		// A receipt was let go: the engine is told now, rather than at its next rescan, so the
		// office sees it leave the folder.
		_ = c.scanRecords()
	}
	return stringJSON(pending)
}

// ManagedDayRunReceiptPayload returns the exact bytes (base64) of the receipt for one day run,
// for the phone application key to sign under the day-run-receipt domain. standing is where the
// run stood to the one the phone held for its day when it committed it ("current" or
// "superseded") and at is when it did; asking again returns the same bytes.
func (c *Client) ManagedDayRunReceiptPayload(runID, standing string, at int64) (string, error) {
	inbox, err := c.openInbox()
	if err != nil {
		return "", err
	}
	payload, err := inbox.runReceiptPayload(runID, standing, at, officepreview.Now())
	if err != nil {
		return "", err
	}
	return base64.StdEncoding.EncodeToString(payload), nil
}

// PublishManagedDayRunReceipt publishes that receipt at records/runs/ and returns the exact
// envelope published.
func (c *Client) PublishManagedDayRunReceipt(runID, signatureBase64 string) (string, error) {
	return c.publishRecord(signatureBase64, func(inbox *managedInbox, signature []byte) ([]byte, error) {
		return inbox.publishRunReceipt(runID, signature)
	})
}
