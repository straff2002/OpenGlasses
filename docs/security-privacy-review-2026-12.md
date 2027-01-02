# Avenkin security and privacy standing, December 2026

**Date:** 2026-12-06. **Code reviewed:** `main` at build 825 (`3a316be0f`). **Status:** an engineering review of what the code does today, so that decisions can be made and customers answered accurately. It is not legal advice and makes no compliance finding. It builds on [the EU AI Act review](eu-ai-act-review-2026-10.md), [the deployer sheet](deployer-information-sheet.md), [Plan ET](plans/ET-iso27701-privacy.md) and [SECURITY.md](../SECURITY.md); it does not repeat them.

Each claim names where it was checked. Everything here was read in code or tests; **nothing was run on a phone for this review**, and §8 lists what that leaves open.

## 1. The short version

- **Most of the work happens on the phone.** Reading a manual or PDF, cutting it into passages, indexing and searching it, tours, the wake word, speech recognition, the voice, and the face blur all have an on-device path. The document and tour code makes no network call.
- **What leaves is the conversation, to a provider the person or organisation chose.** A cloud model receives the request, the recent conversation, an image when asked, and tool results (which include passages a document search returned). With an on-device model, nothing leaves.
- **Medical Compliance mode closes the routes.** In "Local LLM Only", every outbound route in the app's route registry is either refused or on a named allowed list, enforced where each request is built, and live sessions already open are torn down when the mode turns on.
- **An organisation can pin the mode on, pin Local Only on, and cap how long transcripts and recordings are kept.** None of these can be turned the other way by a profile, and none overwrites the person's own switch.
- **The app does not claim to make anyone compliant**, and tests keep it from saying so (§4). It supplies safeguards a compliant practice can build on, and lists the duties it cannot meet for the organisation.
- **One gap found** in the data-store inventory (§7.1).

## 2. What stays on the phone, whatever the mode

| What | Where it runs or lives | Checked |
|---|---|---|
| Manual, PDF and pasted-text reading, passage cutting and embeddings | PDFKit and NaturalLanguage on the phone (`DocumentFileText`, `DocumentChunker`, `Embedder`) | imports read |
| The document store | `documents.sqlite`; `completeUntilFirstUserAuthentication`; excluded from backup; delete one or all | `DataStoreRegistry`, `ragDocuments` |
| Tours and signed-tour checks | In the persona on the phone; Curve25519 check on the phone; no network code in `Services/Projects`, `TourTool` or `DocumentRAGTool` | searched for `URLSession`: none |
| Wake word, speech, voices | On-device paths exist for each | plan index; not re-run |
| Bystander face blur | Vision on the phone before any frame leaves | Plans CO, CP; `OutboundFrameConsumerTests` |
| Conversation history, memories, notes, recordings | On the phone until someone sends one. The 14-day AI request record keeps no conversation, but does keep bounded, credential-redacted web search queries and their returned text, manual citations, and the arguments and answers of `manual_lookup`, `table_lookup` and `rule_chain` (the book's own text replaced by a count); a private conversation's record drops them | `TurnTrace`, `ToolReportPolicy`, `DataStoreRegistry.turnTraces` |
| API keys | Keychain | registry |

Face recognition was removed on 2026-11-13, with its stored templates erased on update. The encounters it logged in the brain store could not be told apart from ones the wearer logs by saying who they met, so the whole encounter log is now erased once on update; people and their facts stay (`RetiredFaceDataCleanup.eraseEncounterLog`). The app identifies nobody by face or voice.

## 3. What can leave, in any mode

Each item exists only once the person or organisation sets it up, and each is named with its address in the cloud-services review (`CloudServiceCatalog`, `CloudProcessingConsent`): model provider (request, conversation, image when asked, tool results), cloud voice (reply text), cloud dictation and diarization (microphone audio), web search (the query), the licence service (licence, settings, vaults, a daily seat check of an enrolment id, a phone-made key, build, profile id; no IP addresses kept; and, in a company whose vaults come from the portal, a team learning a technician files, sent for the administrator's review: job number, machine, the technician's name as their team sees it, finding, symptom and fix, never a photo, reading, customer or site, and never in Medical Compliance mode or Local Only; `NetworkRouteRegistry.teamLearningPortal`, `PrivacyInfo.xcprivacy`), the organisation's own office and expert endpoints, and support reports (only when someone sends one).

There is no analytics, advertising or tracking. `PrivacyInfo.xcprivacy` declares tracking false and lists each collected type as linked, for app functionality. Meta's SDK telemetry is opted out (`MWDAT > Analytics > OptOut`) and its one reporting endpoint is answered locally by `MetaTelemetryBlock`; `TelemetryOptOutGuardTests` pins both.

## 4. Medical Compliance mode

**What it is, and what it is not.** A mode that applies a stricter set of controls and an audit log, built toward the safeguards in HIPAA and its HITECH update, the Australian Privacy Act (APP 11) and My Health Record rules, New Zealand's Health Information Privacy Code, GDPR health data, PIPEDA and the Canadian provincial health acts. The settings screen names each framework and **also lists what stays the organisation's job**. `MedicalComplianceClaimsTests` (Plan NJ §8) deliberately holds the wording to what the app does: no claim of secure deletion, no blanket "no clinical data goes to the cloud", no New Zealand registration, My Health Record registration only for those who connect, the audit log described as on this phone while the mode is on, the lock screen saying "Medical mode" not "HIPAA protected", the framework footer not claiming compliance, and the cloud warning covering every service that holds clinical data. Say "built to support", never "compliant". Whether a practice is compliant depends on how it uses the app, its agreements and its own processes.

**What the mode does** (`HIPAAComplianceService`, `Config.hipaaDisabledTools`, `MedicalEgressGuard`, `MedicalLLMRoutingPolicy`):

| Control | Behaviour |
|---|---|
| Files at rest | Audit log and clinical exports: `NSFileProtectionComplete` and excluded from backup. Recordings, transcripts and the sessions list: `CompleteUnlessOpen`, sealed once closed (a recording can end while the phone is locked), excluded from backup. Turning the mode on sweeps files already saved. |
| Audit log | Chained and typed, with a sealed checkpoint so a rollback or truncation is detectable; failed writes are reported, not hidden; clearing it needs a positive owner decision and is itself logged. It names no user and no patient record; the in-app text says so. Events are collected only while the mode is on. |
| Retention | Auto-purge by the configured period; an organisation can cap it (§6). |
| Tools withheld | `web_search`, `send_message`, `send_via`, `openclaw_skills`, `reading_session`, `manual_capture`, `team_learning`, `build_addon`, `memory_rewind`. |
| Other features off or limited | Cloud memory sync, Spotlight indexing (purged on turn-on), kept caption sessions, cloud diarization (also checked on every audio buffer), cloud translation captions, unsigned job files, the team-learning corpus in retrieval. |
| Local LLM Only | Binds only while the mode is on. `MedicalLLMRoutingPolicy` sends a request to a downloaded local or Apple model, or refuses it. `MedicalEgressGuard` then answers for **every** route in `NetworkRouteRegistry`: each is `blockedWhenLocalOnly` or carries a written reason to be allowed (local network, loopback, the clinic's own record system). A scan fails the build when a network client has no route entry, and `MedicalEgressCoordinator` tears down a live session already open when the mode flips. Since 2027-01-03 `MedicalSystemRequestGuard` covers the requests iOS makes to Apple for the app, which have no route: speech recognition stays on the phone or is refused, and place search, directions, address look-ups and map tiles are refused. Before that they were not covered. Opening Apple Maps, Google Maps or Waze at the person's request still hands that app the destination. |
| Export | Clinical export (FHIR) goes to the clinic's own record system, with the credential in the Keychain and a lease and audit record per export. This is the stated exception to "stays on the phone". |

**What the mode does not do:** it does not securely overwrite deleted data (the app no longer claims it); it does not control the clinic's own record system or the AI provider's retention when a cloud model is allowed; it does not make Local Only the default for a person (confirm in code before saying it does); and it does not replace consent, training or breach reporting, which the screen lists per framework (New Zealand: patient consent processes, staff training on the Health Information Privacy Code, breach notification to the Privacy Commissioner; Australia: Digital Health Agency registration only for My Health Record, authorised representatives, training, notifiable breach reporting).

## 5. How Medical mode meets Field Assist

Field Assist is for technicians, and also for clinics' stock and equipment work. Where the two meet, the code takes the stricter side:

| Field Assist feature | In Medical mode |
|---|---|
| Vault manuals and company vaults | Searched as normal, on the phone. The team-learning corpus is left out of retrieval, and published learnings are not queried. |
| Unsigned job files and vaults | Refused outright (`JobFileImportPolicy.forbiddenByMedicalMode`); signed ones only. |
| Job reports to the office | Allowed to the organisation's own endpoint; the work order never carries the conversation. Office recording sync is refused (`MedicalEgressGuard.blocks(.jobRecordingOfficeSync)`). |
| Sending a job to an expert | Not offered (`ExpertHandover`: "off in Medical Compliance mode"). |
| Live expert stream | Never. A help request still goes out and the expert gets the job record; the camera and microphone do not. Every transport asks `ExpertStreamMedicalPolicy`. |
| Team learning, experience recordings, captured manuals | Withheld; the captured-manual outbox is off. |
| Stock systems, supplier sheets, clinic workbook | Each request asks the egress guard first. A clinic's shared stock list is inventory-only by construction (Plan NJ §1): day, lot, quantity, waste reason; never a patient, appointment, job reference or free text, and the guard test fails if one appears. Doses given and wasted, by lot, is a stock record, never an immunisation record. |
| First-aid triage | Personal-use only and never offered in Field Assist editions or on a managed phone. First-aid coaching (spoken protocols) is available and keeps no record. |

## 6. What the organisation controls

An organisation profile is a signed document, enrolled by QR or link; the technician sees what it sets before accepting. It may touch only a fixed list of settings, **each moving one way only**, towards more privacy or more disclosure. A pinned setting shows the organisation's name and cannot be changed on the phone. A profile never carries an AI key.

**Medical pins** (`SettingKey`, `MedicalModeCeiling`, `ProfileApplier`):

- `hipaaMode`: on only. It pins the mode without writing the person's own switch (clamp on read). When the pin arrives, the phone runs once what turning the mode on runs (file protection sweep, Spotlight purge, audit entry); when it leaves, dependants are told.
- `hipaaLocalOnly`: on only. Every AI request stays on the phone.
- `hipaaRetentionDays`: a ceiling, 1 day to 10 years. A phone set shorter keeps its shorter figure; a phone set to "keep until deleted" is held to the ceiling. A profile can never make a phone keep data longer than the person chose.

**Other pins** (deployer sheet §5): AI connection announcement on; bystander face blur on; agent mode, remote commands and the phone's local agent server off; unsigned vaults off; signed job files only; customer sign-off; no transcript to customers; no job recording, or blur before office sync, or no sync on mobile data; no van stock; the stock place and whether a stock list is a clinic's; tables checked before use; procedures without the assistant. A profile can also name the AI provider and model, lock groups of settings and close tools, and set the report recipients and the experts a technician may call, with what an expert's handover carries and how long the expert's app keeps it (1 to 30 days).

**Where the organisation's data goes.** Only to addresses the organisation sets up (job reports, help requests, recordings if allowed, expert calls), plus support reports sent to us on request. We run one service, the licence service, and it holds the licence, seats, published settings and vaults, manuals uploaded for the organisation (encrypted so only its phones can open them), invoices and portal sign-ins, and the team learnings technicians file for the administrator's review (§3). We keep no copy of job reports or conversations.

**What the organisation must still do** (the app says so on screen): consent processes, staff training, breach notification, agreements with its AI provider and record system, and its own retention and access policy.

## 7. Gaps and decisions

1. **A tour's itinerary is a preference, not a registered store.** Dates and stop names live in the persona as JSON in `UserDefaults` (`Config.savedPersonas`). The documents are backup-excluded; this is not, so a backup carries an itinerary pointing at documents that are gone. I found no `DataStoreRegistry` row naming personas (the registry's scan sees `Config.swift` as one owner). Register it, decide whether it should be backed up or excluded, and cover it in subject erasure.
2. **Signed-tour term and restore.** `activatedAt` and `lastSeenAt` live in preferences; restoring an older backup could return older values and revive a term. Consider the Keychain. Not tested.
3. **The lock stops copying through the app, not a screenshot or a photo of the screen.** Say so to tour issuers. Nothing ships signed yet (`productionKeys` is empty).
4. **No organisation switch yet to hide Tours** on a managed phone. A policy choice, not a leak: tours make no network call.
5. **The privacy notice** should say that Documents, including tour documents, stay on the phone, and name what a cloud model receives from a search.
6. **A "nothing left the phone" test.** Medical routes are proven by the route registry and canary tests (`MedicalEgressCanaryTests`); none has been run as a network capture on a phone during a clinic day. That is the evidence a clinic's privacy officer will ask for.
7. **Whether Local Only should default on** when Medical mode is switched on, with an explicit choice to turn it off, rather than a separate switch. A product decision.
8. **When signed tours ship** (Plan OG, which took over NW), review the issuer key list, revocation, and what a QR or link reveals about which tour a phone holds.
9. **Memory rewind could be started by the model.** Fixed in this change. The tool keeps the last 10 minutes of what the microphone hears, and the model could start it on its own, with nothing on screen, in a private conversation and in Medical mode. Now the wearer confirms every start, the status card shows it while it runs, Medical mode withholds the tool and stops a running buffer, a private conversation refuses it, and a rewind is transcribed on the phone or not at all.

## 8. Not verified here

Every behaviour above was read in code or tests, not run. Phone checks are owed in the next TestFlight build for: Local Only refusing each route in a real conversation; the audit log's tamper check after a force-quit; file protection on a locked phone; a profile pin arriving and leaving; and the tour behaviours of Plan NV.

## 9. A paragraph for a customer

"Avenkin works on your phone first. Your manuals, documents and tours are read, indexed and searched there, and nothing is uploaded wholesale. Only the question, and the few passages it needed, go to the AI you or your organisation chose, and if that is an on-device model, nothing leaves the phone. We run no analytics or advertising. If your company reviews team learnings, a learning a technician files (the job, the machine, their name, the finding and fix) goes to your administrator through our licence service. In Medical Compliance mode, your organisation can lock every AI request to the phone, keep recordings and transcripts no longer than it sets, and keep an audit log of what was recorded, shared or deleted. We build to support the safeguards HIPAA, the Australian Privacy Act and New Zealand's Health Information Privacy Code expect, and we say plainly what stays your organisation's job, such as consent, staff training and breach reporting."
