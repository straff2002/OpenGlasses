import Foundation

/// Whether reports treat this phone as a company's (Plan NO decision 4). Pure.
///
/// Stricter than `JobVaultPhone`, which stops counting an expired code beside a personal purchase
/// and a revoked enrolment: for reports, the company's jobs could still be on the phone.
struct ReportPhone: Equatable, Sendable {

    /// Any enrolment record on the phone: in force, lapsed, revoked, stored with a profile that no
    /// longer verifies, or stored but unreadable.
    var hasStoredEnrolment = false
    /// A signed organisation code, in date or expired, whatever the owner has bought since.
    var licence = JobVaultPhone.Licence.none
    /// The phone is leaving an organisation and hasn't finished.
    var departureIsPending = false

    var isCompany: Bool { licence != .none || isCompanyWithoutLicence }

    /// Whether this would still be a company phone with its code removed.
    var isCompanyWithoutLicence: Bool { hasStoredEnrolment || departureIsPending }

    /// What removing the licence code changes about reports. The second sentence only where it's
    /// true: not if the phone stays a company's, had no signed code, or is in Medical Compliance.
    func licenceRemovalMessage(medicalCompliance: Bool) -> String {
        licence == .none || isCompanyWithoutLicence || medicalCompliance
            ? String(localized: "Earlier jobs stay on this phone.")
            : String(localized: "Earlier jobs stay on this phone. After the code is removed, reports that include them can be addressed to the app's developer.")
    }

    @MainActor
    init(manager: OrgProfileManager, licence: JobVaultPhone.Licence,
         departure: OrgDeparture?, departureIsUnreadable: Bool) {
        self.init(hasStoredEnrolment: manager.record != nil || manager.hasEnrolment,
                  licence: licence,
                  departureIsPending: departure?.isPending ?? departureIsUnreadable)
    }

    init(hasStoredEnrolment: Bool = false, licence: JobVaultPhone.Licence = .none,
         departureIsPending: Bool = false) {
        self.hasStoredEnrolment = hasStoredEnrolment
        self.licence = licence
        self.departureIsPending = departureIsPending
    }

    /// This phone, read now.
    @MainActor
    static var current: ReportPhone {
        ReportPhone(manager: .shared,
                    licence: JobVaultPhone.licence(code: LicenseService.shared.storedCode,
                                                   publicKeyBase64: LicenseService.productionPublicKeyBase64,
                                                   now: FieldAssistEntitlement.shared.clock()),
                    departure: OrgDepartureService.shared.departure,
                    departureIsUnreadable: OrgDepartureService.hasUnreadableStored)
    }
}
