# Day run contract — draft v1: a technician's stops for one business day (messages, fixtures, and the phone's half)

Drafted 2026-12-07 for Avenkin Office's plan FX34 S4.4b, "the day's run on the phone". This is
the agreement between the phone app and Avenkin Office about one thing: the office telling a
phone which jobs its technician has on one business day, in the order the office planned them,
and the phone saying it has that list. It is self-contained so it can be carried into the office
repository.

**It asserts nothing about the office app's internals.** Statements about the office are
requirements or marked *Assumption*.

**Built so far.** `Transport/mobile-core/dayrun` implements both messages — signing, the
two-step signing a phone needs, the signing an office key-holder does over exact bytes, each
side's checks, and how an arriving run stands to the one held for its day — and the golden
fixtures are in §9. The connection helper (`cmd/office-preview`) exposes the key-holder's
signing as `sign-day-run`.

**The phone's half is built, in the opt-in office transport build only** (2026-12-07). The
phone transport lists the runs in `control/runs/` that read as their own messages for this
phone now, offers the receipt's exact bytes for the phone application key to sign, publishes it
at `records/runs/`, serves only receipts it published, and lets a receipt go once the office has
taken its run out of `control`; a run and its receipt cross the real engine in the transport's
integration test. In Swift, `OfficeDayRun` is the verifier and `OfficeDayRunService` keeps every
revision for a day, receipts each as `current` or `superseded`, and drops a run once it has run
out. The Jobs list shows **Today's run** — and a later day's, once sent — with the office's
times, Directions to each stop in Apple Maps and for the whole run in Google Maps, as the
office's route link is. A stop opens its job when that job is open or ahead on this phone; a
crew stop opens nothing. That is tested headless against the golden fixtures and an in-memory
stand-in for the transport.

**Not built:** the office's half (building, sending and tracking a run). No run has reached a
physical phone from an office. Every app build links the transport (since 2026-12-07), and takes in no runs until the phone joins an office.

**Builds on, unchanged:** the [managed folders](office-folders.md) and the peer binding they
are opened under, the [job file](job-file.md) (format 2's `job_id` is what a stop names), the
[job update](job-updates.md) contract's envelope and signing, and the phone application key
that signs every phone receipt.

## 1. What a run is, and is not

- **Information about a day.** It is kept and shown as the technician's run for that day:
  the stops in order, with their times and site addresses. That is all verifying one
  authorises.
- **It never starts, reorders or edits a job.** A stop's time is shown as the office's plan. A
  job's own content is its [job file](job-file.md); a time the office changes after the job file
  was sent is also a [job update](job-updates.md).
- **It names a day, not a job, and it is replaced.** Unlike an update, a later revision of the
  run for the same day is the day's run, and the earlier one is no longer shown as current.
- **It carries the least it can.** A job's title and site address and the planned times, and
  nothing else from the job: no prices, no notes, no customer phone number or email.
- **Its text is untrusted content.** Titles and addresses are shown as the office's words, never
  followed as instructions by the phone or a model.

## 2. Signed bytes

The same envelope and signing as every other office message: a closed JSON object
`{"payload": "<base64>", "signature": "<base64>"}`, standard base64 with padding, whose signature
is Ed25519 over **the domain, one zero byte, then the exact decoded payload bytes**. A verifier
checks the signature over the bytes as they arrived and never re-encodes. An envelope is at most
16 384 bytes. **Every member is always present**: one that does not apply is the empty string or
`0`.

**One member is not flat.** The run's `stops` is an array of objects — the first array in an
office payload. Each stop is a closed object on the same terms as a payload: exactly the members
listed, each once, each a string or an integer in plain decimal. Nothing else in the run nests.
The receipt is flat.

| Message | Domain | Signed by |
|---|---|---|
| Day run | `Avenkin.DayRun.v1` | The office application key the binding names |
| Day run receipt | `Avenkin.DayRunReceipt.v1` | The phone application key the binding names |

Both keys come from the freshly verified peer binding, never from the message.

## 3. The run

Published by the office at `control/runs/<runID>.envelope.json`.

| Member | Meaning |
|---|---|
| `version` | `1` |
| `kind` | `avenkin.day-run` |
| `runID` | 32 lowercase hexadecimal characters, chosen by the office, never reused |
| `organizationID`, `enrolmentID`, `officeID`, `generation`, `officeTransportID`, `phoneTransportID` | The binding it is sent under. All six must equal the binding the phone holds now |
| `day` | The business day, a calendar date `YYYY-MM-DD` |
| `utcOffsetMinutes` | The business zone's offset from UTC on that day, in minutes, between −1080 and 1080, so a phone in another zone can show the office's clock time |
| `revision` | A positive integer, **within that day**: the office's order for its runs for it |
| `issuedAt`, `expiresAt` | Seconds since 1970. Valid from `issuedAt` until just before `expiresAt`; at most 2 days apart |
| `stops` | The stops in the office's order, at most 30. An empty array clears the day |

Each stop:

| Member | Meaning |
|---|---|
| `jobID` | The office's identifier for the job: the `job_id` of its format-2 job file. Letters, digits, `.`, `_` and `-`, at most 80 characters. A job appears at most once in a run |
| `title` | What the job is, one line, 1 to 200 bytes of UTF-8, no control character |
| `address` | The site address, one line, at most 500 bytes, or empty |
| `startsAt` | Seconds since 1970, or `0` for a job booked on the day with no time |
| `endsAt` | Later than `startsAt`, or `0` when no end is known. Not set without `startsAt` |
| `lead` | `1` when the job's file went to this phone, `0` when this technician is crew on a job whose file went to another phone |

The phone accepts a run only if: the envelope and payload are closed and in form; the signature
verifies under the binding's office application key; the six binding members equal the binding
held; every member and every stop obeys the tables; and now is inside the window.

*Requirement on the office:* the stops are in the order it planned the day — by start time, with
the day's untimed jobs where it puts them. The phone shows them in the order given and sorts
nothing.

*Requirement on the office:* a crew stop (`lead` `0`) is only for a job this technician is
booked on.

## 4. Revisions, and the same run twice

The phone keeps runs by `day`. For an arriving run that verifies:

- **Nothing held for the day, or a lower revision held:** it is the day's run now (`current`).
- **The same bytes held already:** it is the same run. Nothing new is kept, and the same receipt
  is given again.
- **A higher revision held:** it arrived late. It is receipted as `superseded` and the held run
  stays the day's run.
- **Other bytes held at the same revision:** a **conflict**. The first stays, and this one is
  refused and gets no receipt. *Requirement on the office:* it never signs two different runs at
  one day and revision.

A gap in revisions is not an error. The office learns what the phone has from its receipts.

*Requirement on the office:* after it sends a technician's run for a day, a change to that day
(a time, a technician, a job added, taken off or finished) is a new revision with the whole day,
never a difference against the earlier one.

## 5. The jobs it names

A stop names a job by `jobID`. The phone holds a job under that identifier once a format-2 job
file with that `job_id` is on its list of jobs ahead or has been started.

- **Held:** the stop opens that job.
- **Not held, `lead` `1`:** the job file may still be on its way or in the technician's review.
  The stop shows its title and address, and opens the job once it is held.
- **`lead` `0`:** the stop shows its title, address and times, and opens nothing. The job's file
  is on the lead's phone.

A run never makes a job held, and a held job does not leave the phone because a run left it out.

## 6. Directions

The phone builds directions itself from a stop's `address`, for one stop or for the run in order;
the run carries no link. *Assumption:* a stop with an empty address is left out of the route.

## 7. The receipt

Published by the phone at `records/runs/<runID>.envelope.json`, once, after the run is verified
and durably committed to the phone's own store. **It says the phone has the run. It does not
say anyone has looked at it.**

| Member | Meaning |
|---|---|
| `version` | `1` |
| `kind` | `avenkin.day-run-receipt` |
| `runID` | The run's |
| `runSHA256` | SHA-256 of the run's exact payload bytes, 64 lowercase hexadecimal characters |
| `organizationID`, `enrolmentID`, `officeID`, `generation`, `phoneTransportID` | The binding, as in the run |
| `day`, `revision` | The run's |
| `outcome` | `received`: verified and committed. The only outcome |
| `standing` | `current` when it became the day's run, `superseded` when a higher revision for the day was already held (§4) |
| `receivedAt` | Seconds since 1970, by the phone's clock |

The phone signs in two steps, because its application key lives in device-only storage outside
the transport: the transport offers the exact payload bytes, the application signs them under
the receipt domain, and the transport seals and publishes them.

The office accepts a receipt only if it is closed and in form, signed by the binding's phone
application key, and every one of `runID`, `runSHA256`, the binding members, `day` and
`revision` equals its own record of the run it sent. *Requirement on the office:* it shows
*sent* and *delivered* (this receipt) and nothing further; a delivered run has not been read.

A refused run — out of form, another binding, expired, a conflict — gets no receipt.

## 8. Deliberately left out

- **Anything from the job beyond title and address.** The job file carries the job.
- **A route or a map link.** The phone builds directions (§6).
- **Reordering on the phone, or telling the office about it.** The order is the office's plan.
- **Several days in one message.** One run is one day; an office that sends tomorrow's day sends
  another run.
- **Withdrawing a run.** The office sends the next revision; an empty one clears the day.

## 9. Fixtures

In `fixtures/`, made by `dayrun.Fixtures()` and checked byte for byte by its tests. Keys are
derived from public labels (seed = SHA-256 of the label) and have no authority; they are the
check-in fixtures' office and phone keys, and the binding is the check-in fixtures' binding.
The clock is 1 800 000 000 (2027-01-15 08:00 UTC).

| File | What it is |
|---|---|
| `day-run-v1.json` | Revision 1 for 2027-01-15 at UTC−5, sent at 02:50 that morning: `job-2031` at 08:30 for 90 minutes, `job-2044` at 13:00 with no end, and an all-day crew stop on `job-2050` |
| `day-run-revision-2-v1.json` | Revision 2, sent nine minutes later: `job-2044` moved to 14:30 and the crew stop taken off |
| `day-run-receipt-v1.json` | The phone's receipt for revision 1, `standing` `current`, a minute after the clock |

`job-2031` is the job in `job-file-v2.ogjob`.

## 10. Open points

1. **How long a run is kept.** A run lives at most two days. *Assumption:* the phone lets a
   day's runs go once the day is over and the run has expired.
2. **A run under an older generation.** After a renewal an unreceipted run is for another
   binding. *Assumption:* the office re-signs the day's run under the new one.
3. **Showing the office's clock or the phone's.** The run carries the business zone's offset so
   the phone can show the office's time; which the phone shows is its own choice.
