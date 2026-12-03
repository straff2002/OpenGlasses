import Foundation

/// Plan CT P1 — an organisation's configuration profile: what this device may do, signed by the
/// vendor's profile key and verified by `ProfileVerification`.
///
/// A profile sets values and bounds; it never carries code, prompts or readable secrets (a company
/// credential travels sealed, in `credentials`, and only the activation file's secret opens it). Its settings are
/// decoded **lossily** — a profile is written against one app version and scanned on another, so
/// an unknown key or a malformed value is the normal case, and `ProfileApplier` names every one it
/// drops instead of failing the whole profile.
struct ConfigProfile: Codable, Equatable, Sendable {
    /// The one value `format` may hold; anything else is not a profile.
    ///
    /// **Signed identifier, not a product name** — it is inside every issued profile's signed
    /// payload and selects the signing domain. **Never change this value** (including in a
    /// rename): every issued profile would be refused as malformed. Pinned by
    /// `StorageIdentifierGuardTests`.
    static let formatId = "openglasses.org-profile"
    /// The newest schema this build understands. A newer profile is refused with a reason rather
    /// than applied with semantics this build does not know.
    static let supportedSchemaVersion = 2
    /// The bounds the app holds `leaseDays` to, whatever the profile says — so a typo is neither a
    /// one-day lease nor no expiry at all.
    static let leaseDaysRange = 7...365
    /// Bounds for the two erasure windows (`eraseAfterLapseDays`, `undeliveredEraseDays`).
    static let erasureDaysRange = 1...365
    /// How long a revoked phone retries delivering the firm's records before erasing them anyway.
    static let defaultUndeliveredEraseDays = 30

    let format: String
    let schemaVersion: Int
    /// Which embedded public key signed this profile (`ProfileVerification.productionKeys`).
    let keyId: String
    /// Stable across re-mints of the same link, so a revocation can name the profile it ends.
    let profileId: String
    /// Shown on the managed row and as the reason on every locked control.
    let organizationName: String
    let issued: Date
    /// The organisation's own term for this profile. Nil means none beyond the lease.
    var policyExpiry: Date?
    /// How long the phone stays the firm's without hearing from the profile's URL. Held to
    /// `leaseDaysRange` by the applier.
    var leaseDays: Int
    /// Opt-in: erase the firm's content this many days after a lease lapses unheard. Absent means
    /// a lapse only ever locks.
    var eraseAfterLapseDays: Int?
    /// How long a revoked phone keeps retrying to deliver session logs and unsent reports before
    /// erasing them anyway. Absent means `defaultUndeliveredEraseDays`.
    var undeliveredEraseDays: Int?
    /// The Field Assist licence code the profile's entitlement rides on. It is signed by the
    /// licence key, separately, and its own `expires` is the entitlement clock — the profile never
    /// restates it.
    var licenceCode: String?
    /// The vault pack enrolment installs, and where the organisation's own manuals come from.
    var vaultPack: VaultPackReference?
    /// Skill packs the profile refers to by id; a profile never embeds one.
    var skillPacks: [String]?
    /// Enrolments on this link that have been revoked — the leaver case on a shared crew link.
    var revokedEnrolmentIds: [String]?
    /// The AI provider and model the organisation uses (Plan CT 3a). Which provider is not a
    /// secret; the key for it is, so the key never travels here — it is entered on the phone.
    var aiModel: AIModel?
    /// Plan CT 3b — a named single-purpose presentation. `"fieldAssist"` is the one this build
    /// knows; anything else is a named drop and the app keeps its normal presentation.
    var edition: String?
    /// Plan CT 3b — a verifier for the organisation's administrator passcode, never the passcode.
    var adminPasscode: PasscodeVerifier?
    /// Plan CT 3b — hex SHA-256 of the admin card's secret (`AdminSecrets.cardDigest`).
    var adminCard: String?
    /// Plan HA C2 — which settings categories the edition opens or locks beyond its default, and
    /// which tools it closes. Only with an edition; resolved by `ManagedLockdown.resolve`.
    var lockdown: LockdownSpec?
    /// Schema 2 only. The vendor authorises an organisation administrator to bind office
    /// peers; this carries no office private key, job-signing key or route URL.
    var officeAuthority: OfficeAuthority?
    /// Company credentials sealed under the company secret (`OrgCredentialSeal`), by name: today
    /// `workiz`. Never readable from the profile; `OrgCredentialSync` opens them on the phone.
    var credentials: SealedCredentials?
    /// Plan LR — where the company's own vaults and manuals are listed (`CompanyVaultCatalog`). A
    /// pointer, never content; absent on every profile without company vaults, which then applies
    /// exactly as before.
    var companyVaults: CompanyVaultsReference?
    /// Plan ND — rises with every re-sign of this `profileId`, whoever made the change. The phone keeps
    /// the highest it has applied and refuses a lower one (`ProfileGenerationGate`), so a stale or
    /// replayed copy can neither renew the lease nor undo a newer policy. Absent on profiles from
    /// before ND, which apply as they always did until the phone has seen one with a generation.
    var profileGeneration: Int?
    /// Plan ND — the assistants a person may choose when `aiModel` names none (`chatgpt`, `local`,
    /// `appleOnDevice`). Absent means the full provider list, as before ND. Decoded without failing.
    var aiChoices: AIChoices?
    /// Plan NS — up to five suppliers whose stock sheet this phone reads. Names only: each one's
    /// sheet link is sealed in `credentials` under its slot. Decoded without failing; an entry the
    /// shared rules (`SupplierContract.entryProblem`) refuse is dropped by `SupplierStockSetup`.
    /// Mirrors `ProfileContract.Document.suppliers` in Tools/LicenceIssuance.
    var suppliers: Suppliers?
    /// The settings, keyed by the raw `SettingKey` name. Raw on purpose: see `RawSetting`.
    var settings: [String: RawSetting]

    struct OfficeAuthority: Codable, Equatable, Sendable {
        let organizationID: String
        let administratorPublicKey: String
        /// `privateLan` or `automatic`; a routing policy, never an endpoint.
        let transportPolicy: String
    }

    /// `{provider, model, baseURL?, name?}`, decoded without failing: a malformed entry reads as
    /// empty fields, which `OrgAIModel.resolve` reports as a named drop rather than refusing the
    /// profile. Not a `SettingKey` — it becomes a `ModelConfig`, and saved model configs are secrets.
    struct AIModel: Codable, Equatable, Sendable {
        /// An `LLMProvider` raw value.
        var provider: String?
        var model: String?
        /// Only for `custom` and `openrouter`, and only HTTPS.
        var baseURL: String?
        /// The label the phone's model list shows. Absent means the organisation's name.
        var name: String?

        init(provider: String?, model: String?, baseURL: String? = nil, name: String? = nil) {
            self.provider = provider
            self.model = model
            self.baseURL = baseURL
            self.name = name
        }

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            provider = try? container?.decodeIfPresent(String.self, forKey: .provider)
            model = try? container?.decodeIfPresent(String.self, forKey: .model)
            baseURL = try? container?.decodeIfPresent(String.self, forKey: .baseURL)
            name = try? container?.decodeIfPresent(String.self, forKey: .name)
        }
    }

    /// PBKDF2-HMAC-SHA256 of the passcode: `{salt, iterations, hash}`, salt and hash in base64.
    /// Decoded without failing, like `AIModel`: a malformed entry is a named drop.
    struct PasscodeVerifier: Codable, Equatable, Sendable {
        var salt: String?
        var iterations: Int?
        var hash: String?

        init(salt: String?, iterations: Int?, hash: String?) {
            self.salt = salt
            self.iterations = iterations
            self.hash = hash
        }

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            salt = try? container?.decodeIfPresent(String.self, forKey: .salt)
            iterations = try? container?.decodeIfPresent(Int.self, forKey: .iterations)
            hash = try? container?.decodeIfPresent(String.self, forKey: .hash)
        }
    }

    /// `{open?, lock?, closedTools?}` — settings category ids (`SettingsCategoryID` raw values) and
    /// tool names. Decoded without failing, like `AIModel`: a malformed entry is a named drop.
    struct LockdownSpec: Codable, Equatable, Sendable {
        var open: [String]?
        var lock: [String]?
        var closedTools: [String]?

        init(open: [String]? = nil, lock: [String]? = nil, closedTools: [String]? = nil) {
            self.open = open
            self.lock = lock
            self.closedTools = closedTools
        }

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            open = try? container?.decodeIfPresent([String].self, forKey: .open)
            lock = try? container?.decodeIfPresent([String].self, forKey: .lock)
            closedTools = try? container?.decodeIfPresent([String].self, forKey: .closedTools)
        }
    }

    /// `{name: base64 box}`, decoded without failing: anything but a string-to-string object reads
    /// as no credentials, so a malformed entry never refuses the profile.
    struct SealedCredentials: Codable, Equatable, Sendable {
        var boxes: [String: String]

        init(_ boxes: [String: String]) { self.boxes = boxes }

        init(from decoder: Decoder) throws {
            boxes = (try? decoder.singleValueContainer().decode([String: String].self)) ?? [:]
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(boxes)
        }
    }

    /// `{catalog, generation, minAppBuild?}`, decoded without failing like `AIModel`: a malformed
    /// entry reads as empty fields, which the company vault pass names rather than refusing the
    /// profile. Mirrors `ProfileContract.CompanyVaults` in Tools/LicenceIssuance.
    struct CompanyVaultsReference: Codable, Equatable, Sendable {
        /// The catalog's HTTPS address.
        var catalog: String?
        /// Rises with every change the partner makes. The catalog is fetched only when this is
        /// above the generation the phone has applied.
        var generation: Int?
        /// The oldest build that can read the catalog.
        var minAppBuild: Int?

        init(catalog: String?, generation: Int?, minAppBuild: Int? = nil) {
            self.catalog = catalog
            self.generation = generation
            self.minAppBuild = minAppBuild
        }

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            catalog = try? container?.decodeIfPresent(String.self, forKey: .catalog)
            generation = try? container?.decodeIfPresent(Int.self, forKey: .generation)
            minAppBuild = try? container?.decodeIfPresent(Int.self, forKey: .minAppBuild)
        }

        /// The catalog address when it is HTTPS, has a host, and carries no credentials or fragment.
        var catalogURL: URL? {
            guard let catalog, let url = URL(string: catalog), url.scheme?.lowercased() == "https",
                  let host = url.host, !host.isEmpty, url.user == nil, url.password == nil, url.fragment == nil else {
                return nil
            }
            return url
        }
    }

    /// A list of `LLMProvider` raw values, decoded without failing: anything but a string list reads
    /// as empty, which offers nothing a person could be stuck on — the full list is shown instead.
    struct AIChoices: Codable, Equatable, Sendable {
        var providers: [String]

        init(_ providers: [String]) { self.providers = providers }

        init(from decoder: Decoder) throws {
            providers = (try? decoder.singleValueContainer().decode([String].self)) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(providers)
        }
    }

    /// `[{id, name, supplies?, slot, access, branches?, defaultBranch?, tab?, columns?}]`, decoded without
    /// failing: anything but a list reads as none, and an entry that is not one reads as nil (a named
    /// drop), so a malformed supplier never refuses the profile.
    struct Suppliers: Codable, Equatable, Sendable {
        var entries: [SupplierContract.Entry?]

        init(_ entries: [SupplierContract.Entry]) { self.entries = entries }

        init(from decoder: Decoder) throws {
            struct Lossy: Decodable {
                let entry: SupplierContract.Entry?
                init(from decoder: Decoder) throws { entry = try? SupplierContract.Entry(from: decoder) }
            }
            entries = ((try? decoder.singleValueContainer().decode([Lossy].self)) ?? []).map(\.entry)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(entries.compactMap { $0 })
        }
    }

    struct VaultPackReference: Codable, Equatable, Sendable {
        let packId: String
        /// An organisation-hosted location for its own documents. A pointer, never bytes.
        var documentsSource: String?
    }

    init(keyId: String, profileId: String, organizationName: String, issued: Date,
         policyExpiry: Date? = nil, leaseDays: Int, eraseAfterLapseDays: Int? = nil,
         undeliveredEraseDays: Int? = nil, licenceCode: String? = nil,
         vaultPack: VaultPackReference? = nil, skillPacks: [String]? = nil,
         revokedEnrolmentIds: [String]? = nil, aiModel: AIModel? = nil,
         edition: String? = nil, adminPasscode: PasscodeVerifier? = nil, adminCard: String? = nil,
         lockdown: LockdownSpec? = nil,
         officeAuthority: OfficeAuthority? = nil,
         credentials: SealedCredentials? = nil,
         companyVaults: CompanyVaultsReference? = nil,
         profileGeneration: Int? = nil,
         aiChoices: AIChoices? = nil,
         suppliers: Suppliers? = nil,
         settings: [String: RawSetting] = [:],
         format: String = ConfigProfile.formatId,
         schemaVersion: Int = 1) {
        self.format = format
        self.schemaVersion = schemaVersion
        self.keyId = keyId
        self.profileId = profileId
        self.organizationName = organizationName
        self.issued = issued
        self.policyExpiry = policyExpiry
        self.leaseDays = leaseDays
        self.eraseAfterLapseDays = eraseAfterLapseDays
        self.undeliveredEraseDays = undeliveredEraseDays
        self.licenceCode = licenceCode
        self.vaultPack = vaultPack
        self.skillPacks = skillPacks
        self.revokedEnrolmentIds = revokedEnrolmentIds
        self.aiModel = aiModel
        self.edition = edition
        self.adminPasscode = adminPasscode
        self.adminCard = adminCard
        self.lockdown = lockdown
        self.officeAuthority = officeAuthority
        self.credentials = credentials
        self.companyVaults = companyVaults
        self.profileGeneration = profileGeneration
        self.aiChoices = aiChoices
        self.suppliers = suppliers
        self.settings = settings
    }
}

/// One entry of a profile's `settings`, decoded without failing.
///
/// A value this build cannot read — a number where a flag belongs, a nested object — decodes to a
/// nil `value` rather than throwing, so one bad entry is one named drop in the applier's report,
/// not a refused profile.
struct RawSetting: Codable, Equatable, Sendable {
    let value: ProfileValue?
    /// `"default"` or `"ceiling"`; anything else is reported by the applier.
    let disposition: String?

    init(value: ProfileValue?, disposition: String?) {
        self.value = value
        self.disposition = disposition
    }

    init(_ value: ProfileValue, _ disposition: ProfileDisposition) {
        self.init(value: value, disposition: disposition.rawValue)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try? container.decodeIfPresent(ProfileValue.self, forKey: .value)
        disposition = try? container.decodeIfPresent(String.self, forKey: .disposition)
    }
}

/// Whether the organisation sets a starting value or a bound nothing downstream may widen.
enum ProfileDisposition: String, Codable, Sendable {
    /// A starting value the person may change afterwards.
    case `default`
    /// A bound that no user, login, entitlement or later feature may widen.
    case ceiling
}

/// The value types a profile setting can hold. Deliberately few: flags, strings and string lists.
enum ProfileValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case string(String)
    case strings([String])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            self = .bool(flag)
        } else if let text = try? container.decode(String.self) {
            self = .string(text)
        } else if let list = try? container.decode([String].self) {
            self = .strings(list)
        } else {
            throw DecodingError.typeMismatch(
                ProfileValue.self,
                .init(codingPath: decoder.codingPath, debugDescription: "not a flag, string or string list"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let flag): try container.encode(flag)
        case .string(let text): try container.encode(text)
        case .strings(let list): try container.encode(list)
        }
    }
}

/// A whole-link revocation, hosted at the profile's URL in place of the profile. Signed with the
/// profile key under its own domain, so neither document can be replayed as the other.
struct ProfileRevocation: Codable, Equatable, Sendable {
    /// **Signed identifier, not a product name.** **Never change this value** (including in a
    /// rename): every issued revocation would be refused, so a revoked profile would be honoured
    /// again. Pinned by `StorageIdentifierGuardTests`.
    static let formatId = "openglasses.org-revocation"

    let format: String
    let keyId: String
    /// The profile this revocation ends. A revocation for another profile changes nothing here.
    let profileId: String
    let issued: Date

    init(keyId: String, profileId: String, issued: Date, format: String = ProfileRevocation.formatId) {
        self.format = format
        self.keyId = keyId
        self.profileId = profileId
        self.issued = issued
    }
}

/// How a profile reached this device. Recorded with every applied profile, because the source
/// decides removal and the wording of the managed row.
enum ProfileSource: String, Codable, CaseIterable, Sendable {
    /// `openglasses://enrol?url=…` — emailed or messaged.
    case link
    /// A QR code scanned with the phone camera.
    case scan
    /// A licence key whose signed `profile` claim named the profile (Plan CT 3a). Removal clears the
    /// licence it enrolled with: the key was the organisation's, whoever typed it.
    case licence
    /// Vendor-signed licence and profile delivered inline from an approved Avenkin office.
    case office
    /// Managed App Configuration written by an MDM, read by `ManagedConfigIngress` (Plan ND P3;
    /// Plan CT built removal and precedence for it).
    case managedConfig

    /// The key a Managed App Configuration dictionary (`com.apple.configuration.managed`) carries
    /// the signed profile under — the document itself, or the HTTPS URL it is hosted at. Never raw
    /// settings: one trust path, one verification.
    static let managedConfigProfileKey = "orgProfile"

    /// A profile an MDM delivered is not removable on the phone — the MDM would reapply it — so
    /// the managed row names who manages the device instead of offering a button that cannot work.
    var isLocallyRemovable: Bool { self != .managedConfig }
}

/// What an ingress adapter hands over: the signed document, or the HTTPS URL it is hosted at.
enum ProfileDelivery: Equatable, Sendable {
    case inline(String)
    case pointer(URL)
}

/// The seam every way a profile arrives plugs into — the link, the scanner and the MDM reader
/// (`ManagedConfigIngress`, Plan ND P3). An adapter yields deliveries and its source and nothing
/// else: verification and apply live in one place, so a new ingress adds no trust path of its own.
@MainActor
protocol ProfileIngress {
    var source: ProfileSource { get }
    func deliveries() -> AsyncStream<ProfileDelivery>
}
