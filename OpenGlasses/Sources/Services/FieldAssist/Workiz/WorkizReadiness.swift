import Foundation

/// Whether the Workiz connection can do its job before a visit starts: the key works, it may read
/// jobs, users and fields, the report field exists, booked times are read in the right zone, and
/// each synced job carries its Workiz reference. Pure: the controller gathers the facts.
struct WorkizReadiness: Equatable {
    enum State: Equatable { case pass, fail, unchecked }
    struct Check: Equatable, Identifiable {
        let id: String
        let title: String
        let state: State
        let line: String
    }

    /// What the probes found. A nil failure means the probe passed.
    struct Facts: Equatable {
        /// Reading users or jobs was refused: the key is wrong, expired or replaced.
        var keyFailure: WorkizFailure?
        /// Reading jobs, users or custom fields was refused for want of a permission.
        var permissionFailure: WorkizFailure?
        var fieldFailure: WorkizFailure?
        var fieldName = WorkizWriteBack.defaultFieldName
        /// A report has reached Workiz from this phone, which proves the write permission.
        var writeConfirmed = false
        /// The account time zone was chosen on this phone (not left as the phone's own).
        var accountZoneChosen = false
        var accountZone = TimeZone.current.identifier
        var phoneZone = TimeZone.current.identifier
        var jobsFromWorkiz = 0
        var jobsWithReference = 0
    }

    let checks: [Check]

    var failures: [Check] { checks.filter { $0.state == .fail } }
    /// Key, permissions and the report field decide it. Time zone and references are reported but
    /// a wrong zone is a warning the person fixes, never a reason the connection stops.
    var isReady: Bool { !checks.contains { ($0.id == "key" || $0.id == "permissions" || $0.id == "field") && $0.state == .fail } }
    var hasWarning: Bool { checks.contains { $0.state != .pass } }

    /// One plain line for the connection: pass or fail for each part.
    var statusLine: String {
        if let first = failures.first { return String(localized: "Not ready: \(first.title.lowercased()). \(first.line)", comment: "Workiz readiness: the first check that failed, then what to do.") }
        if hasWarning { return String(localized: "Ready, with something to check: \(checks.first { $0.state != .pass }?.line ?? "")", comment: "Workiz readiness: ready but one check is not settled.") }
        return String(localized: "Ready: key, permissions, report field and time zone all check out.", comment: "Workiz readiness: every check passed.")
    }

    static func evaluate(_ facts: Facts) -> WorkizReadiness {
        var checks: [Check] = []
        // Key
        if let failure = facts.keyFailure {
            checks.append(Check(id: "key", title: String(localized: "Key"), state: .fail, line: failure.localizedDescription))
        } else {
            checks.append(Check(id: "key", title: String(localized: "Key"), state: .pass, line: String(localized: "Workiz accepted the key.")))
        }
        // Permissions
        if let failure = facts.permissionFailure {
            checks.append(Check(id: "permissions", title: String(localized: "Permissions"), state: .fail, line: failure.localizedDescription))
        } else if facts.keyFailure != nil {
            checks.append(Check(id: "permissions", title: String(localized: "Permissions"), state: .unchecked, line: String(localized: "Not checked until the key works.")))
        } else if facts.writeConfirmed {
            checks.append(Check(id: "permissions", title: String(localized: "Permissions"), state: .pass, line: String(localized: "Can read jobs, users and fields, and write the job update.")))
        } else {
            checks.append(Check(id: "permissions", title: String(localized: "Permissions"), state: .unchecked,
                                line: String(localized: "Can read jobs, users and fields. Writing the job update is checked when the first report is sent.")))
        }
        // Report field
        if let failure = facts.fieldFailure {
            checks.append(Check(id: "field", title: String(localized: "Report field"), state: .fail, line: failure.localizedDescription))
        } else if facts.keyFailure != nil || facts.permissionFailure != nil {
            checks.append(Check(id: "field", title: String(localized: "Report field"), state: .unchecked, line: String(localized: "Not checked until the key and permissions are right.")))
        } else {
            checks.append(Check(id: "field", title: String(localized: "Report field"), state: .pass, line: String(localized: "“\(facts.fieldName)” exists on Workiz jobs.")))
        }
        // Time zone
        if facts.accountZoneChosen {
            let same = facts.accountZone == facts.phoneZone
            checks.append(Check(id: "timeZone", title: String(localized: "Time zone"), state: .pass,
                                line: same ? String(localized: "Booked times are read in \(facts.accountZone).")
                                           : String(localized: "Booked times are read in \(facts.accountZone); this phone is in \(facts.phoneZone), so times shown on the phone are converted.")))
        } else {
            checks.append(Check(id: "timeZone", title: String(localized: "Time zone"), state: .unchecked,
                                line: String(localized: "Booked times are being read in this phone's zone (\(facts.phoneZone)). If Workiz shows a different time for a job, choose the Workiz account's time zone.")))
        }
        // Platform reference
        if facts.jobsFromWorkiz == 0 {
            checks.append(Check(id: "reference", title: String(localized: "Job references"), state: .pass, line: String(localized: "No Workiz jobs are on this phone yet.")))
        } else if facts.jobsWithReference == facts.jobsFromWorkiz {
            checks.append(Check(id: "reference", title: String(localized: "Job references"), state: .pass, line: String(localized: "Every synced job keeps its Workiz reference.")))
        } else {
            let missing = facts.jobsFromWorkiz - facts.jobsWithReference
            checks.append(Check(id: "reference", title: String(localized: "Job references"), state: .fail, line: String(localized: "\(missing) synced jobs have no Workiz reference, so their reports cannot be written back.")))
        }
        return WorkizReadiness(checks: checks)
    }
}
