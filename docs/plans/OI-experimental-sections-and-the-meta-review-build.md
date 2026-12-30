# Plan OI — Experimental Features in Their Own Section, and a Build for Meta's Review

**Status:** 🚧 P0 and P1 merged, [PR 1476](https://github.com/straff2002/OpenGlasses/pull/1476), 2026-12-21; a check on a phone is owed. P2 not started. P3 started 2026-12-30: decision 6 taken and built, an app terms page written, the declarations drafted for the owner to check; nothing submitted.
**Origin:** the owner, 2026-12-20. Experimental features are hard to find in Advanced › Developer. They
should sit under an Experimental header in the area they belong to, and a build should be possible with
or without them. The first use is the build Meta reviews, so what is finished and what is not has to be
plain to somebody seeing the app for the first time.
**Related:** Plan [JV](JV-dat-experimental-testflight-lane.md) (Meta's own experimental APIs, a separate
and stricter flag), Plan [OD](OD-capture-button-to-talk.md) (capture button), Plan
[GJ](GJ-remappable-temple-gestures.md) (temple taps), Plan
[OF](OF-pocket-controller-and-one-input-map.md) (one Buttons and Gestures screen), Plan
[OC](OC-glasses-family-choice.md) (HeyCyan glasses), Plan [IK](IK-store-build-without-glasses-sdk.md)
(the phone-only build), Plan [HA](HA-settings-hub-and-org-lockdown.md) (what a managed phone
shows).

## Outcome

- Each settings area ends with an **Experimental** section holding its unfinished features. An area with
  none has no section. The text under a switch says only what the feature does, never how finished or
  how tested it is (owner, 2026-12-20).
- **Advanced & Support › Experimental Features** lists all of them in one place, grouped by area.
- A build flag decides whether the app has any of this. Without it, none of the sections or the page is
  drawn, nothing in them runs, and Settings search does not find them.
- The build Meta reviews is the ordinary one: the glasses SDK in, none of Meta's experimental APIs, and our
  own experiments under their headers, each switched off. It is checked before it is used.

## What is there today (`main` @ `53984b0f8`)

- Experiments are spread over five places: Advanced › Developer; the Glasses screen (Meta's experimental
  switches, in a section with no header); Temple Taps and Run On-Device Model ("experimental" in the
  name); and the model form's Scan local network (a grey "Experimental").
- Advanced › Developer mixes experiments with diagnostics and with switches that are on by default and
  exist to turn a misbehaving feature off.
- The only "experimental" entry in the Settings search index is Run On-Device Model.
- `AVENKIN_DAT_EXPERIMENTAL` covers Meta's experimental APIs only. Our own experiments are in every build.

## Decisions taken (owner, 2026-12-20)

1. An Experimental header in each area, not one list buried in Advanced.
2. Builds can be made with or without our experimental features. **They are in by default, in the build
   for Meta's review too.** Only Meta's own experimental APIs are left out of that one.
3. **The on-device model is not experimental, and is on by default.**
4. **Temple Taps is experimental**, beside Capture button to talk in Glasses › Experimental.
5. **HeyCyan glasses stay a choice in onboarding, with no label** there, in Glasses settings or in the
   support report. It is a choice of glasses, not an experimental feature, so `AVENKIN_EXPERIMENTAL=0`
   does not remove it. (Since 2026-12-26 its name carries "(Beta)", with EYEVUE, Rokid and Even G2: Plan OC,
   decision 8. Still not experimental.)

## Where each one goes

| Feature | Today | Goes to | In the Meta review build |
|---|---|---|---|
| Temple Taps, with Pause after a tap | Hardware & Privacy, a link in Voice & Triggers, and Developer | Glasses › Experimental | Yes, switched off |
| Capture button to talk, Hey Meta, page swipes, twist to zoom, arm pan, full-size photos (Plan [OX](OX-full-size-photos.md), 2026-12-25) | Glasses, no header | Glasses › Experimental | No (Meta's rule) |
| Speech gate | Developer | Voice & Triggers › Experimental | Yes, switched off |
| Hear when I stop | Developer | Voice & Triggers › Experimental | Yes, switched off |
| Voice processing on the phone mic | Developer | Voice & Triggers › Experimental | Yes, switched off |
| Less sensitive turn starts (Gemini Live) | Developer | Voice & Triggers › Experimental | Yes, switched off |
| Try other wordings, Reword spoken questions | Developer | My Manuals › Experimental | Yes, switched on |
| Scan local network | Model form | Stays on the form, drawn only with the flag | Yes |
| Run On-Device Model | Agentic Features | Stays, as an ordinary switch, on by default | Yes |

**Which start on (owner, 2026-12-27).** `ExperimentalFeature.startsOn` is the list: Try other wordings, Reword
spoken questions, Character, OpenAI GPT-Live models, the two Unasked descriptions and Connect your own
agents; and in Meta's flagged lane, Capture button to talk and Full-size photos beside Hey Meta and the page
swipes. A choice already saved wins. Newest copy answers left the list: it is on for everyone. So P3's review
build has these on unless it is generated with `AVENKIN_EXPERIMENTAL=0` or they are turned off first.

**Stays in Developer:** logs, probes, packet lists, the recogniser comparison, frame cadence, Meter as a
store build, and the on-by-default switches (Check Blind Assistant answers, Field-mode tool profile,
Speak as it writes).

The word goes in the header only, so "(Experimental)" comes off the names.

## The flag

- `./Scripts/generate-xcodeproj.sh` defines `AVENKIN_EXPERIMENTAL` and stamps the `Info.plist`, the way
  Plan JV's flag does, unless `AVENKIN_EXPERIMENTAL=0` is set. The phone-only build never has it,
  and asking for both is refused.
- `AVENKIN_DAT_EXPERIMENTAL=1` always includes it. The reverse is not true: our experiments never bring in
  Meta's experimental modules.
- Xcode Cloud runs the generator with no flags, so its tester builds have our experiments and need no
  setting up.
- Being in a build is not being switched on: every switch still starts off.

| Build | Our experiments | Meta's experimental APIs | Glasses SDK |
|---|---|---|---|
| Tester, everything | Yes | Yes | Yes |
| **Meta review and the App Store** (the ordinary build) | **Yes, switched off** | **No** | **Yes** |
| None at all (`AVENKIN_EXPERIMENTAL=0`) | No | No | Yes |
| Phone only (not the App Store version) | No | No | No |

**Off means off.** The switches are saved on the phone and outlive an update. If a build only hid the
section, somebody who had turned a feature on would keep running it with no switch to stop it. So every
experimental setting is read through one function that answers "off" when the flag is absent. The saved
choice is left alone and comes back with the next build that has them.

## P0 — one list, and the flag

- `ExperimentalFeature` (pure): id, area, title, saved key, and whether it is ours or Meta's. The area
  sections, the Experimental Features page and the search index all draw from it. All of ours start off,
  so there is no default to list.
- `ExperimentalFeaturePolicy.isOn(_:)`, and the settings above read through it. Meta's keep
  `DATExperimentalPolicy`, which is stricter, behind the same list.
- The flag, its spec file, the stamp, and a line in the support report.
- Tests: with the flag off, each feature reads off whatever is saved; every feature has exactly
  one area; no experimental key is read anywhere except through the policy (a source scan, as
  `DATExperimentalGuardTests` does); the generator's refusals.

## P1 — the sections and the page

- One `ExperimentalSection` view, last on each area's screen. It and the page draw the same rows, so a
  switch is the same switch in both.
- The Experimental Features page, grouped by area, with the same switches. Each is findable in search.
- Temple Taps moves to Glasses › Experimental, and its other two links go. Help text, the ring's settings
  and the voice footers stop mentioning it when the flag is off.
- **Who sees them.** Simple Mode hides Advanced, and a managed phone locks it unless its profile opens it.
  Moving these switches must not expose them: an Experimental section is drawn only where Advanced would be.
- Accessibility audit of the new section and page.

Plan OF puts Temple Taps on its Buttons and Gestures screen under Voice & Triggers. With this plan, its
temple tap row appears only in a build with our experiments. OF's decision 4 needs that note when it is built.

## P2 — the on-device model, on by default

- `localAgentEnabled` defaults to true. Somebody who turned it off keeps it off.
- It still does nothing until Agentic Features is on and a model is downloaded, and a cloud agent model is
  still preferred where one is picked.
- "Experimental" and "can crash" come out of its title and help.
- **Before the default changes:** one check on the phone. The switch was turned off because Gemma 4 crashed
  while answering. The fix for loading it is in, but the code still records that a full turn through this
  route has not been confirmed on a phone. Ask ten short spoken questions with the model downloaded,
  including one straight after a photo.

## P3 — the build Meta reviews

Meta's guide ([Submit and publish your app](https://wearables.developer.meta.com/docs/develop/dat/submit-and-publish),
read 2026-12-20) describes submitting a **project version** in the Wearables Developer Center, with written
declarations. It describes no upload of the app itself. How a reviewer gets the app is not stated; the
declarations ask for "any information a reviewer needs to test the main flow".

**What blocks a submission**

- Experimental capabilities switched on in the project's Configuration. Turn them off, then create the
  version. Flagged tester builds may need a version with them on; check that before switching.
- A missing app name, light or dark icon, privacy policy link or terms link.
- An unverified organisation.
- Unproven ownership: a build with our real app id and client token, matching bundle id and Team ID, must
  have connected to glasses through Meta AI in the last 90 days. Developer Mode does not count.

**The build**

- Made with no flags. `Scripts/check-archive-dat-experimental.sh` also reads
  our stamp (done in P0); the verdict for this archive must be `STORE-SAFE`.
  Since 2026-12-26 the `test` job in CI requires the same verdict of the app it builds, on every PR.
  It replaced the job that compiled the phone-only variant.
- Walk it from a fresh install, as a reviewer would: onboarding, connect, ask a question, take a photo, use
  the lens on a Display. Nothing unfinished may be on that path outside an Experimental section.

**The declarations: draft answers, each checked against the app**

| Meta asks about | In the app | Work before answering |
|---|---|---|
| What it does; data sent to others | Assistant on the wearer's chosen AI provider; consent is asked per service | List every recipient from `NetworkRouteRegistry` and the privacy manifest, with retention |
| Identifying people | Face recognition was removed 2026-11-13; speaker names are not saved (decision 6) | Answer No |
| Recording people nearby | Video and audio recording, ambient captions, Memory Rewind, Instant Replay | Say for each how people nearby can tell, and what is kept |
| Sensitive places | Medical Compliance mode; clinic use is a planned test, not started (owner, 2026-12-30) | Say so, and what the mode turns off |
| Live streaming | Broadcast, the browser viewer, expert calls | Declare it |
| Content for over-18s | None known | Confirm |

**What approval gives.** The version can go to Meta's Production channel, so people can connect without an
invitation to our tester channel. It does not open the App Store: Meta's iOS guide still says publishing
there is not supported with this SDK. **Owner, 2026-12-29:** the App Store version is this same glasses
build, without Meta's experimental features. It is not phone-only.

**Where it stands, 2026-12-30.** The owner confirms the organisation is verified, the name and both icons are
in, and TestFlight builds have connected through Meta AI. Meta also requires a terms link: the site's terms
covered only the website, so the app has its own page at `/terms/app/`. The review build waits for the open
fix PRs. Left for the owner: the terms and privacy links on Product listing, experimental capabilities off in
Configuration before the version is created, and the declarations, which lock on first submission. Our seven
experiments that start on stay on in the review build unless the owner says otherwise.

## Decisions still needed

6. **Speaker names in captions.** Diarization numbers the speakers, and a name typed for Speaker 1 is
   saved and given to Speaker 1 next time, whoever that is. The app does not recognise voices, but it can
   put the wrong person's name on somebody, and to a reviewer it looks like identification by voice, which
   Meta forbids. **Taken, owner 2026-12-30:** names are forgotten when captions stop or pause, in every
   build, and are never saved. Lines already said keep their label (`settleSpeakerNames`), and names earlier
   versions saved are removed at launch (`RetiredSpeakerNamesCleanup`).
7. **The medical export screen says "Coming Soon"** for platforms that are not built. *Recommended: leave
   those platforms out of the list until they are.* The text is no longer in the sources (2026-12-30).

## Order

P0 and P1 in one PR, then P2, then P3. Decisions 6 and 7 are small and go in before the review build is
made. DAT 1.2.0 (2026-12-17) is out and we pin 1.1.1; nothing read says a review needs it, so adopting it
is separate work.

## Not checked

- Meta's "submission guidelines" are mentioned in the guide without a link, and were not found. They may
  say which kinds of app need extra review.
- The project's current state in the Developer Center: verification, listing, capabilities, last attested
  connection. Only the owner can see it.
