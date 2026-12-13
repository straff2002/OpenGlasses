import Foundation
import CryptoKit

/// Verifying a signed tour (Plan NV, locked tours): `base64(payloadJSON).base64(signature)`, the
/// shape the licence code and the organisation profile use, with its own signing domain so a tour
/// can never be replayed as a profile or a licence, or the other way round.
///
/// Pure: keys are injectable and nothing reads the clock. **`productionKeys` is empty until a tour
/// issuer's key is registered**, so on a shipped build no document verifies and no tour can arrive
/// signed. Tests sign with an ephemeral pair.
enum SignedTourVerification {

    /// Issuer public keys by key id, base64 raw Curve25519. Registering one is a deliberate step.
    static let productionKeys: [String: String] = [:]

    /// **Signing domain.** Never change it once a tour has been issued: every issued tour would stop
    /// verifying.
    static let signingDomain = Data("openglasses.tour.v1\n".utf8)

    struct Payload: Codable, Equatable {
        var schema: Int
        var keyId: String
        var issuer: String
        var tourId: String
        var revision: Int
        /// Seconds the tour may be used from the day it arrives. Nil never expires.
        var validForSeconds: TimeInterval?
        var bundle: ProjectBundle
    }

    enum Failure: Error, Equatable, LocalizedError {
        case malformed
        case unknownKey(String)
        case badSignature
        case unsupportedSchema(Int)

        var errorDescription: String? {
            switch self {
            case .malformed: return String(localized: "That isn't a signed tour.")
            case .unknownKey: return String(localized: "This tour was signed with a key this version of the app doesn't know. Update the app, or ask the issuer for a new one.")
            case .badSignature: return String(localized: "This tour failed verification. It may have been altered — ask the issuer for a new one.")
            case .unsupportedSchema: return String(localized: "This tour needs a newer version of the app.")
            }
        }
    }

    static let currentSchema = 1

    /// The verified tour: the bundle to import and the provenance to stamp on it, from `now`.
    struct Verified: Equatable {
        var bundle: ProjectBundle
        var provenance: TourProvenance
    }

    static func verify(_ text: String, keys: [String: String] = productionKeys, now: Date = Date()) throws -> Verified {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let payloadData = Data(base64Encoded: String(parts[0])),
              let signature = Data(base64Encoded: String(parts[1])),
              let payload = try? JSONDecoder().decode(Payload.self, from: payloadData) else {
            throw Failure.malformed
        }
        guard let keyBase64 = keys[payload.keyId],
              let keyData = Data(base64Encoded: keyBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
            throw Failure.unknownKey(payload.keyId)
        }
        guard key.isValidSignature(signature, for: signingDomain + payloadData) else { throw Failure.badSignature }
        guard payload.schema <= currentSchema else { throw Failure.unsupportedSchema(payload.schema) }
        guard payload.bundle.persona.tour != nil else { throw Failure.malformed }

        let provenance = TourProvenance(issuer: payload.issuer, tourId: payload.tourId, revision: payload.revision,
                                        validForSeconds: payload.validForSeconds, activatedAt: now, lastSeenAt: now)
        return Verified(bundle: payload.bundle, provenance: provenance)
    }

    /// Whether a verified tour should replace the copy already on the phone: the same tour id at a
    /// higher revision. A re-issue restarts the term; an older or equal revision changes nothing.
    static func replaces(_ existing: TourProvenance?, with incoming: TourProvenance) -> Bool {
        guard let existing else { return true }
        return existing.tourId == incoming.tourId && incoming.revision > existing.revision
    }
}
