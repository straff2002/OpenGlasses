import Foundation

/// Whether an unfinished feature may run in this copy (Plan OI).
///
/// They are in every build except the phone-only store one and a project generated with
/// `AVENKIN_EXPERIMENTAL=0`. There nothing here runs and no Experimental section is drawn. **Off means off**: the switches are saved on the phone and
/// outlive an update, so a build that only hid them would leave a feature running with no switch to
/// stop it. Every experimental setting is therefore read through `isOn(_:)`, which answers off when
/// the features are not in the build, whatever is saved. The saved choice is left alone and comes
/// back with the next build that has them. `ExperimentalFeatureGuardTests` fails on a saved key read
/// anywhere else.
enum ExperimentalFeaturePolicy {

    /// Whether this binary was compiled with our experimental features.
    static var isCompiledIn: Bool {
        #if AVENKIN_EXPERIMENTAL
        return true
        #else
        return false
        #endif
    }

    /// Tests only, so the ordinary suite can exercise a feature: the guard fails on any use of it in
    /// the app.
    nonisolated(unsafe) static var includedForTesting: Bool?

    static var isIncluded: Bool { includedForTesting ?? isCompiledIn }

    /// Whether this copy has the feature at all. Meta's follow Meta's own, stricter flag.
    static func isIncluded(_ feature: ExperimentalFeature) -> Bool {
        feature.metaFeature == nil ? isIncluded : DATExperimentalPolicy.isCompiledIn
    }

    // MARK: - The switches

    static func isOn(_ feature: ExperimentalFeature, defaults: UserDefaults = .standard) -> Bool {
        isOn(feature, included: isIncluded(feature), defaults: defaults)
    }

    static func isOn(_ feature: ExperimentalFeature, included: Bool, defaults: UserDefaults) -> Bool {
        guard included else { return false }
        if let meta = feature.metaFeature {
            return DATExperimentalPolicy.current(meta, defaults: defaults) == .runs
        }
        switch feature.storage {
        case .flag(let key): return defaults.object(forKey: key) as? Bool ?? feature.startsOn
        case .choice(let key, let on, let off):
            return (defaults.string(forKey: key) ?? (feature.startsOn ? on : off)) == on
        case nil: return true
        }
    }

    /// Saves the wearer's choice for one of ours. Meta's are set through `DATExperimentalPolicy`.
    static func setOn(_ feature: ExperimentalFeature, _ on: Bool, defaults: UserDefaults = .standard) {
        switch feature.storage {
        case .flag(let key): defaults.set(on, forKey: key)
        case .choice(let key, let onValue, let offValue): defaults.set(on ? onValue : offValue, forKey: key)
        case nil: break
        }
    }

    // MARK: - Who sees them

    /// Whether the Experimental sections and page are drawn for this person: only in a build that
    /// has the features, and only where Advanced itself is reachable. They were all in Advanced ›
    /// Developer before, so moving them into ordinary screens must not show them in Simple Mode or
    /// on a managed phone whose company locks Advanced.
    static func sectionsShown(included: Bool, simpleMode: Bool, in context: ManagedSettingsContext,
                              on phone: SettingsHubPhone) -> Bool {
        included && SettingsHub.visibleCategories(simpleMode: simpleMode, in: context, on: phone)
            .contains { $0.id == .advanced }
    }

    // MARK: - Support report

    /// One line beside Meta's: whether our unfinished features are in this build, whether its stamp
    /// agrees, and which are on. Case names only.
    static func reportLine(included: Bool, stamped: Bool, on: [ExperimentalFeature]) -> String {
        var line = "Experimental features: "
        if included {
            line += "in this build · on: " + (on.isEmpty ? "none" : on.map(\.rawValue).joined(separator: ", "))
        } else {
            line += "not in this build"
        }
        if included != stamped {
            line += " · stamp disagrees (Info.plist says \(stamped ? "YES" : "NO"))"
        }
        return line
    }

    static func currentReportLine(identity: AppBuildIdentity = .current,
                                  defaults: UserDefaults = .standard) -> String {
        reportLine(included: isIncluded, stamped: identity.experimental,
                   on: ExperimentalFeature.allCases.filter { $0.storage != nil && isOn($0, defaults: defaults) })
    }
}
