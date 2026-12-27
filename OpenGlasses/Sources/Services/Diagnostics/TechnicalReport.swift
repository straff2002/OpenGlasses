import Foundation

/// The one technical section every report has (Plan NO §4). On its own, it's the whole of
/// *Technical details only*.
///
/// **It's built from allowed facts, each with its own type, and has no way to take free text.** No
/// property here is text, a list of text or untyped, and none is a conversation, a job, a document
/// or any other store. The few types that start from text (`TechnicalIdentifiers.swift`) keep only
/// an identifier's own shape. Where a record kept by the glasses' features holds a word as text,
/// `TechnicalWord` prints it only if it's one the app or Meta's SDK defines. App events come only
/// from the event ring, through `TechnicalEventLine`, and crashes only from Plan MB's notes.
/// `TechnicalReportGuardTests` reads this file and fails on a property that could hold more.
///
/// Pure: it reads no store, clock or locale.
struct TechnicalReport {

    var phone: Phone
    /// Nothing in a phone-only build.
    var glasses: Glasses?
    var counts = Counts()
    var selfTest: [SelfTest] = []
    /// Everything the event ring holds. Only the report's period is printed.
    var events = DiagnosticRing.Snapshot()
    var crashNotes: [CrashNote] = []
    var lastScreens: [LastScreens] = []

    struct Phone {
        var build: TechnicalBuild
        var systemName: TechnicalSystemName
        var systemVersion: TechnicalVersion
        var hardware: TechnicalHardware
        var language: TechnicalLocale
        var phoneLanguages: [TechnicalLocale]
        var storefront: TechnicalCountry
        var mode: AppMode
        var provider: LLMProvider?
        var transcription: ASREnginePreference
    }

    /// Counts only. Nothing here says what was counted.
    struct Counts {
        var replyCheck = BlindReplyCheckTally()
        var documents = ManualLanguageReport.Counts()
        var manualLookups = ManualLookupTally()
        var goals = GoalActivityReportLine.Counts()
        var cards: Cards?
        var scenarios = ScenarioReportLine.Counts()
    }

    struct Cards {
        var isOn: Bool
        var kindsOff: Set<PreparedCardKind>
        var customerTextsAllowed: Bool
        var shownNow: Int
        var metrics: PreparedCardMetricsSnapshot
    }

    struct Glasses {
        var link: Link
        /// The wearer's switches for Meta's experimental features.
        var experimentalSwitches: [DATExperimentalPolicy.Feature: Bool] = [:]
        var display = DisplayReportRecord()
        var bandCheck: BandCheckResult?
        var lensPage = LensPageStats()
        /// The pair the lens fit check was for, and its reading.
        var fitModel = TechnicalGlassesModel(nil)
        var fitReading: LensPictureScale.Reading?
        var answers = Answers()
        var videoLink = GlassesVideoLinkSnapshot.noVideo
        var lockedCamera = LockedSessionLedger.Record()
        var voiceInvocations: [[VoiceInvocationLedger.Entry]] = []
        var inputsProbe = InputsProbeLedger.Record()
        var motionProbe = MotionProbeLedger.Record()
        /// Plan OD: the capture button to talk.
        var captureButton = CaptureButtonLedger.Record()
        /// HeyCyan glasses, while that family is chosen (Plan OC): readings, counts, typed
        /// reasons and the hex frame log, never an identifier (`HeyCyanReport`).
        var heyCyan: HeyCyanReportRecord?
        /// EYEVUE glasses, while that family is chosen (Plan OZ): the same kinds of value (`EyevueReport`).
        var eyevue: EyevueReportRecord?
        var even: EvenReportRecord?
        /// Glasses that are only a Bluetooth headset (Plan MF P0): fixed words, never their name.
        var audioGlasses: AudioGlassesReportRecord?

        enum Link {
            case connected(battery: Int?, hasDisplay: Bool)
            case notConnected(GlassesReachability)
        }
    }

    /// The answers on the lens.
    struct Answers {
        enum Style: String {
            case scroll, pages
        }

        var stats = LensReadingStats()
        var held = 0
        var style = Style.pages
    }

    /// One of the app's own self-tests, and how it went. Never its message.
    struct SelfTest: Equatable {
        /// `SubsystemProbes`' tests, by their ids.
        enum Test: String, CaseIterable {
            case glasses, camera, hud, query, tts, telemetry, wakeword

            /// The tests this build runs, in its order.
            static var offered: [Test] {
                GlassesSupportPolicy.isSupported ? allCases : [.query, .tts, .wakeword]
            }
        }

        enum Result: Equatable {
            case notRun
            case passed(seconds: Double)
            case failed(seconds: Double, reason: ProbeFailureReason)
        }

        var test: Test
        var result: Result
    }
}

// MARK: - Printing

extension TechnicalReport {

    /// The whole section for `[start, end)`: the phone, the self-test, the crashes and the app's
    /// events, always in that order.
    func lines(from start: Date, to end: Date, now: Date, timeZone: TimeZone) -> [String] {
        var lines = JobTranscriptExport.heading("This phone")
        lines += phoneLines(now: now, timeZone: timeZone)
        lines += JobTranscriptExport.heading("Self-test")
        lines += selfTestLines
        lines += crashLines(from: start, to: end, timeZone: timeZone)
        lines += eventLines(from: start, to: end, now: now, timeZone: timeZone)
        return lines
    }

    /// In the order `SupportPhoneLine` prints them.
    func phoneLines(now: Date, timeZone: TimeZone) -> [String] {
        var lines = phone.build.lines
        lines.append(GlassesSupportPolicy.reportLine)
        lines += experimentalLines
        lines.append("System: \(phone.systemName.rawValue) \(phone.systemVersion.text)")
        lines.append("Device: \(phone.hardware.text)")
        lines.append("Language: \(phone.language.text)")
        let languages = phone.phoneLanguages.prefix(3).map(\.text).joined(separator: ", ")
        lines.append("Phone languages: \(languages)")
        lines.append(MarketAvailabilityPolicy.supportReportLine(storefront: phone.storefront.text))
        lines.append("Time zone: \(JobTranscriptExport.Format(timeZone: timeZone).offset(now))")
        lines.append("Mode: \(phone.mode.rawValue)")
        lines.append("AI model set now: \(phone.provider?.displayName ?? "none")")
        lines.append("Transcription preference: \(phone.transcription.rawValue)")
        lines += glassesLines(timeZone: timeZone)
        lines += counts.replyCheck.reportLines
        lines += ManualLanguageReport.lines(counts.documents)
        lines += counts.manualLookups.reportLines
        lines.append(GoalActivityReportLine.line(counts.goals))
        if let cards = counts.cards {
            lines += PreparedCardReport.lines(enabled: cards.isOn, disabledKinds: cards.kindsOff,
                                              customerTextsAllowed: cards.customerTextsAllowed,
                                              shownNow: cards.shownNow, snapshot: cards.metrics)
        }
        lines.append(ScenarioReportLine.line(counts.scenarios))
        return lines
    }

    private var experimentalLines: [String] {
        guard GlassesSupportPolicy.isSupported, let glasses else { return [] }
        return [DATExperimentalPolicy.reportLine(flagged: DATExperimentalPolicy.isCompiledIn,
                                                 stamped: phone.build.isStampedExperimental,
                                                 channel: phone.build.channel, glassesSupported: true,
                                                 switches: glasses.experimentalSwitches)]
    }

    private func glassesLines(timeZone: TimeZone) -> [String] {
        guard GlassesSupportPolicy.isSupported, let glasses else { return [] }
        var lines = glasses.link.lines
        lines += glasses.display.lines(timeZone: timeZone, reason: TechnicalWord.displayFailure)
        lines += BandCheckReport.lines(for: glasses.bandCheck?.forTechnicalDetails, timeZone: timeZone)
        lines += LensPageReport.lines(for: glasses.lensPage.forTechnicalDetails)
        lines += LensFitCheckSession.reportLines(model: glasses.fitModel.text, reading: glasses.fitReading)
        lines += LensReadingReport.lines(stats: glasses.answers.stats, heldTurns: glasses.answers.held,
                                         style: glasses.answers.style.rawValue)
        lines.append(GlassesVideoLinkReport.line(for: glasses.videoLink))
        lines.append(LockedSessionLedger.line(for: glasses.lockedCamera))
        lines += VoiceInvocationLedger.lines(glasses.voiceInvocations, timeZone: timeZone,
                                             word: TechnicalWord.voiceOutcome)
        lines += InputsProbeLedger.lines(for: glasses.inputsProbe, timeZone: timeZone)
        lines += MotionProbeLedger.lines(for: glasses.motionProbe, word: TechnicalWord.motionProbeError)
        lines += CaptureButtonLedger.lines(for: glasses.captureButton, timeZone: timeZone)
        lines += HeyCyanReport.lines(for: glasses.heyCyan)
        lines += EyevueReport.lines(for: glasses.eyevue)
        lines += EvenReport.lines(for: glasses.even)
        lines += [glasses.audioGlasses?.line].compactMap { $0 }
        return lines
    }

    /// Every test this build has, run or not.
    private var selfTestLines: [String] {
        SelfTest.Test.offered.map { test in
            (selfTest.last { $0.test == test } ?? SelfTest(test: test, result: .notRun)).line
        }
    }

    private func crashLines(from start: Date, to end: Date, timeZone: TimeZone) -> [String] {
        let notes = crashNotes.filter { $0.at >= start && $0.at < end }
        let heading = JobTranscriptExport.heading("Crashes the phone recorded (\(notes.count))")
        guard !notes.isEmpty else { return heading + ["None in this period."] }
        let isOneDay = Self.isOneDay(from: start, to: end, timeZone: timeZone)
        let stamp = Self.formatter(isOneDay ? .time : .dateAndTime, timeZone: timeZone)
        let runs = CrashRunMatcher.runs(history: events.history, lastScreens: lastScreens,
                                        excluding: events.runID)
        return heading + CrashReportSection.lines(notes: notes, runs: runs, lastScreens: lastScreens,
                                                  time: { stamp.string(from: $0) })
    }

    private func eventLines(from start: Date, to end: Date, now: Date, timeZone: TimeZone) -> [String] {
        let events = timeline(from: start, to: end, now: now)
        var lines = JobTranscriptExport.heading("App events (\(events.count))")
        guard !events.isEmpty else { return lines + [JobTranscriptExport.noEventsNote] }
        let time = Self.formatter(.time, timeZone: timeZone)
        let date = Self.formatter(.date, timeZone: timeZone)
        // Over more than one day, each day starts with its date.
        let isOneDay = Self.isOneDay(from: start, to: end, timeZone: timeZone)
        var day = ""
        for event in events {
            if !isOneDay {
                let eventDay = date.string(from: event.at)
                if eventDay != day { lines.append("── \(eventDay) ──") }
                day = eventDay
            }
            lines.append("\(time.string(from: event.at))  \(TechnicalEventLine.safeLine(event.line))")
        }
        return lines
    }

    /// A full report prints these again as they were logged, where a name in them was left out.
    func namedEventLines(from start: Date, to end: Date, now: Date, timeZone: TimeZone) -> [String] {
        let time = Self.formatter(.time, timeZone: timeZone)
        return timeline(from: start, to: end, now: now)
            .filter { TechnicalEventLine.safeLine($0.line) != $0.line }
            .map { "\(time.string(from: $0.at))  \($0.line)" }
    }

    /// The period's events, with a line at each gap and at the start of each run. The period is cut
    /// out first, so a run that began before it is still marked.
    private func timeline(from start: Date, to end: Date, now: Date) -> [DiagnosticRing.TimelineLine] {
        func inPeriod(_ entries: [DiagnosticRing.Entry]) -> [DiagnosticRing.Entry] {
            entries.filter { $0.timestamp >= start && $0.timestamp < end }
        }
        return DiagnosticRing.timeline(history: inPeriod(events.history), current: inPeriod(events.current),
                                       historyProblem: events.historyProblem, now: now)
    }

    private static func isOneDay(from start: Date, to end: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.isDate(start, inSameDayAs: end.addingTimeInterval(-1))
    }

    private enum Stamp: String {
        case time = "HH:mm:ss"
        case date = "yyyy-MM-dd"
        case dateAndTime = "yyyy-MM-dd HH:mm:ss"
    }

    /// One formatter for a whole section: there can be 28,000 events.
    private static func formatter(_ stamp: Stamp, timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = stamp.rawValue
        return formatter
    }
}

extension TechnicalReport.Glasses.Link {
    var lines: [String] {
        switch self {
        case .connected(let battery, let hasDisplay):
            return ["Glasses: connected" + (battery.map { ", battery \($0)%" } ?? ""),
                    "Glasses display: " + (hasDisplay ? "yes" : "no")]
        case .notConnected(let reachability):
            return ["Glasses: not connected", reachability.reportLine]
        }
    }
}

extension TechnicalReport.SelfTest {

    init(test: Test, outcome: SubsystemTestRunner.Outcome?) {
        self.test = test
        if let outcome {
            result = outcome.passed ? .passed(seconds: outcome.seconds)
                : .failed(seconds: outcome.seconds, reason: outcome.reason ?? .notRecorded)
        } else {
            result = .notRun
        }
    }

    /// The same words as `SubsystemTestRunner`'s debug log line.
    var line: String {
        switch result {
        case .notRun:
            return "NOT RUN — \(test.name)"
        case .passed(let seconds):
            return "PASS — \(test.name) (\(SubsystemTestRunner.format(seconds)))"
        case .failed(let seconds, let reason):
            return "FAIL — \(test.name) (\(SubsystemTestRunner.format(seconds)), \(reason.token))"
        }
    }
}

extension TechnicalReport.SelfTest.Test {
    /// `SubsystemProbes`' own name for the test.
    var name: String {
        switch self {
        case .glasses: return "Glasses Link"
        case .camera: return "Camera Photo"
        case .hud: return "HUD Render"
        case .query: return "AI Query"
        case .tts: return "Text to Speech"
        case .telemetry: return "SDK Telemetry"
        case .wakeword: return "Wake Word"
        }
    }
}
