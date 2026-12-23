import Foundation

// Identifiers the system or the build gives, for technical details (Plan NO §4).
//
// Each type keeps its text only when it has that identifier's own shape, so none can hold a
// sentence, a name with a space in it, or an address. Anything else is `custom`, and a missing
// value is `unknown`. These are the only types in technical details that start from text.

/// A version or build number: digits and dots.
struct TechnicalVersion: Equatable {
    let text: String

    init(_ raw: String?) {
        text = TechnicalShape.keep(raw, matching: #"[0-9]{1,8}(\.[0-9]{1,8}){0,3}"#)
    }
}

/// The hardware's own name for the model, such as `iPhone17,1`. A simulator gives its processor's.
struct TechnicalHardware: Equatable {
    let text: String

    init(_ raw: String?) {
        text = TechnicalShape.keep(raw, matching: "(iPhone|iPad|iPod|Mac)[0-9]{1,3},[0-9]{1,3}|arm64e?|x86_64")
    }
}

/// A language, with its script and region when it has them: `en_NZ`, `zh-Hans-CN`. Anything the
/// person has changed on top of that, such as a calendar, is left off.
struct TechnicalLocale: Equatable {
    let text: String

    init(_ raw: String?) {
        let base = raw?.components(separatedBy: "@").first?.components(separatedBy: "-u-").first
        text = TechnicalShape.keep(base, matching: "[a-z]{2,3}([_-][A-Z][a-z]{3})?([_-]([A-Z]{2}|[0-9]{3}))?")
    }
}

/// An App Store country code.
struct TechnicalCountry: Equatable {
    let text: String

    init(_ raw: String?) {
        text = TechnicalShape.keep(raw, matching: "[A-Z]{2,3}")
    }
}

/// A pair's model, as the SDK names it. `unknown` when there's none.
struct TechnicalGlassesModel: Equatable {
    let text: String

    init(_ raw: String?) {
        text = TechnicalWord.glassesModel(LensPictureScale.modelKey(raw))
    }
}

/// What the system calls itself.
enum TechnicalSystemName: String, CaseIterable {
    case iOS, iPadOS
    case unknown

    init(_ raw: String) {
        self = TechnicalSystemName(rawValue: raw) ?? .unknown
    }
}

/// Which copy of the app this is. A version, build or bundle ID that someone chose for their own
/// copy is `custom`, and only a real commit is kept.
struct TechnicalBuild: Equatable {
    private let identity: AppBuildIdentity

    init(_ identity: AppBuildIdentity) {
        var safe = identity.forTechnicalDetails
        safe.version = TechnicalVersion(identity.version).text
        safe.build = TechnicalVersion(identity.build).text
        safe.commit = AppBuildIdentity.commit(fromInfoValue: identity.commit)
        self.identity = safe
    }

    /// For a report's header: the version, build, commit, channel and variant.
    var summary: String { identity.summary }
    var channel: AppBuildIdentity.Channel { identity.channel }
    var isStampedExperimental: Bool { identity.datExperimental }

    var lines: [String] {
        ["App: \(identity.version) (\(identity.build))",
         "Source: " + (identity.commit.map { "\($0) when the Xcode project was generated" } ?? "not stamped"),
         "Installed from: \(identity.channel.rawValue) (\(identity.bundleID))"]
    }
}

enum TechnicalShape {
    static let unknown = "unknown"

    static func keep(_ raw: String?, matching pattern: String) -> String {
        guard let raw, !raw.isEmpty, raw != "–", raw != unknown else { return unknown }
        let isWhole = raw.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
        return isWhole ? raw : TechnicalEventLine.custom
    }
}

/// The few words the glasses' own records keep as text. Each is printed only when it's one the app
/// or Meta's SDK defines. Anything else is `custom`.
enum TechnicalWord {

    private static func keep(_ word: String, _ isKnown: Bool) -> String {
        isKnown ? word : TechnicalEventLine.custom
    }

    /// A display backend (`BandPracticeSession.activeBackendToken`).
    static func backend(_ word: String) -> String {
        keep(word, ["metaRayBan", "evenG2", "rokidRV101", "none"].contains(word))
    }

    /// A pair's model, as `DeviceType` names it. A phone-only build has none.
    static func glassesModel(_ word: String) -> String {
        #if AVENKIN_PHONE_ONLY
        return keep(word, word == LensPictureScale.unknownModel)
        #else
        let models: Set<String> = [
            LensPictureScale.unknownModel, "Meta Glasses", "Meta Ray-Ban Display", "Oakley Meta HSTN",
            "Oakley Meta Vanguard", "Ray-Ban Meta", "Ray-Ban Meta Optics",
        ]
        return keep(word, models.contains(word))
        #endif
    }

    static func highlight(_ word: String) -> String {
        keep(word, LensPageHighlight.Reason(rawValue: word) != nil)
    }

    /// "576×426".
    static func pictureSize(_ word: String) -> String {
        let sides = word.components(separatedBy: "×")
        return keep(word, sides.count == 2 && sides.allSatisfy { isNumber($0, digits: 5) })
    }

    static func bandFailure(_ word: String) -> String {
        keep(word, InputsProbeFailure(rawValue: word) != nil)
    }

    static func bandEnd(_ word: String) -> String {
        keep(word, ["sessionEnded", "inputsEnded"].contains(word))
    }

    static func wristFailure(_ word: String) -> String {
        keep(word, MotionChannelFailure(rawValue: word) != nil)
    }

    /// A Motion probe error: its own, or the Inputs channel's after `inputs-`.
    static func motionProbeError(_ word: String) -> String {
        guard word.hasPrefix("inputs-") else { return wristFailure(word) }
        let rest = String(word.dropFirst("inputs-".count))
        return keep(word, rest == "ended" || InputsProbeFailure(rawValue: rest) != nil)
    }

    /// A voice invocation's outcome (`VoiceInvocationOutcome.reportToken`).
    static func voiceOutcome(_ word: String) -> String {
        if word.hasPrefix("refused-") {
            return keep(word, VoiceInvocationRefusal(rawValue: String(word.dropFirst("refused-".count))) != nil)
        }
        return keep(word, ["startListening", "interruptAndListen", "alreadyListening"].contains(word))
    }

    /// Why a send to the Display failed (`GlassesDisplayService.failureReason`): Meta's own refusal,
    /// or an error's summary.
    static func displayFailure(_ word: String) -> String {
        if word == TechnicalShape.unknown { return word }
        if word.hasPrefix("refused ") { return refusal(word) }
        return errorSummary(word)
    }

    /// `refused kind`, with a known code, a number, or a message's length after a dot.
    private static func refusal(_ word: String) -> String {
        let token = String(word.dropFirst("refused ".count))
        let kind = token.components(separatedBy: ".")[0]
        guard DisplayRefusalReason.Kind(rawValue: kind) != nil else { return TechnicalEventLine.custom }
        guard token != kind else { return word }
        let detail = String(token.dropFirst(kind.count + 1))
        let isKnown = DisplayRefusalReason.knownCodes.values.contains(detail)
            || DisplayRefusalReason.glassesAppCodes.contains(detail)
            || isNumber(detail, digits: 6)
            || (detail.hasPrefix("len") && isNumber(String(detail.dropFirst(3)), digits: 6))
        return isKnown ? word : "refused \(kind).\(TechnicalEventLine.custom)"
    }

    /// `category(detail)#code`, with a detail the app doesn't list as `custom`.
    private static func errorSummary(_ word: String) -> String {
        let category = word.components(separatedBy: CharacterSet(charactersIn: "(#"))[0]
        guard SafeErrorSummary.Category(rawValue: category) != nil else { return TechnicalEventLine.custom }
        var rest = String(word.dropFirst(category.count))
        var detail = ""
        if rest.hasPrefix("(") {
            guard let close = rest.lastIndex(of: ")") else { return TechnicalEventLine.custom }
            let inside = String(rest[rest.index(after: rest.startIndex)..<close])
            detail = "(" + (displayErrors.contains(inside) || BuiltInNames.errorDetails.contains(inside)
                ? inside : TechnicalEventLine.custom) + ")"
            rest = String(rest[rest.index(after: close)...])
        }
        guard !rest.isEmpty else { return category + detail }
        var code = String(rest.dropFirst())
        if code.hasPrefix("-") { code = String(code.dropFirst()) }
        guard rest.hasPrefix("#"), isNumber(code, digits: 12) else { return TechnicalEventLine.custom }
        return category + detail + rest
    }

    /// The Display's errors by case name: the app's own, and the SDK's in a glasses build.
    private static let displayErrors: Set<String> = {
        var names: Set<String> = [
            "noDisplay", "sessionUnavailable", "displayInUse", "sendTimedOut", "displayDidNotStart",
            "deviceUnavailable", "sessionEndedByDevice", "developerAppUnavailable", "deviceNotWorn",
            "CancellationError",
        ]
        #if !AVENKIN_PHONE_ONLY
        names.formUnion([
            "deviceDisconnected", "invalidVideoURL", "displayError", "noEligibleDevice",
            "sessionAlreadyStopped", "sessionAlreadyExists", "sessionIdle", "capabilityAlreadyActive",
            "capabilityNotFound", "unexpectedError", "thermalCritical", "thermalEmergency",
            "peakPowerShutdown", "batteryCritical", "datAppOnTheGlassesUpdateRequired",
            "dwaUnavailable", "insufficientSDKVersion", "dwaOutOfStuRange", "notRegistered",
        ])
        #endif
        return names
    }()

    private static func isNumber(_ text: String, digits: Int) -> Bool {
        !text.isEmpty && text.count <= digits && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

extension LensPageStats {
    /// The same counts under words technical details may print.
    var forTechnicalDetails: LensPageStats {
        func renamed(_ counts: [String: Int], _ word: (String) -> String) -> [String: Int] {
            var out: [String: Int] = [:]
            for (key, count) in counts { out[word(key), default: 0] += count }
            return out
        }
        var safe = LensPageStats()
        for (name, backend) in byBackend {
            var entry = backend
            entry.highlights = renamed(backend.highlights, TechnicalWord.highlight)
            entry.pictureSizes = backend.pictureSizes.map(TechnicalWord.pictureSize)
            entry.bandFailureReasons = renamed(backend.bandFailureReasons, TechnicalWord.bandFailure)
            entry.bandEnds = renamed(backend.bandEnds, TechnicalWord.bandEnd)
            entry.wristFailureReasons = renamed(backend.wristFailureReasons, TechnicalWord.wristFailure)
            let safeEntry = entry
            safe.update(TechnicalWord.backend(name)) { $0 = safeEntry }
        }
        return safe
    }
}

extension BandCheckResult {
    /// The same result, with its backend named by a word technical details may print.
    var forTechnicalDetails: BandCheckResult {
        BandCheckResult(endedAt: endedAt, ending: ending, backend: TechnicalWord.backend(backend),
                        lessons: lessons, stalePresses: stalePresses, intervalsMs: intervalsMs)
    }
}
