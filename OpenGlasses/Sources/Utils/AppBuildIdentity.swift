import Foundation

/// Which copy of the app this is: version, build, the source it was generated from, how it was
/// installed and under which bundle id.
///
/// A support report used to carry the version and build alone, and a build number does not name a
/// commit — several merges can share one — nor say whether the phone runs the published app or a
/// contributor's own build of it (support report, 2026-10-05: neither could be answered).
struct AppBuildIdentity: Equatable {
    enum Channel: String, Equatable {
        case appStore = "App Store"
        case testFlight = "TestFlight"
        /// Signed with a development or ad-hoc profile: built and installed from Xcode, or
        /// side-loaded. A contributor's own build is always this.
        case development = "development build"
        case simulator = "simulator"
    }

    /// The Info.plist key the generated project fills with the commit (see
    /// `Scripts/generate-xcodeproj.sh`).
    static let commitKey = "AvenkinSourceCommit"
    /// The Info.plist key that says whether the build carries Meta's experimental glasses APIs
    /// (Plan JV): `YES` only in a project generated with `AVENKIN_DAT_EXPERIMENTAL=1`.
    static let datExperimentalKey = "AvenkinDATExperimental"
    /// The Info.plist key that says whether the build carries our own unfinished features (Plan
    /// OI): `YES` unless the project was generated with `AVENKIN_EXPERIMENTAL=0`, or phone-only.
    static let experimentalKey = "AvenkinExperimental"

    var version: String
    var build: String
    /// The commit the Xcode project was generated at, shortened. Exact for a cloud build, which
    /// generates on every run; for a local build it is the commit at the last regeneration, so the
    /// source can be newer — never older. Nil when the build was not stamped.
    var commit: String?
    var channel: Channel
    var bundleID: String
    /// Stamped as a TestFlight-only build with Meta's experimental glasses APIs (Plan JV). Such a
    /// build is never submitted for review, so every report from one says so on its first line.
    var datExperimental: Bool = false
    /// Stamped as a build with our own unfinished features (Plan OI).
    var experimental: Bool = false

    /// How this copy was installed, from what the bundle carries. A store or TestFlight build has
    /// its provisioning profile stripped. Sandbox receipts also occur during App Review, so
    /// this is a support hint and must never decide which features the binary offers.
    static func channel(isSimulator: Bool, hasEmbeddedProfile: Bool, receiptName: String?) -> Channel {
        if isSimulator { return .simulator }
        if hasEmbeddedProfile { return .development }
        return receiptName == "sandboxReceipt" ? .testFlight : .appStore
    }

    /// An unstamped build leaves the placeholder unexpanded, empty or "unknown"; none is a commit.
    static func commit(fromInfoValue value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespaces),
              !value.isEmpty, value != "unknown", !value.contains("$"),
              value.allSatisfy(\.isHexDigit) else { return nil }
        return String(value.prefix(9))
    }

    /// Only the literal `YES` an experimental spec sets; an unexpanded placeholder is not a stamp.
    static func datExperimental(fromInfoValue value: String?) -> Bool {
        value?.trimmingCharacters(in: .whitespaces) == "YES"
    }

    /// One line, for a report's header: `2026.10 (460) · 1a2b3c4d5 · TestFlight · com.example.app`,
    /// with `· DAT experimental` after the channel for a build with Meta's experimental APIs, or
    /// `· experimental features` for one with only our own.
    var summary: String {
        let flagged: String? = datExperimental ? "DAT experimental" : experimental ? "experimental features" : nil
        return (["\(version) (\(build))"]
                + [commit, channel.rawValue, flagged, AppBuildVariant.current.rawValue, bundleID].compactMap { $0 })
            .joined(separator: " · ")
    }

    /// This copy, read once: none of it can change while the app runs. The receipt's name comes from
    /// iOS's app database, which can be slow to answer. Read afresh on every use, that lookup was
    /// what the main thread was doing when iOS ended build 858 for not opening in time.
    static let current = AppBuildIdentity.read(from: .main)

    /// This copy's build number alone. It never asks for the receipt, so launch code uses this.
    static var currentBuild: String { buildNumber(of: .main) }

    private static func buildNumber(of bundle: Bundle) -> String {
        bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
    }

    private static func read(from bundle: Bundle) -> AppBuildIdentity {
        func info(_ key: String) -> String? { bundle.object(forInfoDictionaryKey: key) as? String }
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        return AppBuildIdentity(
            version: info("CFBundleShortVersionString") ?? "–",
            build: buildNumber(of: bundle),
            commit: commit(fromInfoValue: info(commitKey)),
            channel: channel(
                isSimulator: isSimulator,
                hasEmbeddedProfile: bundle.url(forResource: "embedded", withExtension: "mobileprovision") != nil,
                receiptName: receiptName(in: bundle)),
            bundleID: bundle.bundleIdentifier ?? "–",
            datExperimental: datExperimental(fromInfoValue: info(datExperimentalKey)),
            experimental: datExperimental(fromInfoValue: info(experimentalKey)))
    }

    /// The receipt's file name: `receipt` for a store install, `sandboxReceipt` for TestFlight.
    /// Only the name is wanted — the file need not exist — and the property that carries it is
    /// deprecated in favour of an asynchronous StoreKit call that can wait on the network, which a
    /// report written offline cannot. Read by key, behind a check that the property is still there.
    private static func receiptName(in bundle: Bundle) -> String? {
        let key = "appStoreReceiptURL"
        guard bundle.responds(to: NSSelectorFromString(key)) else { return nil }
        return (bundle.value(forKey: key) as? URL)?.lastPathComponent
    }
}
