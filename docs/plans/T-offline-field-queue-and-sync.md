# Plan T — Offline Field Queue & Store-and-Forward Sync

> **Desktop delivery revision 2026-09-27:** [Plan FX](FX-desktop-office-and-device-sync.md)
> plans an office sync sink alongside the existing delivery paths. Internet reachability is not
> office availability; an asleep/offline desktop or failed relay leaves work waiting, without
> exhausting six delivery attempts. Only a verified application receipt after durable import
> counts as delivered. FX also addresses attachment completeness and stable file identifiers.
> These changes are planned, not behaviour already supplied by this queue.

**Source pattern:** The offline edge-runtime / store-and-forward idea from our idea-source repo `~/Code/qaeros` (`plans/369` edge runtime — boot manifest + local store + reconnect reconciliation). Concept only; clean-room Swift sized down to a single-user device.

**Strategic fit:** Unblocks real field deployment. Field Assist ([Plan F](F-field-assist.md)) is shipped through Phase 3, but its own open questions flag offline as unresolved ("queue with explicit *offline mode active* indicator; flush on reconnect" — [F open questions](F-field-assist.md)). Field work happens in plant rooms, basements, and rural sites with no signal. Today a session's vault is on-device but the LLM call, photo upload, and audit export assume connectivity, so a dropped connection mid-procedure loses or stalls work. This plan adds a durable local queue + a sync engine that flushes on reconnect, with conflict surfacing — turning Field Assist from a connected demo into something a technician can trust on site.

**Effort:** ~4–5 days.

**Status:** 🚧 Core shipped (headless-validated). Landed the durable subsystem: `QueuedOp` + **`OfflineQueue`**
(SQLite, append-only, FIFO by `created_at`, restart-survival, tombstones), **`Reachability`** (NWPathMonitor +
a `setOnline` test seam), **`SyncEngine`** (rising-edge flush over a pluggable `SyncSink`; transient → retain +
attempt cap → `failed`; conflict surfaced not overwritten; idempotent), v1 **`LocalSyncSink`**, and a pure
**`ConflictResolver`** (single-writer version counter). Wired into AppState (rising-edge flush + hands-free
offline/reconnect HUD + TTS), fed by `FieldSessionService.attachPhoto` (durable-first `photoUpload` op), with a
phone **`SyncStatusView`** (connection, queue depth, per-op state, conflicts) linked from Field Assist settings.
13 tests (queue FIFO/restart/tombstone, reachability edge, engine flush/transient-cap/conflict/idempotent/
rising-edge, resolver). Full suite 583 green; Debug + Release verified.
**Shipped since:** `auditExport` routing (`exportSession` enqueues an `.auditExport` op); the
**disk-pressure photo-cache cap policy** (`PhotoCachePolicy` pure eviction +
`OfflineQueue.prunePhotoEvidence`) — **corrected 2026-07-10: the policy shipped but no production
code ever calls `prunePhotoEvidence` or `purgeDone()`** (test-only callers), so eviction/tombstone
purge exists as code, not behavior; and Plan U's CaptureRecords now feed the queue
(`CaptureFlowService.swift:125-128` enqueues a `.logEntry` per finished flow) — "broader op feeds"
is partially eaten.

**Durability gaps found in the 2026-07-10 review — mostly closed:**
- **`inFlight` stranding, no launch-time flush, and unbounded growth — fixed in `ef196c2` (Plan BM P1,
  2026-07-11).** `SyncEngine.runMaintenance()` now recovers stranded `inFlight` ops back to `pending` on
  open, flushes at launch (not just on a reachability edge), and wires `purgeDone`/`prunePhotoEvidence`
  to a real post-flush/app-launch trigger.
- **`ConflictResolver` latent bugs — fixed 2026-09-09 ([#443](https://github.com/straff2002/OpenGlasses/pull/443)).** It *advanced* the baseline
  inside the conflict branch, so only the first op of a session surfaced as a conflict and the rest
  silently last-writer-won; and `knownVersion` was in-memory only, so every restart reset baselines
  to 0 and the first post-restart sync produced spurious conflicts. Now a conflict leaves the baseline
  where it is and adoption is an explicit `acknowledge(serverVersion:for:)`; baselines go through a
  `ConflictBaselineStore` seam whose durable implementation is `OfflineQueue` itself (a
  `conflict_baselines` table in the queue's own SQLite file, beside the ops it gates).
- **Absolute-path payloads:** `photoUpload`/`auditExport` ops store `url.path`
  (`FieldSessionService.swift:223,305`); iOS container UUIDs change on update/restore, invalidating
  queued paths. No delivery-time existence check; no defined sink behavior for a dangling ref.

**New OpKinds (2026-09-08):** `0e76b1c` (Plan EM) added `workRecord`/`partsRequest` OpKinds, riding
the same durable queue.

**Work that can't be sent is no longer shown as syncing (2026-11-30):** see "Sendable or waiting" below.
**Removing Workiz (2026-12-01):** the person sends the queued reports first or ends them, and can send an
ended one again; see "Decided" below. **Phone checks owed:** listed in that section.

**A held item no longer holds back job recordings (2026-12-01):** see "What goes before a job recording"
below. It lets recordings that only a held item was stopping leave phones, which the owner approved on 2026-12-01.
**Phone checks owed:** listed with the others.

**Still deferred — re-scoped 2026-07-10:** a real **networked sink, now with a concrete v1 target:
Plan BL's A2A peer** — build `PeerSyncSink: SyncSink` delivering queued ops as A2A `tasks.send`
headless against BL's `MockOpsPeer` — its named prerequisites (`inFlight` recovery, launch flush,
persisted conflict baselines, advance-on-conflict) have all shipped, so it waits only on BL (and
gives `ConflictResolver` its first consumer). Routing
`SessionLogger` entries is plain headless plumbing (buildable now, not device-pending).
`llmGrounding` routing is near-superseded: the open question below prefers MLX-first answering, and
BL P1's persisted-pending-task pattern covers the ask-later UX — keep as low-priority backlog.

---

## The gap (verified)

- `FieldSessionService` / `SessionLogger` ([Sources/Services/FieldAssist/](../../OpenGlasses/Sources/Services/FieldAssist/SessionLogger.swift)) log a session locally, and `SessionExporter`/`SessionExport` produce the audit JSON/PDF — but there is **no offline queue**: a step that needs the network (LLM grounding, photo durability, export upload) has no durable retry.
- `NativeToolRouter` returns a `.failure` when a remote call can't complete ([:61](../../OpenGlasses/Sources/Services/NativeTools/NativeToolRouter.swift)) — it does not enqueue for later.
- There is no reachability-driven flush, and no "you're offline" affordance for the technician.

---

## Files

```
Sources/Services/Offline/
├── OfflineQueue.swift          // durable FIFO of QueuedOp (sqlite-backed, append-only + tombstones)
├── QueuedOp.swift              // op model: kind, payload, sessionId, createdAt, attempts, state
├── SyncEngine.swift            // reachability-driven flush, backoff, conflict detection
├── Reachability.swift          // NWPathMonitor wrapper → @Published isOnline
└── ConflictResolver.swift      // last-writer + surfaced conflicts (vector-clock-lite)
```

- New: `Sources/App/Views/SyncStatusView.swift` — queue depth, last sync, per-op state, conflicts needing attention.
- Touch: [FieldSessionService.swift](../../OpenGlasses/Sources/Services/FieldAssist/FieldSessionService.swift) — write step completions / photo refs / export requests through `OfflineQueue` instead of assuming immediate send.
- Touch: [SessionLogger.swift](../../OpenGlasses/Sources/Services/FieldAssist/SessionLogger.swift) — already append-only; mark each entry `synced: Bool`.
- Touch: `PhotoLogTool` — persist the photo to disk + enqueue an upload op; the caption/log entry is durable immediately, the upload is best-effort.
- Touch: `Sources/App/OpenGlassesApp.swift` — construct `SyncEngine`, subscribe to `Reachability`, flush on `isOnline` rising edge.

---

## Model

```swift
enum OpKind: String, Codable {
    case logEntry          // structured step/observation (durable, no remote needed — sync only)
    case photoUpload       // local file path → durable upload when online
    case llmGrounding      // a Q the tech asked offline; answer when back online (optional)
    case auditExport       // generate/upload the session export
}

enum OpState: String, Codable { case pending, inFlight, done, conflict, failed }

struct QueuedOp: Identifiable, Codable {
    let id: String
    let kind: OpKind
    let sessionId: String
    var payload: Data          // JSON; for photos, a file path + sidecar metadata
    let createdAt: Date        // device clock; used for ordering + conflict detection
    var attempts: Int
    var state: OpState
}
```

`OfflineQueue` is sqlite-backed (same storage family as `SemanticMemoryStore`), append-only with tombstones so it survives app kills. Everything the technician does on site lands in the queue **synchronously and locally first** — the network is always a background concern.

---

## Sync engine

```
Reachability.isOnline ──rising edge──▶ SyncEngine.flush()
                                          │ ordered by createdAt
                                          ▼
                          for each pending op: send → mark done
                              │ transient error → backoff (exp, capped), keep pending
                              │ server-side newer state → mark conflict
                              ▼
                      ConflictResolver: last-writer-wins by default;
                      surface "assigned 2 new tasks / version changed while offline"
```

- **Ordering:** strict FIFO by `createdAt` within a session, so a photo can't sync before the step it belongs to.
- **Backoff:** exponential with jitter, capped; `attempts` persisted so it survives restarts.
- **Conflict-lite:** keep a per-session version counter; if the server's counter advanced while offline, mark the op `conflict` and surface it rather than silently overwriting (the vector-clock idea, reduced to a single-user counter).
- **Idempotency:** each op carries its `id`; the receiving end dedups so a retry after a flaky ack is safe.

---

## UX (hands-free + glanceable)

- Reachability drop → one spoken line + persistent HUD chip: *"Offline — work is being saved and will sync when you're back online."* via `GlassesDisplayService.showNavigation` ([:128](../../OpenGlasses/Sources/Services/GlassesDisplayService.swift)).
- Reconnect → spoken *"Back online. Syncing 6 items."* then *"Synced. 2 new tasks were assigned while you were offline."* if conflicts.
- `SyncStatusView` on the phone for the detail (queue depth, retries, conflicts).
- Procedures keep running fully offline (vault + `ProcedureRunner` are on-device); only the *grounding* answer for a free-form question may defer.

---

## Sendable or waiting (2026-11-30)

A sink's `.waiting` outcome is not a failure and never uses up an attempt (being out of the office's
reach must not cost a record), so an op can wait with no end. `pendingCount` counts those ops too, so
every reconnection showed "Back online — syncing 1 item" for work that couldn't go.

`QueuedWork` is the pure rule. A pending op is **waiting** if either of these gives a reason, and
**sendable** otherwise:

- **A hold: what the phone can see now.** `SyncSink.holdReason(for:)` gives the checks `deliver` makes
  before it sends. It only reads: no network, nothing saved. It is asked every time, so it is right before
  the first attempt and after a relaunch, and it goes when its cause does. Every sink that hands ops on
  hands this on too, and a test checks that each one answers.
- **The last wait: what only an attempt can show**, kept in the queue's `last_wait` column. It is set by a
  `.waiting` outcome the phone can't see for itself, and only if the phone was online before and after the
  attempt. Offline attempts leave it as it was; any other outcome, or a wait the phone can see for itself,
  clears it. It survives a relaunch.

| What waits | How it shows | Ends by itself? |
|---|---|---|
| Photographed manual | Hold. **Always waits today:** nothing in the app sets `CapturedManualOutbox.compatiblePeer`, so no office counts as able to take one | No |
| Work owed by a departed or locked managed session, or an access-closure record | Hold, unless an endpoint or office takes that kind | A departed session's work is erased at its erase-by date; otherwise no |
| Workiz report: off or unlicensed, a refused key, or a key a profile took away | Hold. A person removing the key sends the reports first or ends them (below) | No |
| Stock system: off, unlicensed, a refused key, or medical mode | Hold. Removing the connection ends the batch | No |
| Workiz or stock system backing off | Hold, until its time | Yes |
| Stock system out of reach | Last wait | No |
| Clinic workbook: expired sign-in, out of reach, or medical mode | Last wait. The sink also handles `.paused`, but the app never returns it. Signing out or choosing another workbook ends the batch | No |
| Team learning for the portal: no seat, HIPAA mode, or no licence for it | Hold | No |
| Team learning: refused, or the licence service is out of reach | Last wait | No |
| Office record: out of reach, no receipt yet, or evidence still owed | Last wait | No |

**Delivery doesn't change.** Every flush still offers every pending op. Nothing is dropped, failed, ended
or resent because of this, and attempts are counted as before.

**What each count is for:**

| Use | Count | Why |
|---|---|---|
| Reconnection message and sync line; "your work is saved and will sync" when the signal goes (`queuedItems`) | `SyncEngine.sendableCount` | It tells a person that work is going, or will go |
| Launch flush; Sync now; `OfficeReportPump` | `pendingCount` | They decide whether to try, and trying is a waiting op's next chance |
| Job recordings (`smallerItemsWaiting`) | `SyncEngine.hasWorkAheadOfRecordings` | See "What goes before a job recording" |

**Limits.** A receiver that can't be reached is counted until it has been tried online once, because nothing
else can show it. After that, its item isn't counted again until a later attempt ends another way. It still
goes when it can, so it may be delivered without a sync message.

**Field Sync** now shows how many items are waiting, gives each one a Waiting badge, and shows its sink's
reason as one sentence. The reasons are the sinks' own wording, or a service's own sentence: never an op's
payload or the text of a server's reply. A refused team learning gives the reason the job uses, not the
code. The list shows the newest 100 ops, then every pending op that leaves out. Delivered photos keep their
rows, so they could push an old stuck item off the list. The new strings' catalog sync is a change of its own.

### Decided: a report queued when Workiz is removed (2026-12-01)

Before this, a report waited when Workiz was removed, and was sent if a key was ever added again, even months
later or for another account. **Decided:** the person removing the key chooses what happens to the reports. If
none are queued, the key is removed as before.

- **Send reports, then remove.** Each queued report gets a fresh try with no back-off, and the key is removed
  only once every one is known to have gone. Otherwise the key stays, nothing is ended, and the screen says
  why. It waits up to a minute for a sync that is already running, because a second one can't start. Offline,
  it tries nothing. A report queued meanwhile keeps the key, and a key that changed meanwhile isn't removed.
- **Remove without sending.** The reports end and the key goes at once, even during a send: a key that may
  have leaked can't wait. A new key doesn't send them.
- **Send to Workiz again**, on the past job, once Workiz is connected. It sends that job's latest report to
  Workiz only. Sending the job's report again would also have emailed it again, because a Workiz report is
  queued only after the job's report is sent. What has already reached Workiz is kept, so nothing is written
  or posted twice.

The status says only what is known. A report that may have arrived, or that arrived without its client note,
is never called "not sent". `fieldAttempted` is saved before the write, and a refusal undoes only its own
attempt. The new fields are optional, so reports queued by earlier builds still decode.

**Only the person's own Remove does this** (`WorkizRemoval`; a test checks nothing else ends reports this
way). If a profile takes its key away or the phone leaves its organisation, reports keep waiting as before.
The office route still ends them with its own line.

**The sync engine had two gaps, now closed for every kind of item.** A sync reads up to 500 items, then tries
them one at a time:

- It sent each item from that first copy, so an item ended or deleted meanwhile could still go. Each item is
  now read again just before it is tried, and skipped unless it is still pending.
- When the sync ended, every item to be retried went back to pending, even one ended since. Now only items
  the sync still has in flight do.

**Still to check on a phone:** remove the key with a report queued, online and in airplane mode, choosing each
option; remove it without sending, add a key, and send the report again from its job (nothing is emailed);
check the choices with VoiceOver and at the largest text size.

### What goes before a job recording (2026-12-01)

`SyncEligibility` holds job recordings while `smallerItemsWaiting` is true, so reports and receipts go
first. It was `pendingCount > 0`, so **one item that could never be sent stopped every job recording from
going to the office**. A phone paired to an office does queue photographed manuals, and they always wait
today. This was found by reading the code; whether it has happened on a real phone isn't known.

It is now `SyncEngine.hasWorkAheadOfRecordings`: any op that is pending **or being delivered**, and has no
`holdReason`.

| What is queued | Goes before recordings? |
|---|---|
| Held: the phone can see why it can't go | No. Once its hold clears, yes |
| An office record the office hasn't answered, or whose evidence is owed | Yes |
| Any other op waiting on a last wait alone | Yes (see the limits) |
| An op being delivered now, or to be offered again when the flush ends | Yes |
| Delivered, failed or in conflict | No, as before |

- **Why not `sendableCount`:** an office record with no answer yet isn't sendable, but must still go first.
- **Why ops being delivered count:** `pendingCount` leaves them out. Before, a held item behind an office
  record kept recordings back while the record was being sent. With held items ignored, a recording could
  have passed that record. Counting it also closes the same gap where there was no held item: a recording
  sealed during a flush starts a pass of its own.

**What this lets leave a phone:** every sealed recording, old or new, that only this hold was stopping, and
the rest of one partly sent. Nobody has to tap anything. The phone must have the office transport and the
app open, and be connected to its office. Each recording must belong to the current pairing (the transport
refuses any other), and be under 30 days from being sealed or last kept waiting. One the office refused
stays until the technician chooses to keep waiting. Every other check is unchanged: medical mode, blur,
profile, lease, pairing, network, power, the office in reach, and video only on a direct connection. Consent
is asked before recording and written in the signed manifest; it isn't asked again when sending, as before.

**Limits:**

- An item waiting on a last wait alone still holds recordings, and some have no end: a refused team
  learning, a stock system out of reach, a clinic workbook whose sign-in expired. Only a hold is certain
  enough to let a recording past.
- A hold can be short. A recording may go before a Workiz report or stock batch that is only backing off.
- When an item's hold clears part-way through a recording, no more of the recording is offered until the
  item has gone. The chunks already offered (two at most beyond what the office has taken) stay offered.

### Still to check on a phone

- A report queued, then "Connect to Workiz" switched off, through airplane mode on and off several times: no
  sync message. Field Sync shows the report waiting, and why. Switch it on again, and it goes.
- An office phone away from its office with a job record queued: at most one sync message before the office
  has been tried, then none. Back in reach, the record goes.
- A waiting item and a new one together: the message counts only the new one.
- Update from the current build with items already queued: they are all still there, with the same attempts.
- Field Sync with VoiceOver and at the largest text size.
- A phone paired to an office, with a photographed manual waiting and a recording ready, on Wi-Fi and power:
  the recording goes, and the manual still waits.
- The same with a job record the office hasn't confirmed: the job's page says reports go first, and the
  recording starts once the office has confirmed the record.
- The same with the app updated while it already holds a recording: the recording goes without a tap. With
  medical mode on, off Wi-Fi, or off power on a low battery, it stays and says why.

---

## Build order

1. `Reachability` (NWPathMonitor) + `@Published isOnline` + tests via injected path.
2. `QueuedOp` + `OfflineQueue` (sqlite, enqueue/peek/mark, restart-survival) + tests.
3. Route `SessionLogger` entries + `PhotoLogTool` photos through the queue (durable-first).
4. `SyncEngine.flush` with backoff + idempotency; wire to reachability rising edge.
5. `ConflictResolver` (version counter, last-writer, surfaced conflicts) + tests.
6. HUD/TTS offline+reconnect affordances; `SyncStatusView`.

---

## Tests
- `OfflineQueue` — enqueue/flush ordering, survives a simulated app kill (reopen from sqlite), tombstones.
- `QueuedWork` (2026-11-30, `QueuedWorkTests`) — the rule; ten reconnections with a stuck item and no sync message;
  a mix; an item that can go again is counted and sent; attempts; a relaunch and a kill; a queue from an earlier
  build; what each count is used for; every sink answers `holdReason`. Each sink's own tests cover its holds.
- `SyncEngine` — flushes on rising edge only; transient error → retained + backoff; idempotent re-send.
- `ConflictResolver` — advanced server counter → `conflict` (not silent overwrite); no advance → done.
- Field integration — full procedure run offline → queued log + photos → reconnect → all `done`, audit export intact.

---

## Open questions / decisions needed
- **Offline LLM grounding:** queue the *question* for an online answer, or attempt on-device MLX immediately (no connectivity needed)? *Recommendation: try MLX first when present (instant, offline), queue for a stronger cloud answer only if the tech opts in — and note per the Local Model Background memory MLX can't run backgrounded, so foreground-only.*
- **Photo durability vs storage:** keep all captured photos until synced (disk pressure) or cap? *Recommendation: keep until `done`, then move to a capped cache; warn at a disk threshold.*
- **Sync target:** flush to the OpenClaw gateway, a customer endpoint, or just local export until a backend exists? *Recommendation: pluggable sink — local export is the v1 sink, gateway/customer endpoint slot in behind the same interface.*
- **Multi-device:** one technician, one phone in v1 — defer true multi-writer reconciliation. *Recommendation: single-writer assumption; document it.*

---

## Dependencies / prereqs
- [FieldSessionService.swift](../../OpenGlasses/Sources/Services/FieldAssist/FieldSessionService.swift) + [SessionLogger.swift](../../OpenGlasses/Sources/Services/FieldAssist/SessionLogger.swift) + `SessionExporter` (existing) — the session + audit pipeline this makes durable.
- `PhotoLogTool` (existing) — the highest-value op to make offline-safe (evidence capture).
- `SemanticMemoryStore` sqlite pattern (existing) — storage prior art.
- [GlassesDisplayService.swift](../../OpenGlasses/Sources/Services/GlassesDisplayService.swift) (existing) — offline/reconnect HUD affordances.
- Pairs with **[Plan U](U-structured-capture-flows.md)**: structured capture steps are exactly what the queue persists; build T's queue under U's schema.

---

## Why this matters specifically for you
Field Assist is the highest-revenue line in the plan set, and "works without signal" is table stakes for a technician in a basement plant room — the absence of an offline queue is the single biggest gap between the current build and something a contractor will deploy. This is mostly plumbing over services you already have (`FieldSessionService`, `SessionLogger`, `PhotoLogTool`), so it's high-leverage: it makes the existing Field Assist resilient rather than adding a new surface.
