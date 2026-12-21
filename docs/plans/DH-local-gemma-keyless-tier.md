# Plan DH — Local Gemma as the Universal Keyless Tier

**Status:** 🚧 P1 shipped 2026-08-25 · P2 shipped 2026-08-27 · P3 partially corrected from the
device 2026-08-27 (a photo turn Jetsam-killed the app on a 12 GB phone at 6.2 GB footprint; fixed
by gating on measured headroom via `MemoryHeadroom` + `insufficientMemoryForPhoto` refusal +
restored aspect-preserving pre-resize) — full decode-latency/Metal-contention measurement and P4
remain

## Why

The aim is for the app to work on as many phones as possible. The keyless first-run chain
(Plan DB) resolves: legacy key → Apple Intelligence *if the device has it* → downloaded local
model → unconfigured. Apple Intelligence is device-gated, which leaves a large slice of
perfectly capable iPhones with no on-device brain on the "Start without an API key" path. A
working local Gemma closes that gap: it is the peer **alternative to Apple Intelligence**, not
a curiosity — any device that runs MLX gets a real assistant with no account, no key, and no
cloud. It is also a VLM, which upgrades the assistive tier: continuous scene narration (CV) is
deliberately local-VLM-only, so a reliably-loading Gemma serves the blind wearer as directly as
the keyless newcomer.

An external contribution (PR #331) identified the right problems — the Gemma 4 VLM load
failure, chat-template/parsing fixes with tests, local vision capability — but bundles them
with photo-library/camera/recording refactors that now conflict with the shipped broadcast,
capture-audio, and recording-persistence work. This plan extracts the Gemma value with credit
and closes that PR gracefully, rather than letting it rot as conflicting.

The load failure itself is already fixed upstream (`mlx-swift-lm` — KV-shared layers must not
declare `k_proj`/`v_proj`; the k_norm keyNotFound we reproduced). We track that package on
`branch: main`, so the fix arrives by refreshing the pinned resolution, not by patching.

## P1 — Load + parse correctly

- Refresh `Package.resolved` and the committed `ci_scripts/Package.resolved` (via
  `Scripts/update-package-resolved.sh`) to pull the upstream fix; verify Gemma 4 VLM actually
  loads on-device paths headlessly where possible. Keep the standing constraints tested: the
  1-D token shape for text-factory models, and the Gemma chat-template facts (template lives in
  `chat_template.jinja`, system role merges into the first user turn — a role-flip hazard).
- Port the chat-template/parsing fixes and their tests from PR #331 (`Gemma4ChatPromptTests`
  and related), **crediting the contributor in the commit and PR**. Evaluate whether its
  swift-jinja dependency is genuinely needed for correct templating or whether the existing
  template path suffices — take the smallest dependency footprint that renders the template
  correctly.
- Out of this phase: everything else in #331 (photo album, camera, recording refactors) — close
  the PR with thanks, credit, and a pointer to what was taken; anything of residual value there
  gets re-evaluated against current main separately.

## P2 — First-run integration ✅ (2026-08-27)

- `FirstRunDefaults.resolve` already prefers a downloaded local model when Apple Intelligence
  is absent; make Gemma *offerable* at onboarding: the "Start without an API key" card gains an
  optional "Download offline model" step — size stated up front, progress + resume, storage
  check via the existing budget/headroom machinery, and honest copy: on an Apple Intelligence
  device the assistant works now and the download is an upgrade; on other devices the assistant
  is ready when the download completes.
- Device capability gate: a conservative RAM/chip heuristic decides whether Gemma is offered at
  all — a phone that would thrash gets the cloud-provider paths, stated plainly, not a broken
  local tier.

**As built.** `OfflineModelOffer` is the pure decision — RAM, free disk and what is already on
disk in, one of four verdicts out (offer with its size, already downloaded, no room, device too
small) — plus the copy each verdict carries, so the wording is asserted headlessly rather than
only read in a running UI. Ordering is deliberate: a model already downloaded beats every other
answer, then the capability gate, then storage. The gate's threshold is the offered model's own
catalog `minimumRAMGB` and a test pins the two together, so the model list stays the single place
a tier line is drawn; an unreadable volume is never a reason to refuse.

The offer sits on the keyless provider's page, and that page is now reachable on **two** kinds of
device. Where Apple Intelligence exists the card is unchanged and the download is framed as an
upgrade ("the assistant already works on this iPhone…"). Where it does not, the "Start without an
API key" card is shown for the first time — gated on the offer being real — and the download is
framed as what makes that path work. A phone below the bar sees no keyless card and, if it
reaches the page another way, is told plainly that the cloud providers are its path.

The download reuses the local-model screen's service call and its `DownloadProgressRow`, so there
is one download path in the app with one cancel, one resume and one progress reading. Leaving
mid-download is stated in the footer rather than left to faith, and both ends of the wait are
spoken for VoiceOver.

**Revised 2026-09-11 ([#465](https://github.com/straff2002/OpenGlasses/pull/465)): a phone under
the floor is offered a smaller model, not refused.** The four verdicts above left a phone below
Gemma's 8 GB floor (6 GB iPhones such as the 14 Pro) with nothing, although most of the catalog
carries no floor. `Verdict.offerSmaller` now offers the first catalog entry that fits (in
`LocalModelCatalog.entries` order, never the primary): SmolVLM2 2.2B, stated as 1.5 GB. It gets
its own storage check at its own size and its own already-downloaded check, and its copy says
plainly that it is the smaller model. `deviceTooSmall` is kept for a device nothing in the catalog
fits. The same change routed every RAM gate through `LocalLLMService.deviceMeetsRAMFloor`, which
rounds reported memory up to the nominal size. That fixed the model picker hiding Gemma on 8 GB
phones, which report about 7.5 GB. The decision is covered headlessly (`OfflineModelOfferTests`,
18 to 26 cases). **Owed:** a run on a 6 GB device (iPhone 14 Pro).

**Revised 2026-12-18: the fallback a 6 GB phone is offered fits it.** SmolVLM2 2.2B was stated as
1.5 GB when #465 chose it; FC P0 measured it at 4.5 GB of unquantized weights, which a 6 GB phone's
memory refuses to load (`MemoryHeadroom.canLoad`), yet it stayed the fallback. Build 858's
TestFlight testers made the cost concrete: 8 of the 22 public-link phones are 6 GB models without
Apple Intelligence. SmolVLM2 2.2B now carries an 8 GB floor, and the fallback follows
`LocalModelCatalog.smallPhonePreference` (Qwen 2.5 3B, then LFM2.5, then the rest of the catalog in
picker order) instead of picker order. Qwen 2.5 3B is a 1.7 GB download, a tool candidate, and
answers without LFM2.5's reasoning pause. `OfflineModelOfferTests` checks that every model a 6 GB
phone can be offered fits a 4 GB kill limit with the small-phone reserve. That limit is the one
`LocalMemoryBudgetTests` assumes, not one measured on our hardware. **Still owed:** the 6 GB device
run.

**Also in this change (not from this plan):** the delete-and-reinstall welcome-back page. The
Keychain outlives an app delete and `UserDefaults` does not, so the onboarding gate read surviving
credentials as "already set up" and skipped silently. `Config.isReinstall` is the pure verdict —
credentials on file, no completion flag, and no corroborating long-lived default — captured once
at launch before any migration writes. In that state onboarding *shows*, with the first page in a
welcome-back variant offering "Restore my setup" (the old silent path, chosen) or "Set up fresh".
Both exits set the completion flag and run the `Wearables.configure()` path; a true fresh install
is unchanged.

## P3 — Vision wiring

Route the local vision tier (scene narration, vision_assess consumers that accept a local
model) through Gemma's VLM where it beats the current local option — measured, not assumed:
decode latency and the Metal contention constraint (VLM decode vs on-device TTS synthesis) are
the deciders, per the CV plan's duty-cycle reasoning.

### P3 correction from the device (2026-08-27)

A photo turn to the loaded Gemma killed the app to the home screen. The Jetsam event: terminated
for **per-process-limit** while frontmost, at a 6.2 GB footprint, on a 12 GB iPhone.

Two decisions in P1/P3 were wrong together, and each was defensible alone:

1. **The tier was decided on marketing RAM.** `multimodalTurnPlan` gave anything ≥ 12 GB the full
   prompt, full history and no image cap. But device RAM is not the constraint — iOS's per-process
   allocation cap is, and it does not scale with the box on the shelf. With multi-gigabyte weights
   resident and the camera pipeline live, a 12 GB phone had a few hundred megabytes left to
   allocate and was still on the "roomy" tier. The plan now takes the headroom measured at *turn
   time* (`os_proc_available_memory()` via `MemoryHeadroom`), treats a roomy-but-full device as
   constrained, and refuses the image outright below a floor — spoken honestly
   (`LocalLLMError.insufficientMemoryForPhoto`) rather than as a process kill.
2. **The forced 896² pre-resize was removed** on the reasoning that Gemma's processor picks its own
   canvas and its own soft-token count. That is true of the *token* count and beside the point for
   memory: preprocessing a full-resolution frame materialises it as float pixels on top of an
   already-resident model. The cap is back, but computed aspect-preserving from the frame's own
   dimensions rather than passed as a square — so the crop the removal was defending survives, and
   the long edge follows the tier.

Both are pure decisions and are tested against injected headroom values, including the measured
crash scenario. The performance matrix in P4 should now record headroom alongside tok/s, since
headroom is what decides whether a photo turn happens at all.

## P4 — Deferred device work

The performance matrix this plan exists for: which phones run it acceptably (decode tok/s,
first-token latency, battery/thermal over a session), measured on hardware. P2's capability
gate gets its real thresholds from this.

## Non-goals

- Merging PR #331 wholesale, or its photo/camera/recording refactors.
- Background local inference (on-device MLX cannot run backgrounded — standing constraint;
  cloud remains the only background path).
- Replacing provider sign-in as the mainline onboarding: zero-paste sign-in stays the
  95% path; Gemma is the no-account/offline tier.
- New model formats or a model-management UI beyond the single offer + the existing local-model
  surface.
