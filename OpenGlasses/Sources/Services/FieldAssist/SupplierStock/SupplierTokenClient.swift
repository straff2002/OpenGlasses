import Foundation

/// Plan NS §2 (decision 9) — the hour-long read-only token a service-account supplier is read with,
/// asked of the licence service over the seat channel (`POST /seats/supplier-token`).
///
/// The token is kept in memory only, never written anywhere, and used until a minute before it
/// expires. The phone asks at most once an hour per supplier whatever the answer, so a refusal, a
/// dead licence service or no signal cost one request an hour; a question meanwhile is answered from
/// the saved copy with its time.
@MainActor
final class SupplierTokenClient {

    enum Exchange: Equatable, Sendable {
        case noSeat
        case unreachable
        case reply(Data)
    }

    /// How long before its expiry a token stops being used.
    static let expiryMargin: TimeInterval = 60

    var now: () -> Date = Date.init
    var exchange: @MainActor (String, String?) async -> Exchange = { supplierId, connection in
        switch await DeviceSeatService.shared.supplierTokenExchange(supplierId: supplierId, connection: connection) {
        case .noSeat: return .noSeat
        case .unreachable: return .unreachable
        case .reply(let data): return .reply(data)
        }
    }

    private var held: [String: (token: String, expires: Date)] = [:]
    private var lastAsked: [String: Date] = [:]

    init() {}

    /// A token for `supplierId`'s connection (nil: its own): the one held while it lasts, else one
    /// asked for if the last ask for that connection was over an hour ago.
    func token(for supplierId: String, connection: String? = nil) async -> Result<String, SupplierStockReadFailure> {
        let key = Self.key(supplierId, connection)
        let start = now()
        if let current = held[key], current.expires.timeIntervalSince(start) > Self.expiryMargin {
            return .success(current.token)
        }
        held[key] = nil
        if let asked = lastAsked[key], start.timeIntervalSince(asked) < SeatSupplierWire.minimumRequestInterval,
           asked <= start {
            return .failure(.noToken(nil))
        }
        lastAsked[key] = start
        switch await exchange(supplierId, connection) {
        case .noSeat: return .failure(.noSeat)
        case .unreachable: return .failure(.unreachable)
        case .reply(let data):
            guard data.count <= SeatSupplierWire.maximumReplyBytes,
                  let reply = try? SeatSupplierWire.decoder().decode(SeatSupplierTokenReply.self, from: data) else {
                return .failure(.unreachable)
            }
            if let refusal = reply.refusal { return .failure(.noToken(refusal)) }
            guard let grant = SeatSupplierTokenCheck.grant(reply, now: now()) else { return .failure(.noToken(.badRequest)) }
            held[key] = grant
            return .success(grant.token)
        }
    }

    /// Google refused the token: drop it, so the next ask (an hour on) gets a new one.
    func discard(_ supplierId: String, connection: String? = nil) { held[Self.key(supplierId, connection)] = nil }

    private static func key(_ supplierId: String, _ connection: String?) -> String {
        connection.map { supplierId + "/" + $0 } ?? supplierId
    }

    /// A supplier left the profile, or the phone left the company.
    func forget(_ supplierId: String? = nil) {
        guard let supplierId else {
            held = [:]
            lastAsked = [:]
            return
        }
        held = held.filter { $0.key != supplierId && !$0.key.hasPrefix(supplierId + "/") }
        lastAsked = lastAsked.filter { $0.key != supplierId && !$0.key.hasPrefix(supplierId + "/") }
    }

    var holdsToken: Set<String> { Set(held.filter { $0.value.expires > now() }.keys) }
}
