# Plan OE — Vaccine Fridge Temperature (the clinic's sensor reports to the hosted office, which raises the alarm, keeps the history and writes it beside the stock)

**Status:** 📝 Drafted 2026-12-16. Nothing built. It waits on three things: the sensor the partner
chooses, the hosted office moving to Google Cloud in a Canadian region (planned for the 2026
holidays), and Plan [NK](NK-clinic-stock-in-the-clinics-own-workbook.md) P3 (the clinic workbook on a
real tenant).
**Track:** Field Assist (B2B), clinic pilot. Most of the work is in the hosted office (the private
office repository). This plan is the shared design, and its phone phase (P3) is built here.
**Comes from:** the partner, 2026-12-16. The Manitoba clinic piloting Plan
[MY](MY-vaccine-stock.md) wants to go ahead. Today it keeps its vaccine stock on paper. As well as
stock, it asked for automatic fridge temperature monitoring, alerts when the temperature leaves the
acceptable range, and the temperature history in the same inventory file or portal. The partner is
handling the hardware: a Wi-Fi sensor, most likely speaking MQTT. The next clinic meeting is in January.
**Related:** [MY](MY-vaccine-stock.md) (the fridge's stock, and the `cold_chain` waste reason this
plan gives a source), [NJ](NJ-canada-inventory-only-clinic-stock.md) (inventory only, never a
patient), [NK](NK-clinic-stock-in-the-clinics-own-workbook.md) (the clinic's own workbook, which this
plan adds two tables to), [NL](NL-canada-patient-linked-clinical-data.md) (parked; nothing here moves
toward it).

## Outcome

A sensor with its probe in the clinic's vaccine fridge sends a reading every few minutes. The
hosted office receives it, keeps it, and checks it against the fridge's range (2–8 °C by default).
If the fridge goes out of range, freezes, or the sensor goes quiet, the people the clinic named get a
text and an email within minutes. The alert repeats and moves to the next person until someone
acknowledges it. A check that runs outside the office raises the alarm if the office itself stops
working. The clinic sees today's temperature, the history and every excursion on a Fridges page.
Each day's minimum and maximum, and every excursion, are also written into the clinic's own
workbook, next to the stock tables NK already writes. On the phone, a clinical stock list shows the
fridge's state, and lots that were in the fridge during an open excursion are marked as held until
the clinic decides what happens to them.

**The sensor's own alarm stays the first line.** This plan adds a second alarm, a record and
reports. It never replaces the alarm built into the sensor. A vaccine fridge must not depend on one
server for its alarm.

## The point, said once

**The office holds the fridge's readings and nothing else of the clinic's.** Stock stays on the
phones and in the clinic's workbook (NK). Patients stay in the EMR. A reading is a temperature, a
time and a sensor. That is not health information about anyone, so the hosted office can hold it
without becoming what NL describes.

## What exists (checked 2026-12-16 on `origin/main` d2053a3b4)

- **No temperature code anywhere.** The only link is MY's `WasteReason.coldChain` ("the fridge
  went out of range"), which staff choose by hand when wasting a dose.
- **The phone cannot be the alarm.** iOS does not keep an app connected to a broker in the
  background, and an alarm that depends on someone having the app open is not an alarm.
- **The clinic's workbook (NK P0–P1, built).** It has the `Movements` and `Counts` tables, the
  phone's Graph client limited to named requests on one workbook, and the fold back into figures.
  It is not yet run on a real tenant (P3 owed), and the Entra registration is pending.
- **The hosted office (private plan FX30).** It is the same office core in a container, one per
  organisation, with sign-in and a People page. It is moving to Google Cloud over the 2026 holidays
  as a small VM running Docker Compose (FX30.7, not built). Nothing in it receives sensor data today.

## Design

### 1 · Where the readings go: a broker beside the office

**Mosquitto, one container in the same Compose project as the offices.** MQTT is what Wi-Fi sensors
speak, and Mosquitto is a small, mature broker that does what this needs:

- TLS on 8883, with a username and password per sensor;
- a topic ACL per sensor, so a sensor can publish only its own topic;
- QoS 1, persistence on disk, retained messages, and Last Will.

The topic layout is `avenkin/<organisation>/fridge/<sensor>/…`. The ACL lets each sensor publish
only under its own `<sensor>`, and lets each organisation's office subscribe only to
`avenkin/<organisation>/#`.

**Why not a message queue.** RabbitMQ, Kafka and Google Pub/Sub would add nothing at this scale.
None of them is what the sensor speaks (RabbitMQ only through a plugin; Pub/Sub not at all), and a
second hop is a second thing to fail. Google retired its managed MQTT service (IoT Core) in 2023, so
Google Cloud has nothing native to use instead. EMQX is the step up if this ever reaches thousands of
sensors or needs a cluster. A managed MQTT service is Decision 1's alternative.

**Not losing readings.**
- The sensor publishes at QoS 1.
- The office subscribes with a persistent session, so the broker holds readings while an office
  container restarts.
- The sensor must store readings while its Wi-Fi is down and send them later with their own
  timestamps (a sensor requirement, §6).
- A reading is keyed by sensor and sensor time, so one sent twice is stored once.

**The other way in: the sensor vendor's cloud.** If the partner picks a sensor whose readings go to
its maker's cloud, the office takes them from a signed webhook (or polls the vendor's API) instead.
Both routes become the same `FridgeReading`. Everything after the way in is the same.

**Exposure.** Only 8883 is open to the internet, through the VM's firewall. The certificate comes
from the same ACME setup as the office's own addresses. Each sensor's password is long and random,
shown once when the sensor is added, and can be replaced from the Fridges page. Mosquitto has no
lockout for repeated failed logins, so connection limits and the firewall carry that.

### 2 · The rules (pure, headless)

Every rule takes the fridge's readings and settings, never the clock directly. Defaults follow
Canadian practice for vaccine fridges (P0 confirms Manitoba's own guidance), and each fridge can
change them:

| Rule | Default | Raises |
|---|---|---|
| **Warm** | above 8.0 °C for 2 readings in a row (about 10 minutes) | an excursion, alert |
| **Cold** | below 2.0 °C for 2 readings in a row | an excursion, alert |
| **Freezing** | 0.0 °C or below, one reading | an excursion, alert at once |
| **Quiet** | no reading for 15 minutes (or the broker's Last Will) | "sensor not reporting", alert |
| **Back in range** | 2 readings in a row inside the range | the excursion closes, "back in range" sent |

An **excursion** records:
- its start (the first out-of-range reading) and end;
- its lowest and highest reading, and the minutes out of range;
- who acknowledged it and when, and what they wrote.

A quiet sensor is not itself an excursion. If readings come back with a gap that was out of range,
the excursion starts where the stored readings show it did.

**Door openings** are the reason the probe sits in a glycol bottle (§6) and the reason for "2 in a
row". A probe in air would alert all day.

### 3 · The alarm: who hears, and what tells us the alarm itself is alive

- **Channels:** text message and email (Decision 3). The office sends through providers, because
  Google Cloud blocks outbound port 25 and an SMS needs a carrier gateway.
- **The ladder:** first the clinic's on-duty list. With no acknowledgement in 15 minutes, again to
  the same list plus the next list. With none in 30 minutes, the manager. This repeats every 30
  minutes until someone acknowledges.
- **Acknowledgement:** a signed, single-use link in each message opens a page on the office. It
  says what to do (keep the fridge closed, mark the vaccines *do not use*, call public health; P0
  takes the wording from Manitoba's guidance) and takes a short note. No sign-in is needed: the link
  is the right to acknowledge that one excursion, and nothing else.
- **The watchdog outside the office.** Google Cloud Monitoring checks an office health address every
  minute. The address answers OK only when:
  - every active fridge has a reading in the last 15 minutes;
  - the broker is up;
  - the last alert send succeeded.

  Cloud Monitoring's own alert policy then texts and emails Avenkin's on-call person and the clinic's
  manager. It runs outside the VM, so a dead VM, a dead broker and a dead office all reach a person.
  The check and its policy are written in the same Terraform as FX30.7.
- **Contacts are staff information.** The office holds names, phone numbers and emails of the
  clinic's alert list and nothing else about staff. They are kept in the organisation's own data
  folder, shown on the Fridges page and removed with the organisation.

### 4 · The history: the Fridges page and the clinic's workbook

- **In the office (P1).** The Fridges page shows each fridge's current reading and the age of that
  reading, 24 hours and 30 days as a chart, the open and past excursions, and the sensor's battery
  and signal where the sensor reports them. **Excursion report** builds a one-page PDF for public
  health, with the timeline, the readings, the minimum, maximum and duration, and the
  acknowledgements. A CSV export covers any range. Readings are stored as one append-only file per
  fridge per day, in the organisation's data folder: no database, as the office keeps everything
  else. A year at one reading a minute is about half a million lines, which is small.
- **In the clinic's workbook (P2).** Two new tables, with fixed headings like NK's:
  - `Temperatures`: one row per fridge per day, with the date, fridge, minimum, maximum, number of
    readings, minutes out of range and number of excursions;
  - `Excursions`: one row per excursion, with the fridge, start, end, lowest, highest, minutes, and
    when it was acknowledged. Staff names and notes stay in the office, under NJ's rule that the
    shared record carries no staff.

  The office writes these on its own, so it needs its own way into the clinic's Microsoft 365
  (Decision 4).

### 5 · The phone (P3)

The phone already reads the clinic's workbook (NK). It reads the two new tables the same way. It
never talks to the broker or the office for this.

- **Stock screen, clinical list:** one line with the fridge's last daily minimum and maximum, or
  "Fridge out of range since 10:42" during an open excursion.
- **Held lots.** During an open or unresolved excursion, every lot that was in that fridge is
  marked **Held: cold chain**. Giving a dose from a held lot asks "This lot was in the fridge when it
  went out of range. Give it anyway?" (Decision 6).
- **Resolving it.** When public health has answered, someone with the list marks the excursion
  *usable* (the holds clear) or *not usable*. *Not usable* wastes every held dose with
  `WasteReason.coldChain` in one step, and the count of what was wasted is the cost the clinic
  reports. The decision is appended to `Excursions` as a row carrying the excursion's key and
  *usable* or *not usable*, since NK's tables are append-only and folded by key. Every phone then
  reads the same answer.
- The phone can't add a reading, close an excursion or silence an alarm.

### 6 · What the sensor must do (for the partner's choice)

| Need | Why |
|---|---|
| **A probe in a glycol (or similar buffered) bottle**, on a lead, the sensor outside the fridge | It measures what the vaccine feels, not the air when the door opens |
| **Accuracy ±0.5 °C or better, with a calibration certificate**, re-certifiable | Canadian guidance asks for calibrated digital loggers (P0 confirms what Manitoba requires) |
| **MQTT over TLS with a username and password** (or a vendor cloud with a webhook or API) | §1 |
| **A reading at least every 5 minutes** | 2 in a row is then 10 minutes |
| **Stores readings while offline** and sends them later with their own timestamps | Clinic Wi-Fi drops. Without this, an excursion during an outage is never seen |
| **Its own display and audible alarm** | The first line of alarm (Outcome) |
| **A battery that outlasts a power cut, and reports mains loss** | A power cut is the most common way a fridge warms |
| **Joins the clinic's Wi-Fi without a captive portal** | Guest networks with a sign-in page drop such devices |

Two kinds of sensor fit:
- **A general-purpose Wi-Fi sensor with an external probe, running open firmware that speaks MQTT.**
  It is cheap and flexible, but it usually comes with no calibration certificate.
- **A medical-grade data logger**, which has the certificate but usually reports to its maker's
  cloud.

If the clinic must have a certified logger anyway, the second kind is the safer choice, and we take
its data through §1's other way in.

## Phases

| Phase | Delivers | Where | Depends on |
|---|---|---|---|
| **P0** | Confirm Manitoba's requirements (logger, calibration, twice-daily record, excursion steps, how long records are kept). `FridgeReading` and the sensor decoders from fixtures (the chosen sensor's real payloads). The rules of §2 as pure functions over time series, with tests for every row, the gaps, repeated readings, readings that arrive late and the clock at midnight. Excursion records, daily summaries, the storage layout | office core, headless | the sensor's sample payloads |
| **P1** | Mosquitto in Compose with TLS, ACL and per-sensor passwords. The office's MQTT subscriber (and the webhook route). The Fridges page: add a sensor, the range, the contacts, the chart, excursions, PDF and CSV. Alert sending and the ladder. Acknowledgement links. The health address, and the Cloud Monitoring check and alert policy in Terraform | office, deploy | FX30.7 on Google Cloud, P0 |
| **P2** | The `Temperatures` and `Excursions` tables written to the clinic's workbook, with the office's own Microsoft 365 access (Decision 4) | office | NK P3, P1 |
| **P3** | Phone: the fridge line on the clinical Stock screen, held lots, resolving an excursion (usable / not usable → `cold_chain` waste). Catalog sync for the new strings | this repo | P2 |
| **P4 — pilot** | The sensor runs beside the clinic's paper log for two weeks. Then a planned excursion (the probe moved to warm water, then to ice water), a power cut, the Wi-Fi turned off for an hour, and the office VM stopped. Each is timed from the event to the first alert reaching a phone. The watchdog is shown to fire | clinic, with the partner | P1 (P2–P3 when ready) |

**Rough size:** P0 3–4 days. P1 1–1.5 weeks. P2 2–3 days. P3 3–4 days. P4 is two weeks of
elapsed time. P1 is usable without P2 and P3: the clinic gets alarms and history in the office first.

## Decisions for the owner

1. **The broker.** *Recommend:* Mosquitto, self-hosted in the office's Compose project, in the
   Canadian region. *Alternative:* a managed MQTT service (one more third party, its own region
   question, less to run). *Or:* no broker, only the sensor maker's cloud, if the partner picks a
   medical-grade logger.
2. **Does the clinic get an office organisation?** *Recommend:* yes, provisioned like any other
   (FX30). The Fridges page, sign-in, People and the alert list all come with it. *Alternative:* a
   standalone fridge service, which means a second thing to run.
3. **Alert channels and providers.** *Recommend:* text and email, through one SMS provider and one
   email provider, both disclosed in the privacy copy (the telemetry rule applies to any new
   egress). *Alternative:* add a voice call for out of hours. Who pays for the messages is a pricing
   question.
4. **How the office writes to the clinic's workbook.** *Recommend:* a second Entra registration,
   "Avenkin Office", a confidential client with a certificate, holding the application permission
   for selected files only. The clinic's administrator grants it for the one workbook. No person's
   token is kept. *Alternative:* the office keeps a delegated refresh token from the administrator's
   sign-in. That is simpler to set up, but it breaks when that person leaves or changes their
   password.
5. **Default rules.** *Recommend:* §2's table (2–8 °C, 2 readings in a row, freezing at once, quiet
   after 15 minutes). *Alternative:* the clinic sets every value at setup, with no defaults.
6. **A dose from a held lot.** *Recommend:* allowed after a confirmation that names the excursion,
   and counted in the excursion's report. *Alternative:* blocked until the excursion is resolved.
   That is safer, but it stops a clinic that public health has already cleared by phone.
7. **How long readings are kept.** *Recommend:* everything, for as long as the clinic is a customer
   (it is small), then exported to the clinic and deleted. P0 confirms Manitoba's minimum.

## Not in scope

- **More than one site's fridges on one page across organisations.** Each clinic is its own
  organisation.
- **Controlling the fridge** (setpoints, defrost). The office reads, it never writes.
- **Humidity, door sensors, power meters.** The model allows more kinds of reading later. Only
  temperature is built.
- **Office supplies** (the clinic's phase 2). That is a plain stock list, plus letting NK's workbook
  accept a non-clinical list. It gets its own small plan when the clinic gets there.
- **Anything about patients** (NL).

## Risks

- **One VM.** The office, broker and alert sender share one machine in one zone. The outside
  watchdog makes a failure loud, not impossible, so the sensor's own alarm stays first.
- **A broker on the internet.** It is open to anyone who finds the port. Per-sensor credentials,
  ACLs, TLS only, connection limits and nothing anonymous keep that safe.
- **Clinic Wi-Fi.** Captive portals, changed passwords and a router that reboots overnight. The
  quiet rule catches all of them. The pilot measures how often it fires.
- **Alert fatigue.** Alerts that aren't real teach people to ignore real ones. P4's two weeks tune
  the defaults before anyone relies on them.
- **What counts as compliant.** A home-built system may not count as the logger Manitoba asks for.
  If a certified logger is required, the clinic keeps it and this plan reads it.
- **Clock and time zone.** Manitoba is Central Time, with daylight saving. A daily minimum and
  maximum is the clinic's local day, and every reading is stored in UTC.
