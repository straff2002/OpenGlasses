# Avenkin security and privacy standing, December 2026

**Date:** 2026-12-06. **Code reviewed:** `main` at build 825 (`3a316be0f`). **Status:** an engineering review of what the code does today, written so decisions can be made. It is not legal advice and makes no compliance finding. It builds on [the EU AI Act review](eu-ai-act-review-2026-10.md), [the deployer sheet](deployer-information-sheet.md), [Plan ET](plans/ET-iso27701-privacy.md) and [SECURITY.md](../SECURITY.md); it does not repeat them.

Each claim below names where it was checked. Anything not checked on a phone says so.

## 1. The short version

- **The working parts of Avenkin run on the phone.** Reading a manual or a PDF, cutting it into passages, indexing it, searching it, holding a tour and its stops, checking a signed tour's signature and expiry, wake word, speech recognition and the voice all have an on-device path. The document and tour code makes no network call at all.
- **What leaves the phone is the conversation, and only to a provider the person chose.** A cloud model gets the request, the recent conversation, any camera image they asked about, and tool results (which include the passages a document search returned). Documents are never uploaded whole, and no document is sent anywhere unless a cloud model is answering a question that used it.
- **With an on-device model, nothing leaves.** Apple's on-device model and the downloaded local models (MLX and GGUF) route nowhere (`CloudServiceCatalog.route` returns nil for them). In Medical Compliance mode with Local LLM Only, a request is refused rather than sent (`MedicalLLMRoutingPolicy`).
- **There is no analytics, advertising or tracking, and Meta's own telemetry is switched off and blocked.**
- **One real gap found:** a tour's itinerary is kept as a preference, not in a registered, backup-excluded store (§5).

## 2. What stays on the phone

| What | Where it runs or lives | Checked |
|---|---|---|
| Manuals, PDFs and pasted text: text extraction | PDFKit on the phone (`DocumentFileText.swift`) | imports read |
| Cutting into passages, and the embeddings that make search work | `NaturalLanguage` on the phone (`DocumentChunker`, `Embedder`: `NLContextualEmbedding`, else `NLEmbedding`) | imports read |
| The document store | `Documents/documents.sqlite`; protection `completeUntilFirstUserAuthentication`; **excluded from backup**; delete one (`forget`) or all (`clearAll`) | `DataStoreRegistry`, `ragDocuments` |
| Tours: stops, current stop, date plan, which documents belong to which stop | In the persona on the phone; no network code in `Services/Projects`, `TourTool` or `DocumentRAGTool` | searched for `URLSession`: none |
| Signed-tour check (signature, term, clock set-back) | Curve25519 on the phone (`SignedTourVerification`); no server asked | code read |
| Wake word, speech recognition, voices | On-device paths exist for each (Apple speech, SenseVoice, Kokoro, Apple voices) | plan index; phone behaviour not re-checked |
| Bystander face blur | Vision on the phone, before any frame leaves | Plans CO and CP |
| Conversation history, memories, notes, recordings | On the phone until someone sends one; the 14-day AI request record holds no words | deployer sheet §6 |
| API keys | Keychain | registry |

Face recognition is gone (2026-11-13), along with its stored templates. The app identifies nobody by face or voice.

## 3. What can leave, and the controls on it

Each of these exists only once the person (or their organisation) sets it up, and each is listed by name and address in the app's cloud-services review (`CloudServiceCatalog`, `CloudProcessingConsent`).

| Goes to | What | Control |
|---|---|---|
| The chosen model provider | Request, recent conversation, an image when asked, tool results | The person picks the provider; an on-device model sends nothing; a first-use consent per address; Medical Compliance can refuse |
| A cloud voice (ElevenLabs, OpenAI, xAI, Gemini) | The text of replies | Off unless chosen; on-device voices send nothing |
| Cloud dictation or diarization (Deepgram, OpenAI) | Microphone audio | Off unless chosen; Medical Compliance hard-disables diarization |
| Web search | The query | Provider route is listed and asked about |
| The licence service | Licence, settings and vault fetch; a daily seat check (enrolment id, a phone-made key, build, profile id). Never a name, location or work content. No IP addresses kept | Only with a licence or profile |
| The organisation's own office or expert endpoints | Job reports, help requests, expert calls | Set by the organisation's profile, one-way pins |
| Support reports | Only when someone makes and sends one; address rules in the deployer sheet | Never addressed to us by default where the organisation has its own |

**Frames:** every outbound camera consumer subscribes to one blur relay, and still reads go through `filteredStill`. `OutboundFrameConsumerTests` fails if a new consumer is added without that. The one stated exception is the wearer's own framed photo.

**Meta's SDK:** `MWDAT > Analytics > OptOut` is on, and `MetaTelemetryBlock` answers its one reporting endpoint locally. `TelemetryOptOutGuardTests` pins both.

## 4. Tours and the locked-tour feature, specifically

- **Nothing ships signed yet.** `SignedTourVerification.productionKeys` is empty, so no shipped build accepts a signed tour. The lock and expiry are unit-tested, not phone-tested.
- **What the lock does:** a signed tour can be read and used while its term runs; it cannot be edited, replaced, un-toured or exported through the app (`TourLock`, `ProjectExporter.exportFile`, `DocumentRAGTool`). The term counts from the day it arrived. A plain import strips any provenance, so a hand-made bundle cannot claim to be signed.
- **What the lock does not do.** It governs the app, not the glass. While a tour is active its text is readable on the phone (that is the point of it), so a screenshot, a photo of the screen or a spoken answer copies it. The stored passages are protected by the phone's passcode like other app data, not encrypted per tour. An issuer should treat this as "stops casual copying and sharing", not as DRM, which matches the stated aim.
- **Expiry rests on the phone's clock.** `lastSeenAt` stops the clock being wound back inside the app. Restoring an older backup of the preferences could return an older `lastSeenAt` and `activatedAt`; I did not test that.
- **Removing a tour** deletes its documents and the persona (`removeTour`, `DocumentStore.clear(namespace:)`).
- **Documents in a signed tour** are left out of Settings › Documents, so they cannot be browsed or deleted there while locked.

## 5. Gaps and things to decide

1. **A tour's itinerary is a preference, not a registered store.** Dates, stop names and the plan live in the persona, saved as JSON in `UserDefaults` (`Config.savedPersonas`). The documents are backup-excluded; this is not, so a phone backup carries the itinerary while the documents it points to are gone. I found no `DataStoreRegistry` row naming personas or tours (the registry's scan sees `Config.swift` as one owner and cannot tell what is inside it). Suggested: register it, decide whether a tour's plan should be backed up (a notebook argument) or excluded (an erasure argument), and cover it in subject erasure.
2. **Restore and the term.** See §4. Decide whether `activatedAt` for signed tours should live in the Keychain, which survives neither a backup restore to another phone nor an edit, rather than preferences.
3. **No org switch yet to hide Tours** on a managed phone (`organizationAllows…`). Tours make no network call, so this is a policy choice, not a leak.
4. **The privacy notice and manifest** do not mention tours. They need no new data type (tours are user content on the phone, already covered by "Other User Content"), but the notice's list of what Documents does should say tour documents stay on the phone.
5. **The live-session prompt** still names the old stop until the session restarts. This is accuracy, not privacy.
6. **Phone checks owed** for all of §2's on-device behaviour that this review read in code rather than ran. The test that proves "nothing left the phone" is a network capture during a tour question on an on-device model; none has been run for tours.
7. **When signed tours do ship** (Plan NW: QR, office push, the issuer's signing tool and key registration), review again: the issuer key list, how a key is revoked, and whether the download link or QR leaks which tour a phone holds.

## 6. What to say to a customer

"Your documents and tours are read, indexed and searched on the phone and are never uploaded. Only the question and the few passages it needed go to the AI you chose, and if you chose an on-device model, nothing leaves the phone. We run no analytics. You can delete a tour and everything in it from the phone."

The last sentence of the first paragraph holds only where a cloud provider is not chosen; keep the middle clause when one is.
