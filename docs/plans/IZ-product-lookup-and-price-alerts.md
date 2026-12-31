# Plan IZ — Product Lookup and Price Alerts ("what is this, what does it cost, tell me if it drops")

**Status:** 🚧 P0, P1 and P2 built 2026-12-25 (see "P0 as built", "P1 as built" and "P2 as
built"). `product_lookup` names the product in front of the camera from its barcode or its pack and
gives what shops charge with each shop named. `price_watch` keeps a watch on a named product, and
the app checks each watch twice a day, in the background too since 2026-12-31 (Plan
[LM](LM-background-and-notification-foundation.md) P5, headless). Not yet run on a phone or glasses: the device
pass at the end of P2 is owed.
**Extends:** `BarcodeScannerTool` (`scan_code`), `WebSearchTool` (`web_search`), the structured-vision
pattern (`StructuredVisionService` / `AssessmentSchema`), `AgentScheduler` (background checks).
**Related:** Plan [GF](GF-recipe-add-ons.md) (`http`/`extract` steps — not the route, see Decisions),
Plan [GN](GN-agent-notebook.md) / [IW](IW-goals-and-activity-trail.md) (where a watched price
surfaces), Plan [BZ](BZ-notification-digest.md) (delivery), Plan [DZ](DZ-local-gguf-and-durable-agent-runtime.md)
PR6 (durable scheduler — a dependency for alerts that survive a relaunch), Plan
[R](R-mcp-egress-and-tool-poisoning-screen.md) (egress screening), Plan
[GP](GP-nearby-opening-hours.md) (the same "one external data source behind a route" shape).

---

## Trigger

Shopping is the oldest glasses demo and the app half-does it three different ways: a "Price Check"
quick action that reads a tag with the model, a shopping persona whose prompt *claims* barcode
lookups and price comparison it cannot perform, and `scan_code`, which decodes an EAN and then says
"Found EAN barcode: 9415…" and stops. Nothing turns a code into a product, nothing fetches a price,
and "tell me if it gets cheaper" has no mechanism at all — the only scheduler runs model prompts
and only in Agent Mode.

## Outcome

- "What's this?" over a barcode → "That's a 500 g bag of Whittaker's dark chocolate. Around twelve
  dollars at the two supermarkets I can see online; reviews are good, 4.6 from a few hundred."
- No barcode → the camera still (filtered) goes to the model with a product schema; the lookup
  continues from the name and brand it reads, with "I think" when the read is uncertain.
- "Tell me if it drops under ten dollars" → a **price watch**: checked once or twice a day, spoken
  or put in the digest when the condition is met or after 30 days ("still twelve dollars; keep
  watching?"). "What am I watching?" lists them; "stop watching the chocolate" removes one.
- Honest about sources: prices are what a web search returned, with the store named; never an
  invented number, never a price without a store, and "I couldn't find a price" when there is none.
- Phone: a product card (name, brand, image if the source gave one, prices by store, watch button);
  HUD: one line, name and best price.

## What exists today (verified 2026-10-18)

- `BarcodeScannerTool`: `VNDetectBarcodesRequest` over `filteredStill(for: .onDeviceVision)`
  (`cachedFrameOnly`, never captures), symbologies ean8/ean13/upce/code39/93/128/itf14/pdf417 (+ qr),
  **output is a sentence**, no structured payload; in `untrustedOutputTools`; hidden when glasses are
  disconnected; `PhoneCapturePolicy .askOnPhone`. No dedicated tests (routing tests only).
- `WebSearchTool`: Perplexity → Tavily → Brave → SearXNG → Tavily keyless → DuckDuckGo, each
  returning `String?`, **free text only**, each with its own `URLSession`; route `.webSearch`
  (`[.promptText]`, `.publicWeb`, `blockedWhenLocalOnly`, manifest `SearchHistory`); in
  `hipaaDisabledTools` and `untrustedOutputTools`. Native arguments are **not** egress-screened
  (`EgressScreen` runs on the MCP seam only). Tests cover SearXNG URL building only.
- Hardened fetch exists: `BoundedHTTPClient` (DNS-pinned, profiles with byte caps and MIME lists)
  + `URLFetchGuard` (SSRF) + `UntrustedNetworkFeaturePolicy`, used by `QRContextTool` (8000-char raw
  text, no HTML stripping). `HTMLTextStripper` is EPUB-oriented. `PlaybookStore.executeHTTPStep` is
  the only generic `http` step. GF's `RecipeRunner`/`extract` do not exist.
- Structured vision: `AssessmentSchema { kind, jsonSchema, systemPrompt, confidenceFloor, makeCard,
  backstop }` registered in `AssessmentSchemaRegistry` (`instrument_reading`, `first_aid_triage`);
  `StructuredVisionService.assess` = filtered still → `analyzeFrameStructured` → card → qualifier
  with `AIProvenance`. `look_closely` already says "a price, a total" in its description.
- Prompts and personas that promise this: `QuickAction "price-check"`, `preset-shopping-assistant`
  ("scan barcodes… for product information and reviews", "price comparisons"), the wine preset,
  `VisionIntentDetector` phrases ("how much does", "what's the price"), `UncertaintyDetector`
  freshness regex `price of`.
- Scheduler: `AgentScheduler.ScheduledTask { prompt, intervalMinutes, … }` runs a **full LLM turn**
  per task, Agent-Mode-gated, foreground timer only, at most one task per 5/30 min cycle, result
  reaches the wearer only via `agentNotificationQueue.enqueue` when `speakResult`. Non-agent
  periodic mechanisms: `ProactiveAlertService` (calendar, 30 s timer), `MyDayDelivery` (60 s),
  `GeofenceTool` (region monitoring), local notifications (`TimerTool`, `PomodoroTool`). **No
  BGTaskScheduler anywhere**; `UIBackgroundModes` = audio, bluetooth-central, external-accessory.
- Digest: `DigestSource { calendar, geofence, proactive, agent, reminder, sync }` (exhaustive
  switches in `MyDayDigestPolicy`); `NotificationDigestService.ingest(...)`, 50 items, staleness by
  priority (low 30 min, medium 2 h, high never).
- A new tool must also appear in: `ToolEffectClassification` row, `OfflineToolPolicy` table,
  `ToolEffectClass` classification, `PhoneCapturePolicy` (camera), `ToolsSettingsView` name,
  `Config.internetRequiringTools`, a `NetworkRoute` if it owns a transport, an
  `OutboundFrameConsumer` case if it reads a still, `untrustedOutputTools` if it returns web content.

## Design

### One tool, three steps (`product_lookup`)

`identify → price → (optional) watch`, each a pure, testable stage behind a seam.

**Identify (`ProductIdentity`, pure + two seams).**
- Barcode path: `scan_code`'s decoder is lifted into `BarcodeDecoder` (pure over `VNBarcodeObservation`
  values: symbology, payload, GTIN normalisation — EAN-8/13, UPC-A/E to a 14-digit GTIN with check-digit
  validation, `ProductCode { gtin, raw, symbology }`). `scan_code` keeps its spoken output and gains a
  structured `codes` field the router can hand on.
- Camera path (no code): a `product_read` `AssessmentSchema` — `{ name, brand, variant/size,
  category, visibleText[], confidence }` through the existing `StructuredVisionService` (filtered
  still, scope `.visionAssessment`, provenance-qualified). Confidence under the floor → "I can't
  make out the product; try the barcode."
- `ProductQuery` = `{ gtin? , name?, brand?, variant? }` with a `spokenName` and a `searchPhrase`
  builder (brand + name + size; GTIN appended when present — search engines index GTINs well).

**Price (`PriceSearch`, pure parsing over the search seam).**
- Reuses `WebSearchTool`'s provider chain through a new structured entry point
  `WebSearchTool.structured(query:) -> SearchResultSet { answer?, results: [{ title, url, snippet,
  price? }] }` (the providers already return titles/URLs/snippets internally; today they are
  flattened to a string). No new transport, same `.webSearch` route, same Local-Only refusal.
- `PriceExtractor` (pure): finds currency amounts in titles and snippets (`$12.50`, `NZ$`, `€`,
  `£`, `12,50 €`, "from 12.00"), binds each to the result's **host** as the store, drops amounts
  that are clearly not a unit price (ranges without a low, "save $X", percentages, totals in reviews),
  converts nothing (the wearer's currency only; others reported as-is), and returns
  `[PriceObservation { amount, currency, store, url, observedAt, isApproximate }]`. Deterministic,
  table-tested against snippet fixtures. Two or more observations within 15 % → "around"; one → "one
  store lists it at"; none → "I couldn't find a price".
- `ReviewSummary` (pure): rating + count when a snippet carries "4.6 (312)", "4.6 out of 5",
  "312 reviews"; absent otherwise. No sentiment inference.
- `ProductPhraser` (pure): the spoken line (name, approximate price, stores, rating), ≤ 2 sentences;
  HUD line "Whittaker's Dark 500 g · ~$12". Prices are read with the store; never a bare number.

**Watch (`PriceWatch`).**
- `PriceWatch { id, query: ProductQuery, condition: .below(amount, currency) | .anyDrop(from:) ,
  createdAt, lastChecked, lastBest: PriceObservation?, state: .watching | .met | .expired |
  .stopped, expiresAt (30 d) }` in `PriceWatchStore` (`Application Support/Shopping/price-watches.json`,
  registered in `DataStoreRegistry`, deleteAll, 20 watches cap).
- `PriceWatchChecker` (pure decision over a `SearchResultSet`): met when the best observation
  satisfies the condition from a store seen before **or** two stores agree; a single new cheaper
  store is "possibly" and said so. Each check records the best observation (history capped at 10
  per watch) so "how has it moved?" has an answer.
- **Scheduling without Agent Mode.** A new `PeriodicCheckService` (foreground/alive timer like
  `ProactiveAlertService`, 60 s tick, presence-throttled) runs due checks: default **twice a day**
  (morning and evening slots shared with My Day), one network search per watch per check, under a
  daily budget (default 10 searches), skipped under `PowerPosture.reserve`, offline or Local Only.
  It is not an agent prompt — no model turn, no `[NOTHING]` convention — so it needs no Agent Mode.
  When Plan DZ PR6's durable scheduler lands, the checker plugs into it unchanged. A `BGAppRefreshTask`
  path is **not** in v1 (GN decides background refresh for the app as a whole).
- Delivery: `DigestSource.shopping` (new case; `displayTag` "Price"; eligible for My Day as an
  `update` when `met`), ingested with `priority .medium` (met → `.high` so it does not go stale),
  threadKey = watch id; spoken through `agentNotificationQueue.enqueue` only when `met` and the
  wearer is present (the queue already handles disconnected/quiet). Expiry (30 d) produces one
  digest line asking to keep or stop; no reply → stopped.

### Tool surface

`product_lookup` actions: `identify` (default; uses the last `scan_code` result if under 60 s old,
else the camera schema), `price` (for a named product, no camera), `watch` (`below`, `currency`),
`watches`, `stop_watch`. Semantics `.external(.bestEffort)` → `write` only for `watch`/`stop_watch`
(shape-keyed, Plan [IX](IX-scoped-grants-and-read-only-integrations.md)); `identify`/`price` are
reads. In `untrustedOutputTools` (web content), `internetRequiringTools`, `OfflineToolPolicy
.needsNetwork` (identify-by-barcode alone is `.degraded`: it can still say what the code is).
`PhoneCapturePolicy .askOnPhone` ("Frame the product or its barcode, then take the photo.").
Roster: `.productLookupTool` scope `.visionAssessment` via the chokepoint (the barcode read stays
`.onDeviceVision` inside `scan_code`).

### Honesty and safety

- The shopping persona and quick-action prompts are **rewritten to name the tool** instead of
  promising abilities; the wine preset likewise. `VisionIntentDetector`'s price phrases route to
  `product_lookup`.
- Search arguments pass through `EgressScreen` on the native seam for this tool (a product name
  is not a secret, but the screen is cheap and a model could put anything in `query`).
- No purchasing, no carts, no account connections, no affiliate links; a URL may be opened by the
  wearer from the phone card only.
- `PrivacyLog.shopping(.identified | .priced | .watchChecked | .watchMet, provider:, observations:)`
  — counts and provider, never the product name or query (search history is a manifest-declared
  data type already; the log stays content-free).
- Local Only / HIPAA: `web_search` is already disabled; `product_lookup` inherits — identify by
  barcode still names the code type, nothing else.

## Phases (one PR each)

**P0 — Pure core.** `BarcodeDecoder` + GTIN normalisation, `ProductQuery`, the `product_read`
schema (prompt + JSON schema + `makeCard`), `SearchResultSet` + per-provider structured parsing
(fixtures for Perplexity citations, Tavily results, Brave `web.results`, SearXNG, DuckDuckGo
instant answers), `PriceExtractor`, `ReviewSummary`, `ProductPhraser`, `PriceWatch` + codec +
`PriceWatchChecker`. Tests: `BarcodeDecoderTests` (UPC-E expansion, EAN-8 → GTIN-14, bad check digit
refused, code128 is not a GTIN), `PriceExtractorTests` (table of 25 snippets: currencies, European
decimals, "from", "save", percentages, review-count false positives, two stores agree → around),
`ReviewSummaryTests`, `ProductPhraserTests` (exact lines; never a bare price), `SearchResultSetTests`
(each provider fixture → same shape; a provider with only `answer` yields zero priced results),
`PriceWatchCheckerTests` (met rules, single-store "possibly", expiry, history cap),
`ProductReadSchemaTests` (card from fixtures; floor).

**P0 as built (2026-12-25).** In `Services/Shopping/`: `ProductCode` + `BarcodeDecoder`,
`ProductQuery`, `SearchResultSet`, `PriceObservation` + `PriceExtractor` + `PriceSummary`,
`ReviewSummary`, `ProductPhraser`, `PriceWatch` + `PriceWatchCodec` + `PriceWatchChecker`,
`ProductRead`; and `StructuredVision/Schemas/ProductReadSchema`. The decisions were taken at their
recommended defaults: native code (1), a camera-only read (3), prompts rewritten (4), every
service through one parser (5). Decision 2, the cadence, belongs to P2.

Where it differs from the design above:

- **Prompts first.** The shopping and wine prompts could not wait for the tool they are to name:
  they told the model it could look products up, and it answered from memory. They now say a
  price is what is on the tag or what a web search returns, with its shop, and that a barcode
  gives a number. P1 rewrites them again to name `product_lookup`. The "Price Check" quick action
  only reads the tag in view and is unchanged.
- **No `price` field on a result.** None of the five services sends a structured price, so the
  field would always be empty. Prices come from `PriceExtractor` alone.
- **2D codes.** `BarcodeDecoder` also reads a GS1 Digital Link (`…/01/<gtin>`) and a GS1 element
  string in a QR, Data Matrix or Code 128, because retail packs now carry them. A plain Code 128
  is still not a product.
- **More is dropped than the list above.** Unit prices ("$2.40 per 100g", and "$4.80/kg" even when
  it is the only amount), delivery charges, spending thresholds, instalments, subscriptions,
  prizes, and any amount on a page that discusses prices without selling (Reddit, Wikipedia,
  YouTube and the like). So loose produce priced by weight gets "I couldn't find a price".
- **A bare "$".** A shop whose address ends in a dollar country (`.nz`, `.au`, `.ca`, `.sg`,
  `.hk`, `.us`) settles it. Otherwise it is read as the wearer's currency when that is a dollar,
  else US dollars, and marked assumed, which the spoken line says ("if that's in New Zealand
  dollars"). `kr`, `zł` and `Kč` are not read.
- **Three shapes, not two.** `PriceSummary` says "around" only when more than half the shops are
  within 15 % of each other, so one bulk pack does not move it. Shops that disagree are a spread:
  "prices vary, from $9.99 at … to $14.50 at …".
- **A lower bound never meets a watch.** "From $9" beating the condition is "possibly", like a
  single new shop. A shop becomes known once a check has recorded it, so the same price at the
  next check meets the watch.
- **Shop names** fall back to the address's own word ("paknsave.co.nz" → "Paknsave") when neither
  the service nor the page title names the site. The device pass should judge how that sounds.

Tests: `BarcodeDecoderTests`, `ProductQueryTests`, `SearchResultSetTests`, `PriceExtractorTests`
(a table of 43 snippets), `PriceSummaryTests`, `ReviewSummaryTests`, `ProductPhraserTests`,
`PriceWatchCheckerTests`, `ProductReadTests`, `ProductReadSchemaTests`, `ShoppingPresetTests`.
The first ten were run with Swift 6.2 on Linux against the real sources (95 tests pass), with
stand-ins for five app types the schema file touches. `ShoppingPresetTests` needs the app and has
not been run; nor has the suite on a simulator.

**P1 — Tool and surfaces.** `product_lookup` registered with every roster/table entry,
`WebSearchTool.structured`, `scan_code` structured field, `StructuredVisionService` schema
registration, prompt rewrites, product card and HUD line, egress screen on the native seam for
this tool. Tests: `ProductLookupToolTests` (fake search + fake assess: barcode path, camera path,
uncertain read, no price, Local Only), `OutboundFrameConsumerTests` / `OfflineToolPolicyTests` /
`ToolEffectClassificationTests` green, `PromptInjectionPolicyTests` includes the tool.

**P1 as built (2026-12-25).** `product_lookup` (`NativeTools/ProductLookupTool`) with actions
`identify` and `price`, and arguments `product` (a name) and `barcode` (digits). With neither it
takes one still. `WebSearchTool.structured(query:)` runs the same services in the same order over
the same route, and each service's fetch is now shared between it and `web_search`.
`ProductLookupReply` composes what the model is given.

Where it differs from the design above:

- **One still, one scope.** The tool takes its own still under `.visionAssessment` and reads the
  barcode from it on the device (`ProductBarcodeReader`). Only with no barcode does the same
  picture go to the model. So "what is this" is one call, not `scan_code` then `product_lookup`,
  and there is no 60-second memory of the last scan. With the privacy filter unavailable nothing is
  read; `scan_code` still reads a barcode then. A fresh photo is taken (`.photoOnly`), because the
  stream's frame is too soft for bars.
- **`product_read` is not a `vision_assess` kind.** A published assessment card ends "Have a
  qualified person verify this before you act on it", which is wrong on a chocolate bar. The tool
  calls `StructuredVisionService.read(_:imageData:note:)`, new here, which makes the same model
  call and presents nothing. The schema stays unregistered.
- **No product card.** The answer is in the conversation with its shop links, the way a web
  search's is. The lens gets one line for eight seconds ("Whittaker's Dark Ghana, 250 g · ~$6.40").
- **`identify` searches only for a barcode.** A pack the camera read has said what it is, so
  nothing is searched until `price` is asked. A product the model names has nothing left to
  identify, so it is priced whichever action was sent.
- **An unnamed barcode is named by the model, from page titles.** The reply lists up to four
  titles and says to name the product only if they agree. The tool's output is framed as outside
  text (`untrustedOutputTools`).
- **`scan_code` gains a note, not a field.** A tool returns text, so a retail barcode now reads
  "EAN barcode: 9419000030107 (a retail product number: 9419000030107)", and a misread says so.
- **Off in Local Only.** `product_lookup` is in `hipaaDisabledTools` with `web_search`, rather than
  left on to name a code type: `scan_code` already does that. `OfflineToolPolicy` is `.needsNetwork`.
- **The egress profile covers `product` and `barcode`.** A search phrase the tool builds from what
  the camera read is not model-written and is not screened.
- **No `PrivacyLog.shopping` event.** The search logs as a web search does (provider, status, error
  class). A new event kind is left to P2, which has checks worth counting.
- **Prompts name the tool by what it does** ("use the product lookup tool when you have it"),
  because a prompt cannot know the tool is on offer: it is sealed on a vault-only job and off in
  Local Only. `VisionIntentDetector` is unchanged: it decides whether a turn carries a picture and
  never picks a tool.
- **Not in the everyday tool set.** Like `scan_code`, it is declared in full where the model's
  window allows and found through `lookup_tools` otherwise. Whether shopping asks reach it on a
  small model is for the device pass.

Tests: `ProductLookupToolTests` (barcode path, camera path, uncertain and unreadable reads, no
picture, named product, bad numbers, no price, nothing found, Local Only), `ProductLookupReplyTests`,
`ProductLookupSurfacesTests` (every table entry, and the `scan_code` note), more cases in
`BarcodeDecoderTests`. The first two and the decoder cases were run with Swift 6.2 on Linux, the
tool against stand-ins for the camera and app types (121 tests pass with P0's). The surfaces tests,
the `web_search` change and the Vision reader compile only for iOS and first ran in CI.

**P2 — Watches.** `PriceWatchStore` + registry entry, `PeriodicCheckService` (slots, budget,
power, presence), `DigestSource.shopping` + My Day eligibility + exhaustive-switch updates,
`watch`/`watches`/`stop_watch` actions, Settings › Shopping (watches list, check frequency, budget).
Tests: `PeriodicCheckServiceTests` (fake clock: two slots a day, budget stops at 10, reserve skips,
offline skips, a met watch enqueues once), `DigestCoreTests` update, `DataStoreRegistryTests` green
(ET matrix regenerated). Device pass (owed): ten real supermarket barcodes (hit rate of the identify
step by provider), three camera-only products, a watch across two days, and the phone-locked check
(expected: skipped until foreground — recorded as a limit).

**P2 as built (2026-12-25).** A watch is set by `price_watch` (`NativeTools/PriceWatchTool`), kept
by `PriceWatchStore` (`Application Support/Shopping/price-watches.json`, registered as
`priceWatches`) and checked by `PriceCheckService`. What differs from the design above:

- **A second tool, not three more actions.** `price_watch` has `set`, `list` and `stop`;
  `product_lookup` keeps `identify` and `price` and stays a read. One tool with both would have
  been declared a writer for every call: a timed-out lookup would read as "outcome unknown, do not
  retry", and a plain "what is this" would be filed in the activity trail as a change.
- **A watch needs a name in words.** `price_watch` has no camera. The model looks the product up
  first, so the wearer hears what a pack was read as before thirty days of checks start on it. A
  bare barcode number is refused for the same reason.
- **Setting a watch is its first check.** `set` makes one search, records the best price and the
  shops seen, and files the watch. A price already under the one asked for at two shops sets no
  watch and says so. With no `below`, the watch is on any drop from the cheapest firm price found;
  with no price found either, it asks for a price.
- **Asking again replaces.** A second watch on the same product (same barcode, or the same name
  with case, spacing and punctuation ignored) replaces the first. Twenty running watches at most;
  the newest twenty finished ones are kept for the phone's screen.
- **The schedule is its own, not My Day's.** `PriceCheckPlanner` (pure) opens a morning slot at
  07:00 and an evening slot at 17:00, local time. A slot stays open until the next one, so a phone
  first opened at two makes the morning's check then. Ten searches a day, five to a slot, the
  longest-unchecked watches first; a watch checked in the last four hours waits for the next slot.
  The day's count is three plain values in `UserDefaults`.
- **In the background wake (2026-12-31).** The service joins the shared wake (Plan
  [LM](LM-background-and-notification-foundation.md) P5) at its next open slot. It looks at the time left before
  each search. A pass cut short counts the searches it made and leaves the slot open: the rest are checked next
  time, and none twice. A firm drop found with nobody there is also one notification, silent in quiet hours.
- **Held, not skipped.** Offline or in reserve power the slot stays due and runs when the phone is
  back. Checks never run with the switch off, with the `price_watch` tool switched off, or in
  Medical Compliance mode (where the tool that stops a watch is off too).
- **A check never asks for permission.** The timer's search goes through
  `WebSearchTool.asksForPermission = false`: a search service the wearer has not allowed is refused
  without a question on the screen, and the slot is spent so the refusal happens once.
- **Told through the digest, not the agent queue.** `AgentNotificationQueue.enqueue` opens the
  microphone for a reply and files its own digest item. A notice is instead filed under
  `DigestSource.shopping` (tag "Price"), one item per watch. A firm drop is priority high, so it is
  a My Day row, is shown on the lens for eight seconds, and is said aloud only when the wearer is
  present, the assistant is awake, nobody is mid-turn and it is outside quiet hours. A possible
  drop and an ended watch are priority medium and stay in the digest.
- **Settings › Everyday › Price Watches**, under My Day & Routines, not a "Shopping" screen: the
  running watches with what each last saw and when it ends, the finished ones, stop and delete,
  delete all, and one switch for the check. Check frequency and the budget are fixed, not settings.
- **No `PrivacyLog.shopping` event** here either. Each search logs as a web search does.
- **Not a subject store.** `priceWatches` is the wearer's own list (`deleteSubject` n/a), first
  unlock, excluded from backup. A file that cannot be read, or that a later build wrote, is left as
  it is and nothing is written over it.

Tests: `PriceWatchBookTests`, `PriceCheckPlannerTests`, `PriceWatchPhraserTests`,
`PriceCheckServiceTests` (a fake clock and search: two slots a day, the budget stops at ten, reserve
power, offline, Medical Compliance and the switch all hold, a drop is delivered once, one new shop
is "possibly" and then met, a watch stopped mid-search stays stopped, a refused search spends the
slot), `PriceWatchToolTests`, `PriceWatchStoreTests`, `PriceWatchSurfacesTests`. All but the last
two were run with Swift 6.2 on Linux (169 tests pass with P0's and P1's). The store, the settings
screen, the app wiring and the table entries compile only for iOS and first ran in CI.

Owed, and not possible from a build machine: the device pass above. Also unchecked on a phone: how
often the timer fires with the app in the background, and whether a shopping ask on a small model
finds `price_watch` through `lookup_tools`.

## Risks

- **Price quality.** Snippets are noisy; the extractor is conservative on purpose and the phrasing
  always names the store. The device pass measures hit rate per provider and the plan may end with
  "Perplexity only" if the free providers are too thin.
- **Provider terms.** Shopping queries at scale on free tiers (Tavily keyless, DuckDuckGo) may be
  rate-limited; the daily budget and twice-a-day cadence keep it small. No scraping of retailer
  pages in v1 (that is why `BoundedHTTPClient` is not used here).
- **Background reality.** With the app closed, checks run only when iOS allows a background wake, or when
  the wearer's own Shortcut starts one (since 2026-12-31; before that, only while the app was alive).
- **Region.** Currency symbols are ambiguous (`$`); the wearer's currency is assumed and said when
  it matters ("twelve dollars, if that's New Zealand dollars").

## Decisions for the owner

1. **Not a GF recipe.** The price extractor and watch checker are the value and must be tested
   native code; GF has no extraction logic yet. *Recommend native.* (A GF add-on could later add a
   retailer-specific source.)
2. **Watch cadence** twice a day (recommended) or hourly with a smaller budget?
3. **Camera-only identify in v1** (recommended; it is what the quick action already pretends to do)
   or barcode-only first?
4. **Rewrite the shopping persona** to the tool (recommended) or retire it?
5. **Provider for priced results**: all providers through the structured parser, or Perplexity /
   Tavily only (they return structured citations; DuckDuckGo rarely has prices)?

## Out of scope

Purchasing or carts, retailer accounts, affiliate links, retailer-page scraping, a product
database or offline catalogue, nutrition from barcodes (Plan [JA](JA-guided-workouts-and-nutrition-trends.md)
reads labels with the camera), currency conversion of foreign prices, and any background refresh
beyond the alive-app timer.
