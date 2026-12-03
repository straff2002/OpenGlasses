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
    var exchange: @MainActor (String) async -> Exchange = { supplierId in
        switch await DeviceSeatService.shared.supplierTokenExchange(supplierId: supplierId) {
        case .noSeat: return .noSeat
        case .unreachable: return .unreachable
        case .reply(let data): return .reply(data)
        }
    }

    private var held: [String: (token: String, expires: Date)] = [:]
    private var lastAsked: [String: Date] = [:]

    init() {}

    /// A token for `supplierId`: the one held while it lasts, else one asked for if the last ask was
    /// over an hour ago.
    func token(for supplierId: String) async -> Result<String, SupplierStockReadFailure> {
        let start = now()
        if let current = held[supplierId], current.expires.timeIntervalSince(start) > Self.expiryMargin {
            return .success(current.token)
        }
        held[supplierId] = nil
        if let asked = lastAsked[supplierId], start.timeIntervalSince(asked) < SeatSupplierWire.minimumRequestInterval,
           asked <= start {
            return .failure(.noToken(nil))
        }
        lastAsked[supplierId] = start
        switch await exchange(supplierId) {
        case .noSeat: return .failure(.noSeat)
        case .unreachable: return .failure(.unreachable)
        case .reply(let data):
            guard data.count <= SeatSupplierWire.maximumReplyBytes,
                  let reply = try? SeatSupplierWire.decoder().decode(SeatSupplierTokenReply.self, from: data) else {
                return .failure(.unreachable)
            }
            if let refusal = reply.refusal { return .failure(.noToken(refusal)) }
            guard let grant = SeatSupplierTokenCheck.grant(reply, now: now()) else { return .failure(.noToken(.badRequest)) }
            held[supplierId] = grant
            return .success(grant.token)
        }
    }

    /// Google refused the token: drop it, so the next ask (an hour on) gets a new one.
    func discard(_ supplierId: String) { held[supplierId] = nil }

    /// A supplier left the profile, or the phone left the company.
    func forget(_ supplierId: String? = nil) {
        guard let supplierId else {
            held = [:]
            lastAsked = [:]
            return
        }
        held[supplierId] = nil
        lastAsked[supplierId] = nil
    }

    var holdsToken: Set<String> { Set(held.filter { $0.value.expires > now() }.keys) }
}
