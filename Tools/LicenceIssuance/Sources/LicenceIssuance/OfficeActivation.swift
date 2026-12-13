import Foundation

/// Plan NU P0c — an Avenkin Office activating online. The vendor's service receives the office's request with the
/// company's activation key, and these rules decide whether it binds that office to the company. Once bound, every
/// profile the company is issued (`SalesBook.profileInput`) carries the office's `officeAuthority` and the settings it
/// asked for, so a renewal, a payment or a change of edition never drops the office.
///
/// The checks run in the order the office's contract gives (the private service's `Avenkin.OfficeActivation.v1`):
/// the licence, the activation key, the office already bound, then the settings. The key itself never reaches this
/// package: the service passes the name of its activation file (`ActivationKeyMint.fileName`), which is what the
/// customer record keeps.

/// The office's own request (`avenkin.office-activation-request`, version 1), as far as these rules read it. The
/// fields the vendor sets (the lease, the AI model, the vault pack, the lockdown) are the preset's and the partner's,
/// so the office's values for them are not read; the office notes the difference when the profile comes back.
public struct OfficeActivationRequest: Codable, Equatable {
    public let format: String
    public let version: Int
    public let requestId: String
    public let profileRequest: ProfileRequest
    public struct ProfileRequest: Codable, Equatable {
        public let profileId: String
        public let licenceCode: String?
        public let officeAuthority: ProfileContract.OfficeAuthority
        public let settings: [String: ProfileContract.Setting]?
        public init(profileId: String, licenceCode: String?, officeAuthority: ProfileContract.OfficeAuthority,
                    settings: [String: ProfileContract.Setting]?) {
            self.profileId = profileId; self.licenceCode = licenceCode; self.officeAuthority = officeAuthority; self.settings = settings
        }
    }
    public static let format = "avenkin.office-activation-request"
    public init(requestId: String, profileRequest: ProfileRequest) {
        self.format = Self.format; self.version = 1; self.requestId = requestId; self.profileRequest = profileRequest
    }
}

/// The office bound to a company: its administrator's public key, its transport policy and the settings it asked for.
/// Kept on the customer record; absent until an office activates, and never encoded when absent.
public struct OfficeBinding: Codable, Equatable {
    public let administratorPublicKey: String
    public let transportPolicy: String
    /// The office's settings, each checked by `ProfileContract.checkSetting`. A setting the preset fixes or the partner
    /// chose keeps the vendor's value; these fill in only what those leave open.
    public let settings: [String: ProfileContract.Setting]
    /// The request that bound it, for the journal. Never the key.
    public let requestId: String
    /// The office's X25519 sealing key, registered by its administrator (`OfficeAIKey`), so the company AI key can be
    /// sealed to the office as `credentials.officeAiModel`. Nil until registered, and never encoded then.
    public var sealingPublicKey: String? = nil
}

/// Why an office was not activated. The names are the contract's refusal codes.
public enum OfficeActivationRefusal: Error, Equatable {
    /// Not a code this ledger issued.
    case licenceInvalid
    /// Genuine, but not a code of a company with an Avenkin Office.
    case notDesktopLicence
    /// The company's current code was credited away.
    case licenceRevoked
    /// The company's current code has lapsed.
    case licenceExpired
    /// Not the company's current activation key.
    case activationKeyWrong
    /// Another office's administrator key is bound to the company. Moving it is a separate, deliberate step.
    case alreadyActivatedElsewhere
    /// The request does not fit the company or the contract: the words say why, for support.
    case settingsRefused(String)

    /// The contract's code.
    public var code: String {
        switch self {
        case .licenceInvalid: "licenceInvalid"
        case .notDesktopLicence: "notDesktopLicence"
        case .licenceRevoked: "licenceRevoked"
        case .licenceExpired: "licenceExpired"
        case .activationKeyWrong: "activationKeyWrong"
        case .alreadyActivatedElsewhere: "alreadyActivatedElsewhere"
        case .settingsRefused: "settingsRefused"
        }
    }
}

/// What an activation did.
public struct OfficeActivationResult: Equatable {
    public let customer: Customer
    /// False when the same office asked again with the same request: nothing was recorded, and the profile already
    /// published is the answer.
    public let changed: Bool
}

extension SalesBook {
    /// The company a licence code activates an office for, if the code may: one this ledger issued to a company with an
    /// Avenkin Office, whose current code has neither been credited away nor lapsed. An older code of the same company
    /// names it too; the profile always carries the current one.
    public func officeCustomer(forCode code: String, now: Date) throws -> Customer {
        let digest = IssuanceWire.digest(Data(code.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        guard let issued = ledger.issuances.last(where: { $0.licenseDigest == digest }) else { throw OfficeActivationRefusal.licenceInvalid }
        guard let customerId = ledger.orders.first(where: { $0.id == issued.orderId })?.customerId,
              let customer = ledger.customers[customerId], customer.hasOffice else { throw OfficeActivationRefusal.notDesktopLicence }
        guard let current = ledger.currentIssuance(for: customerId),
              let order = ledger.orders.first(where: { $0.id == current.orderId }) else { throw OfficeActivationRefusal.licenceInvalid }
        switch ledger.state(of: order, now: now) {
        case .credited: throw OfficeActivationRefusal.licenceRevoked
        case .lapsed: throw OfficeActivationRefusal.licenceExpired
        default: if now >= current.expires { throw OfficeActivationRefusal.licenceExpired }
        }
        return customer
    }

    /// Binds the requesting office to the company `code` names, in the contract's order. The same office asking again
    /// keeps its binding (with the settings of its latest request); another office is refused. `activationFile` is the
    /// name of the typed key's activation file. `preset` and `grant` are the customer's own.
    public mutating func activateOffice(code: String, activationFile: String, request: OfficeActivationRequest, preset: ProfilePreset,
                                        grant: PartnerGrant, operatorId: String, now: Date) throws -> OfficeActivationResult {
        var c = try officeCustomer(forCode: code, now: now)
        guard activationFile == c.activationFile else { throw OfficeActivationRefusal.activationKeyWrong }
        let authority = request.profileRequest.officeAuthority
        if let bound = c.office, bound.administratorPublicKey != authority.administratorPublicKey {
            throw OfficeActivationRefusal.alreadyActivatedElsewhere
        }
        guard request.format == OfficeActivationRequest.format, request.version == 1, !request.requestId.isEmpty else {
            throw OfficeActivationRefusal.settingsRefused("the request is not an office activation request this version reads")
        }
        guard request.profileRequest.profileId == c.profileId else {
            throw OfficeActivationRefusal.settingsRefused("the request names another profile than this licence's")
        }
        guard authority.organizationID == c.organizationID else {
            throw OfficeActivationRefusal.settingsRefused("officeAuthority names another organisation than this licence's")
        }
        let settings = request.profileRequest.settings ?? [:]
        for (key, setting) in settings.sorted(by: { $0.key < $1.key }) {
            do { try ProfileContract.checkSetting(key, setting) }
            catch let invalid as ProfileContract.Invalid { throw OfficeActivationRefusal.settingsRefused(invalid.message) }
        }
        // The same office asking again keeps the sealing key it registered.
        let binding = OfficeBinding(administratorPublicKey: authority.administratorPublicKey, transportPolicy: authority.transportPolicy,
                                    settings: settings, requestId: request.requestId, sealingPublicKey: c.office?.sealingPublicKey)
        guard binding != c.office else { return OfficeActivationResult(customer: c, changed: false) }
        guard preset.id == c.presetId, preset.version == c.presetVersion, try preset.digest() == c.presetDigest else {
            throw PresetRefusal.presetChanged
        }
        c.office = binding
        // The whole profile it makes must pass the contract, so a binding is never kept that no profile could carry.
        do {
            var input = try preset.input(profileId: c.profileId, organizationName: c.licensee, selection: c.selection, grant: grant,
                                         licenceCode: nil, adminPasscode: c.adminPasscode != nil)
            Self.bind(c, into: &input)
            try ProfileContract.check(input, adminPasscode: c.adminPasscode != nil, now: .distantPast)
        } catch let invalid as ProfileContract.Invalid {
            throw OfficeActivationRefusal.settingsRefused(invalid.message)
        } catch PresetRefusal.invalidPreset(let message) {
            throw OfficeActivationRefusal.settingsRefused(message)
        }
        guard !operatorId.isEmpty else { throw SalesError.invalidOrder }
        try ledger.append(.customerChange(CustomerChange(customer: c, at: now, operatorId: operatorId, kind: .officeActivated)))
        return OfficeActivationResult(customer: c, changed: true)
    }

    /// The office's part of a profile: its authority, naming the company's own organisation (the one its desktop licence
    /// carries, which phones match), and its settings where the preset and the partner left them open.
    static func bind(_ c: Customer, into input: inout ProfileContract.Input) {
        guard let office = c.office else { return }
        input.officeAuthority = .init(organizationID: c.organizationID, administratorPublicKey: office.administratorPublicKey,
                                      transportPolicy: office.transportPolicy)
        guard !office.settings.isEmpty else { return }
        input.settings = (input.settings ?? [:]).merging(office.settings) { vendor, _ in vendor }
    }
}
