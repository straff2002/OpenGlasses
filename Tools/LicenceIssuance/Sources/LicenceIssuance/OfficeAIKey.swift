import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto // swift-crypto: the same API on Linux (the service's containers)
#endif

/// The company AI key at an Avenkin Office (the office's Plan FX37; the private service's contract
/// `Avenkin.OfficeAIKey.v1`).
///
/// Phones open the company AI key from `credentials.aiModel`, sealed under the company secret. An office never holds
/// that secret, so the service seals the same key a second time to the office's own X25519 sealing key, as
/// `credentials.officeAiModel`. Phones ignore that name. The office administrator manages the key through the service
/// with three requests signed by the administrator key the profile's `officeAuthority` names: `register` (record the
/// office's sealing key), `set` (a new key, sealed to the service's sealing key) and `remove`.
///
/// Mirrored by `company_ai_key` in the office (`crates/office-core`); the two must stay byte-for-byte compatible, and
/// the office's test vectors are checked here.
extension ProfileContract {
    public enum OfficeCredential {
        /// The credential name of the box sealed to the office.
        public static let name = "officeAiModel"
        /// The company secret sealed to the office (the office's Plan FX37 §6), so it can seal the secret on to a phone it
        /// pairs (`Contracts/commissioning.md` §2.6). The value is the standard padded base64 of the 32-byte secret.
        public static let companySecretName = "officeCompanySecret"
        /// Every credential name a profile carries sealed to its office rather than under the company secret.
        public static let officeNames: Set<String> = [name, companySecretName]
        /// The name a new key is sealed under in a `set` request to the service.
        public static let serviceName = "aiModel"
        /// HKDF info and the first line of the authenticated data. Never change it.
        public static let domain = "avenkin.office-credential.v1"
        /// What a box adds to the value: the ephemeral public half (32), the nonce (12) and the tag (16).
        static let overhead = 32 + 12 + 16
        static let boxBytes = (overhead + Credential.valueLength.lowerBound)...(overhead + Credential.valueLength.upperBound)

        public enum Problem: Error, Equatable { case unknownName, invalidValue, invalidKey, unreadable }

        /// Seals `value` to `recipient` for `profileId` under `name`, with a fresh ephemeral key and nonce.
        public static func seal(_ value: String, name: String, profileId: String,
                                to recipient: Curve25519.KeyAgreement.PublicKey) throws -> String {
            try seal(value, name: name, profileId: profileId, to: recipient,
                     ephemeral: Curve25519.KeyAgreement.PrivateKey(), nonce: ChaChaPoly.Nonce())
        }

        static func seal(_ value: String, name: String, profileId: String, to recipient: Curve25519.KeyAgreement.PublicKey,
                         ephemeral: Curve25519.KeyAgreement.PrivateKey, nonce: ChaChaPoly.Nonce) throws -> String {
            guard [Self.name, companySecretName, serviceName].contains(name) else { throw Problem.unknownName }
            guard Credential.isAcceptableValue(value), isSafeIdentifier(profileId) else { throw Problem.invalidValue }
            if name == companySecretName, companySecret(fromValue: value) == nil { throw Problem.invalidValue }
            let key = try cipherKey(ephemeral: ephemeral, peer: recipient, ephemeralPublic: ephemeral.publicKey, recipient: recipient)
            let box = try ChaChaPoly.seal(Data(value.utf8), using: key, nonce: nonce,
                                          authenticating: authenticated(profileId: profileId, name: name))
            return (ephemeral.publicKey.rawRepresentation + box.combined).base64EncodedString()
        }

        /// Opens a box sealed to `key` for `profileId` under `name`.
        public static func open(_ box: String, name: String, profileId: String,
                                with key: Curve25519.KeyAgreement.PrivateKey) throws -> String {
            guard [Self.name, companySecretName, serviceName].contains(name) else { throw Problem.unknownName }
            guard let data = Data(base64Encoded: box), data.base64EncodedString() == box, boxBytes.contains(data.count),
                  let ephemeral = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: data.prefix(32)),
                  let cipher = try? cipherKey(ephemeral: key, peer: ephemeral, ephemeralPublic: ephemeral, recipient: key.publicKey),
                  let sealed = try? ChaChaPoly.SealedBox(combined: data.dropFirst(32)),
                  let plain = try? ChaChaPoly.open(sealed, using: cipher, authenticating: authenticated(profileId: profileId, name: name)),
                  let value = String(data: plain, encoding: .utf8), Credential.isAcceptableValue(value)
            else { throw Problem.unreadable }
            return value
        }

        /// HKDF info for the deterministic ephemeral key and nonce of the company secret's box. Never change it.
        static let companySecretDerivation = "avenkin.office-company-secret.v1"

        /// Seals the 32-byte company secret to the office, for `credentials.officeCompanySecret`. Deterministic: the
        /// ephemeral key and the nonce are HKDF-SHA256 of the secret (salt the office's public key, info
        /// `avenkin.office-company-secret.v1`, a newline and the profile id; 32 then 12 bytes), so the same secret, office
        /// and profile always give the same box and a profile re-signed for another reason does not change it, while a
        /// rotated secret or a new office key gives a new one. Nobody without the secret can derive the ephemeral key, and
        /// a key and nonce are only ever reused with the same plaintext.
        public static func sealCompanySecret(_ secret: Data, profileId: String,
                                             to recipient: Curve25519.KeyAgreement.PublicKey) throws -> String {
            guard secret.count == Credential.secretLength, isSafeIdentifier(profileId) else { throw Problem.invalidValue }
            let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: recipient.rawRepresentation,
                                                 info: Data((companySecretDerivation + "\n" + profileId).utf8), outputByteCount: 44)
            let bytes = derived.withUnsafeBytes { Data($0) }
            return try seal(secret.base64EncodedString(), name: companySecretName, profileId: profileId, to: recipient,
                            ephemeral: Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes.prefix(32)),
                            nonce: ChaChaPoly.Nonce(data: bytes.suffix(12)))
        }

        /// Opens `credentials.officeCompanySecret` with the office's sealing key, as the office does.
        public static func openCompanySecret(_ box: String, profileId: String,
                                             with key: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
            guard let secret = companySecret(fromValue: try open(box, name: companySecretName, profileId: profileId, with: key))
            else { throw Problem.unreadable }
            return secret
        }

        /// The secret a box's value spells: standard padded base64 of exactly 32 bytes, nothing else.
        static func companySecret(fromValue value: String) -> Data? {
            guard let data = Data(base64Encoded: value), data.count == Credential.secretLength,
                  data.base64EncodedString() == value else { return nil }
            return data
        }

        /// Whether `box` has the shape of a box sealed to an office (not whether it opens).
        public static func isWellFormed(_ box: String) -> Bool {
            guard let data = Data(base64Encoded: box), data.base64EncodedString() == box else { return false }
            return boxBytes.contains(data.count)
        }

        /// X25519, then HKDF-SHA256 with the ephemeral public key and the recipient's as salt.
        static func cipherKey(ephemeral own: Curve25519.KeyAgreement.PrivateKey, peer: Curve25519.KeyAgreement.PublicKey,
                              ephemeralPublic: Curve25519.KeyAgreement.PublicKey,
                              recipient: Curve25519.KeyAgreement.PublicKey) throws -> SymmetricKey {
            let shared = try own.sharedSecretFromKeyAgreement(with: peer)
            let contributory = shared.withUnsafeBytes { bytes in bytes.contains { $0 != 0 } }
            guard contributory else { throw Problem.invalidKey }
            return shared.hkdfDerivedSymmetricKey(using: SHA256.self,
                                                  salt: ephemeralPublic.rawRepresentation + recipient.rawRepresentation,
                                                  sharedInfo: Data(domain.utf8), outputByteCount: 32)
        }

        static func authenticated(profileId: String, name: String) -> Data {
            Data((domain + "\n" + profileId + "\n" + name).utf8)
        }
    }
}

/// A request from an office administrator about the company AI key, and the rules that read it.
public enum OfficeAIKey {
    public static let route = "/office/ai-key"
    public static let requestFormat = "avenkin.office-ai-key"
    public static let refusalFormat = "avenkin.office-ai-key-refusal"
    public static let version = 1
    public static let maxRequestBytes = 16 * 1024
    /// How far `issuedAt` may be from the service's clock.
    public static let allowedSkew: TimeInterval = 600
    /// The administrator key signs this prefix, then `Request.signedText`.
    public static let signatureDomain = Data("Avenkin.OfficeAIKey.v1\u{0}".utf8)

    public enum Action: String, Codable, Sendable { case register, set, remove }

    /// Why the service did not act. Never change or reuse a code; an office reads one it does not know as a service error.
    public enum Refusal: String, CaseIterable, Error, Sendable {
        case badRequest, signatureInvalid, notThisOffice, licenceNotActive, requestExpired, replayed, staleProfile
        case noKeyForModel, keyRefused, notRegistered, tooManyAttempts, serviceUnavailable

        public var status: Int {
            switch self {
            case .badRequest: 400
            case .signatureInvalid, .notThisOffice, .licenceNotActive: 403
            case .requestExpired, .replayed, .staleProfile, .notRegistered: 409
            case .noKeyForModel, .keyRefused: 422
            case .tooManyAttempts: 429
            case .serviceUnavailable: 503
            }
        }

        public var body: Data {
            let object: [String: Any] = ["format": OfficeAIKey.refusalFormat, "version": OfficeAIKey.version, "refusal": rawValue]
            return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        }
    }

    public struct Request: Equatable, Sendable {
        public let profileId: String
        public let administratorPublicKey: String
        public let sealingPublicKey: String
        public let action: Action
        public let sealedKey: String?
        public let issuedAt: Int
        public let nonce: String
        public let basedOnGeneration: Int

        /// Every field but the signature, one per line in wire order; an absent sealed key is an empty line.
        public var signedText: String {
            [OfficeAIKey.requestFormat, String(OfficeAIKey.version), profileId, administratorPublicKey, sealingPublicKey,
             action.rawValue, sealedKey ?? "", String(issuedAt), nonce, String(basedOnGeneration)].joined(separator: "\n")
        }

        public var sealingKey: Curve25519.KeyAgreement.PublicKey? {
            Data(base64Encoded: sealingPublicKey).flatMap { try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: $0) }
        }
    }

    static let fields: Set<String> = ["format", "version", "profileId", "administratorPublicKey", "sealingPublicKey", "action",
                                      "sealedKey", "issuedAt", "nonce", "basedOnGeneration", "signature"]

    /// Reads a body and checks its signature under the administrator key it names. Whether that key is the bound
    /// office's, the time, the nonce and the generation are checked against state by `SalesBook.officeForAIKey` and the
    /// service.
    public static func read(_ body: Data) -> Result<Request, Refusal> {
        guard body.count <= maxRequestBytes,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              Set(object.keys).isSubset(of: fields), Set(object.keys).isSuperset(of: fields.subtracting(["sealedKey"])),
              object["format"] as? String == requestFormat, wholeNumber(object["version"]) == version,
              let profileId = object["profileId"] as? String, ProfileContract.isSafeIdentifier(profileId),
              let administrator = object["administratorPublicKey"] as? String, key32(administrator),
              let sealing = object["sealingPublicKey"] as? String, key32(sealing),
              let actionText = object["action"] as? String, let action = Action(rawValue: actionText),
              let issuedAt = wholeNumber(object["issuedAt"]), issuedAt >= 0,
              let nonce = object["nonce"] as? String, Data(base64Encoded: nonce)?.count == 16,
              let generation = wholeNumber(object["basedOnGeneration"]), generation >= 0,
              let signatureText = object["signature"] as? String
        else { return .failure(.badRequest) }
        let sealedKey = object["sealedKey"] as? String
        if object["sealedKey"] != nil && sealedKey == nil { return .failure(.badRequest) }
        switch (action, sealedKey) {
        case (.set, let box?) where ProfileContract.OfficeCredential.isWellFormed(box): break
        case (.register, nil), (.remove, nil): break
        default: return .failure(.badRequest)
        }
        let request = Request(profileId: profileId, administratorPublicKey: administrator, sealingPublicKey: sealing, action: action,
                              sealedKey: sealedKey, issuedAt: issuedAt, nonce: nonce, basedOnGeneration: generation)
        guard let signature = Data(base64Encoded: signatureText), signature.count == 64,
              let key = Data(base64Encoded: administrator).flatMap({ try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }),
              key.isValidSignature(signature, for: signatureDomain + Data(request.signedText.utf8))
        else { return .failure(.signatureInvalid) }
        return .success(request)
    }

    static func key32(_ text: String) -> Bool {
        guard let data = Data(base64Encoded: text) else { return false }
        return data.count == 32 && data.base64EncodedString() == text
    }

    static func wholeNumber(_ value: Any?) -> Int? {
        guard let value, !isBoolean(value), let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double == double.rounded(), abs(double) < 9_007_199_254_740_992 else { return nil }
        return number.intValue
    }

    /// JSON `true` and `false` arrive as numbers on both platforms; they are not whole numbers here.
    static func isBoolean(_ value: Any) -> Bool {
        #if canImport(Darwin)
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        if type(of: value) == Bool.self { return true }
        guard let number = value as? NSNumber else { return false }
        return String(cString: number.objCType) == "c"
        #endif
    }
}

extension SalesBook {
    /// The company a signed request is about, if its office may act: the profile names a company with an office bound,
    /// the request's administrator key is that office's, the company's licence is current, and the request was made
    /// within `OfficeAIKey.allowedSkew` of `now`. The nonce and the profile generation are the service's to check.
    public func officeForAIKey(_ request: OfficeAIKey.Request, now: Date) throws -> Customer {
        guard let customer = ledger.customers.values.first(where: { $0.profileId == request.profileId }),
              let office = customer.office, office.administratorPublicKey == request.administratorPublicKey
        else { throw OfficeAIKey.Refusal.notThisOffice }
        guard let current = ledger.currentIssuance(for: customer.customerId),
              let order = ledger.orders.first(where: { $0.id == current.orderId }), now < current.expires
        else { throw OfficeAIKey.Refusal.licenceNotActive }
        switch ledger.state(of: order, now: now) {
        case .credited, .lapsed: throw OfficeAIKey.Refusal.licenceNotActive
        default: break
        }
        guard abs(now.timeIntervalSince1970 - TimeInterval(request.issuedAt)) <= OfficeAIKey.allowedSkew else {
            throw OfficeAIKey.Refusal.requestExpired
        }
        return customer
    }

    /// Records the office's sealing key on its binding. Returns false when it was already recorded.
    public mutating func registerOfficeSealingKey(customerId: String, sealingPublicKey: String, operatorId: String,
                                                  now: Date) throws -> Bool {
        guard var c = ledger.customers[customerId], let office = c.office else { throw OfficeAIKey.Refusal.notThisOffice }
        guard OfficeAIKey.key32(sealingPublicKey),
              (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(base64Encoded: sealingPublicKey) ?? Data())) != nil
        else { throw OfficeAIKey.Refusal.badRequest }
        guard office.sealingPublicKey != sealingPublicKey else { return false }
        guard !operatorId.isEmpty else { throw SalesError.invalidOrder }
        var binding = office
        binding.sealingPublicKey = sealingPublicKey
        c.office = binding
        try ledger.append(.customerChange(CustomerChange(customer: c, at: now, operatorId: operatorId, kind: .officeSealingKeyRegistered)))
        return true
    }

    /// The company AI key sealed to the bound office's registered sealing key, for `credentials.officeAiModel`; nil when
    /// the office has registered none.
    public func sealForOffice(_ key: String, customerId: String) throws -> String? {
        guard let c = ledger.customers[customerId] else { throw CustomerRefusal.unknownCustomer }
        guard let recipient = officeSealingKey(c) else { return nil }
        return try ProfileContract.OfficeCredential.seal(key, name: ProfileContract.OfficeCredential.name, profileId: c.profileId,
                                                         to: recipient)
    }

    /// The company secret sealed to the bound office's registered sealing key, for `credentials.officeCompanySecret` (the
    /// office's Plan FX37 §6); nil when the office has registered none. Refuses a secret that is not the one the
    /// customer's activation file carries.
    public func sealSecretForOffice(_ secret: Data, customerId: String) throws -> String? {
        guard let c = ledger.customers[customerId] else { throw CustomerRefusal.unknownCustomer }
        guard let id = c.companySecretId else { throw CustomerRefusal.noCompanySecret }
        guard ProfileContract.Credential.secretId(secret) == id else { throw CustomerRefusal.companySecretMismatch }
        guard let recipient = officeSealingKey(c) else { return nil }
        return try ProfileContract.OfficeCredential.sealCompanySecret(secret, profileId: c.profileId, to: recipient)
    }

    private func officeSealingKey(_ c: Customer) -> Curve25519.KeyAgreement.PublicKey? {
        guard let text = c.office?.sealingPublicKey, let data = Data(base64Encoded: text) else { return nil }
        return try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: data)
    }
}
