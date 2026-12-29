import Foundation
import UIKit

/// The kinds of line a full report has about this phone, in the order they're printed.
///
/// Technical details don't use these: `TechnicalReport` prints its own facts, so a new kind can't
/// join it by itself. `TechnicalDetailsTests` doesn't compile until a new case is put on one side
/// or the other.
enum SupportPhoneLine: CaseIterable {
    case app, sourceCommit, installedFrom, buildVariant, experimentalFeatures, unfinishedFeatures, system, device
    case language, phoneLanguages, appStoreRegion, mode, aiModel, transcription
    /// The company, technician, licence and enrolment.
    case sender
    case glasses, displayReadings, bandCheck, lensPage, lensFitCheck, lensAnswers, glassesVideoLink
    /// Plan OT: the camera while the phone was locked.
    case lockedCamera
    case voiceInvocations, inputsProbe, motionProbe
    /// Plan OD: the capture button to talk.
    case captureButton
    case replyCheck, manualLanguages
    /// Manual search since the app started: lookups, refusals by reason, second misses, older editions.
    case manualLookups
    /// These two say the business is a clinic, and the second can hold its workbook's name.
    case clinicalStock, clinicWorkbook
    case goals, cards, scenarios
    /// The open job's number.
    case openJob
    /// Plan OF: connected controllers, by the product names they give.
    case controllers
}

extension AppBuildIdentity {
    /// Someone who builds their own copy chooses its bundle id, often with their name in it.
    var forTechnicalDetails: AppBuildIdentity {
        var identity = self
        if bundleID != RegistrationFlow.publishedBundleID { identity.bundleID = TechnicalEventLine.custom }
        return identity
    }
}

extension AppState {

    func phoneLines(for line: SupportPhoneLine, app: AppBuildIdentity, storefront: String?) -> [String] {
        switch line {
        case .app:
            return ["App: \(app.version) (\(app.build))"]
        case .sourceCommit:
            return ["Source: " + (app.commit.map { "\($0) when the Xcode project was generated" } ?? "not stamped")]
        case .installedFrom:
            return ["Installed from: \(app.channel.rawValue) (\(app.bundleID))"]
        case .buildVariant:
            return [GlassesSupportPolicy.reportLine]
        case .experimentalFeatures:
            // Plan JV: whether this binary carries Meta's experimental glasses features (TestFlight
            // only), whether its stamp agrees, and each feature's verdict. Case names only.
            return [DATExperimentalPolicy.currentReportLine(identity: app)]
        case .unfinishedFeatures:
            // Plan OI: whether our own experimental features are in this build, and which are on.
            return [ExperimentalFeaturePolicy.currentReportLine(identity: app)]
        case .system:
            return ["System: \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"]
        case .device:
            return ["Device: \(Self.hardwareIdentifier)"]
        case .language:
            // The app's language and region, then the phone's own list: `en_MX` alone cannot say
            // whether the phone is in English or in a language the app does not ship.
            return ["Language: \(Locale.current.identifier)"]
        case .phoneLanguages:
            return ["Phone languages: \(Locale.preferredLanguages.prefix(3).joined(separator: ", "))"]
        case .appStoreRegion:
            // Which market the app was distributed in — what a region-dependent capability will turn on.
            return [MarketAvailabilityPolicy.supportReportLine(storefront: storefront)]
        case .mode:
            return ["Mode: \(currentMode.rawValue)"]
        case .aiModel:
            // The setting when the report was made, not a description of the turns above it: each
            // turn names the model that answered it, and the setting may have changed since.
            return [Self.activeModelReportLine(Config.activeModel)]
        case .transcription:
            return ["Transcription preference: \(Config.asrEnginePreference.rawValue)"]
        case .sender:
            return Config.reportSupportLines
        case .glasses:
            return glassesPhoneLines()
        case .displayReadings, .bandCheck, .lensPage, .lensFitCheck, .lensAnswers, .glassesVideoLink,
             .lockedCamera, .voiceInvocations, .inputsProbe, .motionProbe, .captureButton:
            return glassesRecordLines(for: line)
        case .replyCheck:
            // Plan NA §6: the reply check since the app started — sentences checked, each flag by
            // what was done, exemptions, trips by surface, replies not checked for language. Counts
            // only; never a sentence, a question or a reading.
            return BlindReplyCheckRecorder.reportLines
        case .manualLanguages:
            // Plan JY P1: each document's detected language and the model it is searched with, and
            // where each script's search model stands. Counts and labels only — no names or text.
            return ManualLanguageReport.current(store: documentStore)
        case .manualLookups:
            // Plan NY P7: manual lookups since the app started — by where they came from, answered,
            // refused by reason, second misses in a turn, answered from an older edition. Counts
            // only; never a question, a passage, a page or a manual's name.
            return ManualLookupRecorder.reportLines
        case .clinicalStock:
            // Plan NJ P1: a clinic's stock history window, how it shares, and the medical mode's
            // pins. Case names and numbers only.
            return ClinicalStockReportLines.current
        case .clinicWorkbook:
            // Plan NK P1: the clinic's workbook — connected, its name, the last send, rows queued.
            // Counts and the name only: no token, no link, no account, no figure.
            return clinicWorkbook.reportLines
        case .goals:
            // Plan IW P2: how many goals are on the go and how long the trail is — counts only.
            return [GoalActivityReportLine.line(goals: GoalStore.shared.goals,
                                                entries: ActivityStore.shared.entries, now: Date())]
        case .cards:
            // Plan KT §10: the Cards section — the switch, the kinds off, and per-kind counts. Case
            // names and numbers only; never a headline, a name, an address or a draft.
            return PreparedCardReport.lines(
                enabled: Config.preparedCardsEnabled,
                disabledKinds: Set(PreparedCardKind.allCases.filter { !Config.preparedCardKindEnabled($0) && !$0.isOptIn }),
                customerTextsAllowed: Config.preparedCardCustomerTexts,
                shownNow: myDayService.todayFeed.cards.count,
                snapshot: PreparedCardMetricsStore.shared.snapshot())
        case .scenarios:
            // Plan KH P1: how many of the scenarios were tried. A count, from the catalogue.
            return [ScenarioReportLine.line(progress: ScenarioProgressStore.shared.progress,
                                            catalogIDs: ScenarioCatalog.all.map(\.id))]
        case .openJob:
            guard let job = FieldSessionService.shared.activeSession, job.endedAt == nil else { return [] }
            return ["Job open: \(job.jobReference.map { "Job \($0)" } ?? JobTabModel.noJobNumber)"]
        case .controllers:
            // Plan OF §7: each connected controller's product name, category and element count, the
            // buttons the wearer changed, and what the last few presses did. Never an identifier,
            // a keyboard's name, or a key with no action.
            return controllerInput.reportLines
        }
    }

    private func glassesPhoneLines() -> [String] {
        #if AVENKIN_PHONE_ONLY
        return []
        #else
        guard isConnected else {
            // Which kind of not connected (Plan HX P3): never added, waiting on the camera
            // permission, listed and out of reach. Case names and a count; no device is named.
            return ["Glasses: not connected", glassesService.reachability.reportLine] + ListenAgainLog().reportLines
        }
        var glasses = "Glasses: connected"
        // A pair the SDK has not named yet reports an empty name, not a missing one. A pair can be
        // named after its wearer, so technical details never read it.
        if let name = glassesService.deviceName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            glasses += " — \(name)"
        }
        if let battery = glassesService.batteryLevel { glasses += ", battery \(battery)%" }
        return [glasses, "Glasses display: \(glassesDisplay.hasDisplayCapability ? "yes" : "no")"]
            + ListenAgainLog().reportLines
        #endif
    }

    /// What the glasses features recorded. Nothing in a phone-only build.
    private func glassesRecordLines(for line: SupportPhoneLine) -> [String] {
        #if AVENKIN_PHONE_ONLY
        return []
        #else
        switch line {
        case .displayReadings:
            // Plan KP §8: whose the in-lens Display was, each time that changed, with the session
            // state behind it (case names and times; nothing that was shown). Connected or not: a
            // report sent after the glasses dropped still says what happened while they were up.
            return glassesDisplay.availabilityReportLines
        case .bandCheck:
            // Plan KP §5: the last band check — lessons passed, presses that didn't arrive, wrong
            // and stale presses, the time between presses, the backend. Counts and case names only.
            return BandCheckReport.lines(for: bandPractice.lastResult)
        case .lensPage:
            // Plan KV §5: the page on the lens since the app started — views opened, zooms, moves,
            // the Show here cues, render and send timings and bytes sent, by backend. Counts and
            // timings only; never a page, its text or its pixels.
            return lensPage.reportLines
        case .lensFitCheck:
            // Plan MU §0: the lens fit check for the glasses on now — the highest number read, the
            // tiles seen and the picture factor they set. The SDK's device type and numbers only.
            return lensFitCheck.reportLines
        case .lensAnswers:
            // Plan MG §3: the answers on the lens — scroll or pages, how many earlier answers the
            // lens holds now, reading views drawn, row presses, earlier answers opened, rows and
            // characters per view. Counts and sizes only; never a question, an answer or a row.
            return hudAnswerCard.reportLines
        case .glassesVideoLink:
            // Which radio link carried the glasses video, as far as the glasses software's own log
            // says, and what the stream delivered. Always present: "not known" is an answer too.
            // A level and three numbers; no device is named.
            return [GlassesVideoLinkReport.line(for: GlassesTransportProbe.shared.snapshot)]
        case .lockedCamera:
            // Plan OT: where the app was when a camera stream last ended, and how many pictures live
            // conversations sent while the phone was locked. A state and a count.
            return [LockedSessionLedger.line(for: LockedSessionLedger.shared.record)]
        case .voiceInvocations:
            // Plan JV P1: each "Hey Meta, open Avenkin" request per glasses — the circumstances it
            // arrived in, how it was answered, and stream errors or a link drop after it, with
            // times. Empty in a build without the feature. Case names and numbers; no device is named.
            return VoiceInvocationLedger.shared.reportLines
        case .inputsProbe:
            // Plan JV P2: each Inputs probe run — every input's kind and source with its time since
            // the run started and whether the wearer's audio was playing, state changes and errors,
            // how it ended and the battery at each end. Empty in a build without the probe. Case
            // names and numbers; no coordinates, and no device is named.
            return InputsProbeLedger.shared.reportLines
        case .motionProbe:
            // Plan NB §5: each Motion probe run, per prompt — the band's samples by source, rate and
            // readings carried, the twist's net and peak in degrees, the pinch's drag bursts and
            // selects with their times, and whether the phone's volume moved. Empty in a build
            // without the probe. Aggregates only; never a sample, and no device is named.
            return MotionProbeLedger.shared.reportLines
        case .captureButton:
            // Plan OD decision 8: the switch's verdict, whether the channel listens, is held behind
            // a probe or the band or failed (with the case), and the last few presses with what
            // each did. "Not in this build" in a build without it. Case names only.
            return CaptureButtonLedger.shared.reportLines
        default:
            return []
        }
        #endif
    }
}
