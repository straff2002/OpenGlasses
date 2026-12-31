import Foundation
import CryptoKit

/// Plan CT P1 — the settings an organisation profile may touch. An explicit allow-list, never a
/// passthrough onto `UserDefaults`: a scanned code must not become a write primitive for every
/// value the app stores, and a secret must be structurally impossible to put in a photograph (the
/// disjointness with `Config`'s secret inventories is asserted by a test).
///
/// Each raw value is the `UserDefaults` key the setting already lives at. **Each case declares the
/// one way it may move** (`kind`), so a profile that tries to move a key the other way — pin the
/// privacy filter off, turn a refusal back into an allowance — is a named drop, not a write. That
/// is the pin-on-only rule this plan applies to the assistive surface, generalised.
///
/// The first cut is the seven organisation stand-ins Plans FO and FS shipped in CT's name, a few
/// capability ceilings, and the Field Assist selection. Adding a key is one case and its `kind`.
enum SettingKey: String, CaseIterable, Codable, Sendable {
    // Organisation identity — written only by a profile.
    case organizationFieldServiceRoute
    case workizEnabled
    case workizReportFieldName
    case workizClientNotes
    case organizationDisplayName
    case organizationJobSigningKey
    case organizationJobReportChannel
    case organizationReportRecipients
    /// Transcripts in reports to the office: `always` or `never` (Plan HD).
    case organizationReportTranscriptInternal
    case capturedManualsPolicy
    /// The organisation's accent, locked: every screen takes it and the picker is read-only.
    /// To offer a colour the technician may change, the profile sets `accentColorName` instead.
    case organizationAccentColor
    /// The technician's name as their team sees it (Plan FP P3), on a phone the organisation
    /// enrols per person. Set and locked by the profile; the technician sets it otherwise.
    case technicianFullName
    case technicianID
    case technicianDisplayName
    /// When tool definitions go on demand (Plan IU): `automatic`, `always` or `never`. Set and
    /// locked by the profile — the Settings row is then not the technician's to change.
    case organizationToolDefinitionsMode
    /// The model Field Assist searches manuals with (Plan KQ P2b): `standard`, `smarter` or
    /// `searchTrained`. Set and locked by the profile; the technician chooses otherwise. Pinned to
    /// `searchTrained`, the phone still downloads the model once and searches with Smarter until then.
    case organizationManualSearchModel
    /// The experts the organisation's technicians can call (Plan KM P0): a JSON array of
    /// `EscalationContact`, carried as one string. Set by the profile and, with a profile, by nothing
    /// else; with no profile the device owner sets the same key on the phone.
    case organizationExperts
    /// Whether a handover to an expert carries the job's conversation (Plan KM P1, decision 3):
    /// `include`, `ask` or `never`. Absent: on for the organisation's experts, off for the
    /// technician's own additions.
    case expertHandoverTranscript
    /// Whether a handover to one of the organisation's own staff experts carries the site's
    /// address (Plan KM P1, decision 2). Never the customer's name or contact, never to a
    /// contracted expert or a personal addition. Absent or false: the town only.
    case expertHandoverIncludesAddress
    /// How many days after Done the expert's app keeps a handover (Plan KM P1, §7): `1`–`30`,
    /// written as digits. Absent: 30. A profile may shorten it, never lengthen it past 30.
    case expertHandoverRetentionDays
    /// Whether the customer's report shows an expert's time and credit (Plan KM P4, decision 8):
    /// the minutes and billable minutes on the work order, and the expert's name and kind on their
    /// coaching steps. Never a rate. Absent or false: off — the steps print as work done, unnamed.
    /// With no profile the device owner sets the same key in Field Assist › Experts.
    case customerReportShowsExpertTime
    /// Whether a company whose vaults come from the portal reviews its team learnings there (Plan NG
    /// decision 9): absent or true, a learning filed on this phone goes to the company's
    /// administrator in the portal; false, it takes the reviewer-device route. Written only by a
    /// profile; the administrator may set it in the portal.
    case organizationTeamLearningsInPortal
    /// Whether a person on a company phone may add a supplier's stock list from the supplier's
    /// in-store code (Plan NS P5, decision 12): absent or true, they may; false, the Scan row is
    /// hidden, the code's link is refused and suppliers already added on the phone are not read.
    /// Written only by a profile; the administrator may set it in the portal.
    case organizationAllowsSupplierCards
    /// Whether a person on a company phone may add a tour somebody sends them (Plan OG decision 10):
    /// absent or true, they may; false, a tour file is refused and says so. Sending is not covered.
    /// Written only by a profile; the administrator may set it in the portal.
    case organizationAllowsReceivedTours
    /// Whether a company phone may use the on-device NeuTTS voice (Plan PO): only when true. Its
    /// licence is free below a revenue limit, so a company chooses it knowingly. Written only by a
    /// profile; the administrator may set it in the portal.
    case organizationAllowsNeuTTS

    // Organisation policy — tighten only.
    case organizationAllowsUnsignedVaults
    case organizationRequiresSignedJobFiles
    case organizationRequiresCustomerSignOff
    /// Only the office addresses the organisation set up may receive a transcript (Plan HD).
    case organizationForbidsCustomerTranscript
    /// "Record this job" is not offered on this organisation's phones (Plan HE).
    case organizationForbidsJobRecording
    /// The technician's own van stock (Plan IH) is off: no `van_stock`, no Van Stock screen.
    case organizationForbidsVanStock
    /// Where stock is kept (Plan MK §2): `van`, `truck`, `store`, `warehouse` or `stock`. Set and
    /// locked by the profile, like the accent: the Stock screen's place picker is then read-only,
    /// and removing the profile gives the list its own choice back.
    case organizationStockPlace
    /// The stock list is a clinic's (Plan MY §9): it speaks of doses given and wasted, by lot.
    /// Set and locked by the profile; removing the profile gives the list its own choice back.
    case organizationStockClinical
    /// The connection to the business's own stock system (Plan MM P2): a profile may switch it
    /// on or off, and the Settings section then follows it. Never the key: a key is pasted on the
    /// phone, behind the administrator's passcode on a managed phone.
    case stockSystemEnabled
    /// Which stock system: a connector id this build offers (`StockSystemAdapterRegistry`).
    case stockSystemConnector
    /// Whether parts used go back to the stock system once a person confirms them.
    case stockSystemSendBack
    /// The adjustment reason for parts used and not sold: `internal_use`, `waste` or `damage`.
    case stockSystemAdjustmentReason
    /// Add-ons (Plan GF) are off on this organisation's phones: none installs and none runs.
    case organizationForbidsAddOns
    /// Only signed add-ons — the vendor's or the organisation's — install and run: no add-on from
    /// a link, a file or the assistant that nobody signed.
    case organizationForbidsCommunityAddOns
    /// Only add-ons the organisation signed itself install and run: nothing from the vendor's
    /// public catalogue either.
    case organizationAllowsOnlyOrganisationAddOns
    /// The assistant may not build add-ons on this organisation's phones ("build yourself a skill
    /// for that"). Add-ons it already built follow `organizationForbidsCommunityAddOns`.
    case organizationForbidsSelfBuiltAddOns
    /// A recorded job's faces must be blurred before it goes to the office. Until the app can
    /// blur a recording, this means no job is recorded at all — never one sent unblurred.
    case organizationRequiresBlurBeforeOfficeSync
    /// A recorded job is never sent over mobile data, whatever the technician would allow.
    case organizationForbidsRecordingSyncOnCellular
    /// A table read from a picture of a manual gives no value until it has been checked against
    /// its page (Plan JN P3). Checking is optional otherwise.
    case organizationRequiresTableChecks
    /// Procedures run without the assistant on this organisation's phones (Plan MN §4, decision
    /// 5): the step screen, the rules and the on-device voice, never a model choosing a route. An
    /// organisation may switch it on, never off — a procedure's own `runs` and a phone with no model
    /// still run that way whatever this says.
    case organizationRunsProceduresWithoutAssistant

    // Capability ceilings — tighten only.
    case privacyFilterEnabled
    case remoteInvokeObserveEnabled
    case remoteInvokeOutputEnabled
    case remoteInvokeCaptureEnabled
    case mcpServerEnabled
    case agentModeEnabled
    /// The spoken interpreter: a bystander's voice goes to the cloud. An organisation may switch it
    /// off on its phones, never on.
    case interpreterEnabled
    /// Instant Replay: a rolling minute of other people on the phone. An organisation may switch
    /// it off on its phones, never on.
    case instantReplayEnabled
    /// The "Connecting to Avenkin AI" line at voice startup (Plan HP P2 item 10): an organisation
    /// may make sure it is always said, never silence it — it is the disclosure that the person is
    /// talking to an AI.
    case aiConnectionCueEnabled
    /// This phone may approve team learnings (Plan FP P2). An organisation may pin it off — a field
    /// phone that never approves — and never on from here: naming the reviewer in a signed profile
    /// is an open decision (FP open question 1).
    case teamLearningReviewerDevice
    /// Dictation through a cloud recogniser the wearer chose (Plan JM P2): an organisation may pin
    /// it off, so a company that has not approved the vendor holds dictation to the phone, and
    /// never on — sending the wearer's voice to a vendor is the wearer's choice.
    case cloudDictationEnabled
    /// "Text customers from cards" (Plan KT decision 8): an organisation may pin it off, so a
    /// My Day card never offers to text a customer from the technician's own Messages, and never
    /// on — it is the technician's phone and number.
    case preparedCardCustomerTexts
    /// Notes of finished conversations (Plan LQ §9): an organisation may pin them off, so no note
    /// is written about anyone's conversations on its phones, and never on: writing notes about a
    /// person's conversations is the person's choice, not the employer's.
    case conversationDigestsEnabled
    /// Private conversations (Plan LU decision 6): an organisation may pin them off, so the phrase
    /// and the buttons start none on its phones, and never on — whether a wearer may keep a
    /// conversation out of the record is theirs to choose. Jobs refuse them whatever this says.
    case privateConversationsAllowed
    /// Bringing memory from another assistant (Plan NZ decision 4): an organisation may pin it
    /// off, so no pasted list or export is read into memory on its phones, and never on: what the
    /// wearer brings from their own old assistant is theirs to choose. Medical Compliance mode
    /// refuses it whatever this says.
    case memoryImportAllowed
    /// Medical Compliance mode (Plan CT, built by Plan NJ §7): an organisation may pin it on, so a
    /// clinic's phone is always in it, and never off.
    case hipaaMode
    /// Medical Compliance's Local Only (Plan NJ §7): every AI request on the phone, and nothing
    /// captured leaves except to the clinic's own record system. Pinned on, never off.
    case hipaaLocalOnly
    /// How many days Medical Compliance keeps transcripts and recordings before it deletes them
    /// (Plan NJ §7): the organisation's figure is the longest a phone may keep them. A phone set
    /// shorter keeps its own; "never" is held to the figure. Written as digits, 1–3650.
    case hipaaRetentionDays

    // Starting values the person may change.
    case fieldAssistEnabled
    case fieldAssistDefaultVaultId
    case fieldAssistDefaultMode
    /// Pilot reporting is a starting preference, never a ceiling or a locked value.
    case pilotReportsEnabled
    case pilotReportRecipients
    case supportReportEmail
    /// The accent colour the phone starts with; the technician may pick another afterwards.
    case accentColorName
    /// The units refrigeration answers start in (Plan IS P1), written `pressure,temperature,mass`
    /// (`"kPa,C,kg"`). Without one the phone follows its App Store region; the technician may
    /// change it either way.
    case refrigerationUnits
    /// The trades Field Assist starts with (`refrigeration_hvac`, `electrical`), each bringing its
    /// tiles to the grid. Its own key: the technician's choice (`fieldAssistTrades`) outranks it
    /// rather than overwriting it, and without either the default vault's manifest decides.
    case fieldAssistDefaultTrades

    enum ValueType: Equatable, Sendable {
        case bool
        case string
        case strings
    }

    enum Kind: Equatable, Sendable {
        /// Organisation identity rather than a preference: there is no user surface to override
        /// it, and removing the profile clears it. The disposition in the profile is not consulted.
        case profileOwned(ValueType)
        /// A ceiling that may only pin the flag to this value — never away from it.
        case ceiling(pinnedTo: Bool)
        case stringCeiling(pinnedTo: String)
        /// A ceiling on how many days something is kept (Plan NJ §7): the profile's figure, 1 to
        /// `maximum` written as digits, is the longest a phone may keep it. It can only shorten.
        case daysCeiling(maximum: Int)
        /// A starting value, written once, that the person may change afterwards.
        case startingValue(ValueType)
    }

    var kind: Kind {
        switch self {
        case .organizationFieldServiceRoute: return .stringCeiling(pinnedTo: "office")
        case .workizEnabled, .workizClientNotes: return .profileOwned(.bool)
        case .workizReportFieldName: return .profileOwned(.string)
        case .stockSystemEnabled, .stockSystemSendBack: return .profileOwned(.bool)
        case .stockSystemConnector, .stockSystemAdjustmentReason: return .profileOwned(.string)
        case .organizationDisplayName, .organizationJobSigningKey, .organizationJobReportChannel,
             .organizationReportTranscriptInternal, .organizationAccentColor, .technicianDisplayName, .capturedManualsPolicy,
             .organizationToolDefinitionsMode, .organizationManualSearchModel, .technicianFullName, .technicianID, .organizationExperts,
             .expertHandoverTranscript, .expertHandoverRetentionDays, .organizationStockPlace:
            return .profileOwned(.string)
        case .expertHandoverIncludesAddress, .customerReportShowsExpertTime, .organizationStockClinical,
             .organizationTeamLearningsInPortal, .organizationAllowsSupplierCards, .organizationAllowsReceivedTours,
             .organizationAllowsNeuTTS:
            return .profileOwned(.bool)
        case .organizationReportRecipients:
            return .profileOwned(.strings)
        case .organizationAllowsUnsignedVaults:
            return .ceiling(pinnedTo: false)
        case .organizationRequiresSignedJobFiles, .organizationRequiresCustomerSignOff,
             .organizationForbidsCustomerTranscript, .organizationForbidsJobRecording,
             .organizationForbidsVanStock,
             .organizationForbidsAddOns, .organizationForbidsCommunityAddOns,
             .organizationAllowsOnlyOrganisationAddOns, .organizationForbidsSelfBuiltAddOns,
             .organizationRequiresBlurBeforeOfficeSync, .organizationForbidsRecordingSyncOnCellular,
             .organizationRequiresTableChecks, .organizationRunsProceduresWithoutAssistant,
             .privacyFilterEnabled, .aiConnectionCueEnabled, .hipaaMode, .hipaaLocalOnly:
            return .ceiling(pinnedTo: true)
        case .hipaaRetentionDays:
            return .daysCeiling(maximum: HIPAARetentionCeiling.maximumDays)
        case .remoteInvokeObserveEnabled, .remoteInvokeOutputEnabled, .remoteInvokeCaptureEnabled,
             .mcpServerEnabled, .agentModeEnabled, .teamLearningReviewerDevice,
             .cloudDictationEnabled, .interpreterEnabled, .instantReplayEnabled, .preparedCardCustomerTexts,
             .conversationDigestsEnabled, .privateConversationsAllowed, .memoryImportAllowed:
            return .ceiling(pinnedTo: false)
        case .pilotReportRecipients:
            return .startingValue(.strings)
        case .pilotReportsEnabled, .fieldAssistEnabled:
            return .startingValue(.bool)
        case .fieldAssistDefaultVaultId, .fieldAssistDefaultMode, .supportReportEmail, .accentColorName,
             .refrigerationUnits:
            return .startingValue(.string)
        case .fieldAssistDefaultTrades:
            return .startingValue(.strings)
        }
    }

    /// Why a value of the right type is still refused, or nil when it is acceptable. Type and
    /// direction are checked by the applier; this is the per-key content check.
    func contentProblem(_ value: ProfileValue, resolvableVaultIds: Set<String>) -> String? {
        switch (self, value) {
        case (.workizReportFieldName, .string(let name)):
            return name.isEmpty || name.count > 120 || name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) ? String(localized: "provide a report field name of at most 120 printable characters") : nil
        case (.organizationDisplayName, .string(let name)):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return String(localized: "the organisation name is empty") }
            if trimmed.count > 120 { return String(localized: "the organisation name is longer than 120 characters") }
            return nil
        case (.organizationJobSigningKey, .string(let key)):
            guard let data = Data(base64Encoded: key), data.count == 32,
                  (try? Curve25519.Signing.PublicKey(rawRepresentation: data)) != nil else {
                return String(localized: "not a Curve25519 public key")
            }
            return nil
        case (.organizationJobReportChannel, .string(let raw)):
            return DeliveryChannel(rawValue: raw) == nil ? String(localized: "not a delivery channel this build knows") : nil
        case (.organizationToolDefinitionsMode, .string(let raw)):
            // Deny by default: a mode this build does not know is a named drop, never a guess.
            return ToolDefinitionsMode(rawValue: raw) == nil ? String(localized: "not one of automatic, always or never") : nil
        case (.organizationManualSearchModel, .string(let raw)):
            // Deny by default, as above: an unknown model is a named drop.
            return ManualSearchModel(rawValue: raw) == nil ? String(localized: "not one of standard, smarter or searchTrained") : nil
        case (.organizationExperts, .string(let text)):
            // Deny by default: one entry this build cannot read refuses the list, never half of it.
            if case .failure(let problem) = ExpertListCodec.decode(text) { return problem.message }
            return nil
        case (.expertHandoverTranscript, .string(let raw)):
            // Deny by default: a value this build does not know is a named drop, never a guess.
            return ReportTranscriptPolicy.ExpertRule(rawValue: raw) == nil
                ? String(localized: "not one of include, ask or never") : nil
        case (.expertHandoverRetentionDays, .string(let raw)):
            return ExpertHandoverRetention.days(raw) == nil ? String(localized: "not a whole number of days from 1 to 30") : nil
        case (.organizationStockPlace, .string(let raw)):
            // Deny by default (Plan MK §2): a kind this build does not know, from a newer build's
            // profile, is a named drop, never a guess at the nearest place.
            return StockPlace.Kind(strict: raw) == nil
                ? String(localized: "not one of van, truck, store, warehouse or stock") : nil
        case (.stockSystemConnector, .string(let raw)):
            // Deny by default: a system this build does not offer is a named drop.
            return StockSystemAdapterRegistry.registration(for: raw) == nil
                ? String(localized: "not a stock system this version offers (\(StockSystemAdapterRegistry.connectorIDs.joined(separator: ", ")))") : nil
        case (.stockSystemAdjustmentReason, .string(let raw)):
            return StockAdjustmentReason(rawValue: raw) == nil
                ? String(localized: "not one of internal_use, waste or damage") : nil
        case (.capturedManualsPolicy, .string(let raw)):
            return ["off", "jobOnly", "reviewToPool"].contains(raw) ? nil : String(localized: "not a photographed-manual policy")
        case (.organizationReportTranscriptInternal, .string(let raw)):
            // Deny by default: a value this build does not know is a named drop, never a guess.
            return ReportTranscriptPolicy.InternalRule(rawValue: raw) == nil
                ? String(localized: "not one of always or never") : nil
        case (.organizationReportRecipients, .strings(let recipients)):
            if recipients.isEmpty { return String(localized: "no recipients") }
            if recipients.count > 20 { return String(localized: "more than 20 recipients") }
            let bad = recipients.contains { recipient in
                recipient.isEmpty || recipient.count > 254
                    || recipient.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
            }
            return bad ? String(localized: "a recipient is empty, too long, or contains whitespace") : nil
        case (.pilotReportRecipients, .strings(let addresses)):
            return PilotReportRecipients.validated(addresses) == nil ? String(localized: "provide one to three email addresses") : nil
        case (.technicianID, .string(let value)):
            return value == TechnicianID.clean(value) && !value.isEmpty ? nil : String(localized: "provide a printable technician ID of at most 40 characters")
        case (.technicianDisplayName, .string(let name)), (.technicianFullName, .string(let name)):
            // The contract's author rule: plain text, 1–120 characters once trimmed.
            if name.unicodeScalars.contains(where: LearningCandidateText.isRefused) {
                return String(localized: "the name contains a control character")
            }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return String(localized: "the name is empty") }
            if LearningCandidateText.length(trimmed) > TechnicianName.limit {
                return String(localized: "the name is longer than \(TechnicianName.limit) characters")
            }
            return nil
        case (.fieldAssistDefaultVaultId, .string(let id)):
            return resolvableVaultIds.contains(id) ? nil : String(localized: "no vault with that id is installed")
        case (.fieldAssistDefaultMode, .string(let raw)):
            return FieldSession.Mode(rawValue: raw) == nil ? String(localized: "not a Field Assist mode") : nil
        case (.supportReportEmail, .string(let address)):
            return SupportReportRecipient.isPlausible(address.trimmingCharacters(in: .whitespacesAndNewlines))
                ? nil : String(localized: "not an email address")
        case (.organizationAccentColor, .string(let colour)), (.accentColorName, .string(let colour)):
            // A profile names a colour, never one of this build's presets: preset ids are an
            // app detail that may change, and a hex code means the same thing on every build.
            return AppAccent.hexValue(colour) == nil ? String(localized: "not a colour written as #RRGGBB") : nil
        case (.refrigerationUnits, .string(let raw)):
            // Deny by default: units this build cannot read are a named drop, never a guess.
            return RefrigerationUnits(encoded: raw) == nil
                ? String(localized: "not units written as pressure,temperature,mass (for example kPa,C,kg)") : nil
        case (.fieldAssistDefaultTrades, .strings(let trades)):
            // An empty list is a choice: no trade tiles. A list this build reads none of is a
            // named drop; a list naming some trades it knows keeps them and ignores the rest, so a
            // profile written for a newer build still gives this one what it understands.
            if trades.count > 20 { return String(localized: "more than 20 trades") }
            if !trades.isEmpty && FieldTrade.known(trades).isEmpty {
                return String(localized: "names no trade this version knows (\(FieldTrade.allCases.map(\.rawValue).joined(separator: ", ")))")
            }
            return nil
        default:
            return nil
        }
    }
}

extension ProfileValue {
    var valueType: SettingKey.ValueType {
        switch self {
        case .bool: return .bool
        case .string: return .string
        case .strings: return .strings
        }
    }
}
