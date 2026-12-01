import Foundation

/// What the Medical Compliance audit log keeps when a report with conversations is emailed, shared
/// or saved (Plan NO decision 10).
///
/// It says which kind of report, how it was sent and how far it got, and nothing else. There's no
/// way to give it a report, an address, a title or any identifier: every value is one of a fixed
/// list, apart from `attempt`.
struct ReportAudit: Equatable {

    /// How a report leaves the app. Copy isn't one: only technical details can be copied.
    enum Route: CaseIterable {
        case email, share, save
    }

    let kind: AuditEventKind
    let target: AuditTargetClass
    let result: AuditResult
    /// Made up for each tap, so its start and its end can be matched. It identifies nothing else,
    /// and the log keeps only its fingerprint.
    let attempt: UUID

    /// Nil for technical details, which have no conversations and aren't recorded.
    init?(_ contents: ReportContents.Kind, by route: Route, result: AuditResult, attempt: UUID) {
        switch contents {
        case .technical: return nil
        case .reply: target = .replyReport
        case .conversation: target = .conversationReport
        case .day: target = .dayReport
        case .job: target = .jobReport
        }
        switch route {
        case .email: kind = .reportEmail
        case .share: kind = .reportShare
        case .save: kind = .reportSave
        }
        self.result = result
        self.attempt = attempt
    }
}

extension HIPAAComplianceService {

    /// Records it while Medical Compliance is on, and nothing while it's off. **False only when a
    /// record was needed and couldn't be saved**, so a report isn't held up where none is needed.
    /// The log is then left as it was. `ReportScreenModel` opens nothing without the first record.
    func record(_ audit: ReportAudit) -> Bool {
        guard Config.hipaaMode else { return true }
        return record(audit.kind, actor: .wearer, target: audit.target, purpose: .wearerRequest,
                      result: audit.result, correlation: audit.attempt.uuidString)
    }
}
