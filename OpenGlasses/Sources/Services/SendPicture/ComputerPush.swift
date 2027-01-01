import Foundation
import UIKit
import UserNotifications

/// Avenkin's push service, as the phone calls it. `HTTPComputerPushClient` is the real one.
protocol ComputerPushClient: Sendable {
    func make(token: String, sandbox: Bool) async throws -> ComputerPushKeys
    /// False when the service no longer has the address.
    func update(id: String, owner: String, token: String, sandbox: Bool) async throws -> Bool
    /// Removing one that is already gone succeeds.
    func remove(id: String, owner: String) async throws
}

struct ComputerPushKeys: Decodable, Equatable, Sendable { let id: String, send: String, owner: String }

struct ComputerPushError: Error {}

/// HTTPS to the push service: this phone's Apple token and nothing else about it or the wearer. No cookies,
/// cache or redirects, and nothing is logged; each call goes on the app's own network list.
struct HTTPComputerPushClient: ComputerPushClient {
    static let service = "https://push.avenkin.com"

    private let session: URLSession

    /// - Parameter session: tests pass one with a stub protocol.
    init(session: URLSession = HTTPAgentRelayClient.privateSession()) { self.session = session }

    private struct Phone: Encodable { let token: String, sandbox: Bool }

    func make(token: String, sandbox: Bool) async throws -> ComputerPushKeys {
        let (status, body) = try await call("POST", "", key: nil, Phone(token: token, sandbox: sandbox))
        guard status == 201, let keys = try? JSONDecoder().decode(ComputerPushKeys.self, from: body),
              Self.isKey(keys.id, of: 22), Self.isKey(keys.send, of: 43), Self.isKey(keys.owner, of: 43) else { throw ComputerPushError() }
        return keys
    }

    func update(id: String, owner: String, token: String, sandbox: Bool) async throws -> Bool {
        switch try await call("PUT", "/" + id, key: owner, Phone(token: token, sandbox: sandbox)).0 {
        case 200: return true
        case 404, 401: return false
        default: throw ComputerPushError()
        }
    }

    func remove(id: String, owner: String) async throws {
        guard [200, 404, 401].contains(try await call("DELETE", "/" + id, key: owner, nil).0) else { throw ComputerPushError() }
    }

    private static func isKey(_ text: String, of length: Int) -> Bool {
        text.utf8.count == length && AgentRelayBase64URL.decode(text) != nil
    }

    private func call(_ method: String, _ path: String, key: String?, _ phone: Phone?) async throws -> (Int, Data) {
        let url = try EndpointPolicy.requireOpenable(Self.service + "/v1/addresses" + path, for: .computerPush)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        if let key { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let phone {
            request.httpBody = try JSONEncoder().encode(phone)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // On the network list here, so the interceptor behind that list leaves it alone.
        guard let marked = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else { throw ComputerPushError() }
        URLProtocol.setProperty(true, forKey: NetworkInterceptor.monitoredKey, in: marked)
        let started = Date(), listed = await HTTPAgentRelayClient.list(marked as URLRequest, at: started)
        do {
            let (body, response) = try await session.data(for: marked as URLRequest, delegate: NoRedirects())
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            await HTTPAgentRelayClient.finish(listed, since: started, bytes: body.count, status: status)
            return (status, body)
        } catch {
            await HTTPAgentRelayClient.finish(listed, since: started, bytes: nil, status: nil)
            throw ComputerPushError()
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}

/// Notifications from the wearer's paired computers, for when Avenkin is neither open nor listening (Plan IC P8).
///
/// Each computer gets an address of its own at the push service, and a key that can only have one fixed
/// notification shown. Turning this off, removing a computer or erasing the app's data takes the address back.
@MainActor
final class ComputerPush: ObservableObject {
    /// iOS hands the token to the app delegate, which knows no services.
    static weak var current: ComputerPush?
    static let renewEach: TimeInterval = 7 * 24 * 60 * 60

    struct System {
        var isAllowed: () async -> Bool
        /// iOS asks the wearer once. Later calls only answer.
        var ask: () async -> Bool
        /// The token comes back through `received(token:)`.
        var register: @MainActor () -> Void
        var unregister: @MainActor () -> Void

        static var device: System {
            System(isAllowed: {
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                return [.authorized, .provisional, .ephemeral].contains(status)
            }, ask: {
                (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            }, register: { UIApplication.shared.registerForRemoteNotifications() },
               unregister: { UIApplication.shared.unregisterForRemoteNotifications() })
        }
    }

    struct Shelf {
        var read: () throws -> ComputerPushShelf
        var write: (ComputerPushShelf) throws -> Void

        static var device: Shelf { Shelf(read: ComputerPushShelf.read, write: { try $0.write() }) }
    }

    /// iOS was asked and the wearer said no, or turned them off since.
    @Published private(set) var isRefusedByPhone = false

    private let store: PairedComputerStore
    private let computers: any ComputerClient
    private let service: any ComputerPushClient
    private let shelf: Shelf
    private let system: System
    private let sandbox: Bool
    private let isOn: () -> Bool
    private let quiet: () -> (start: Int, end: Int)?
    private let quietSpells: () -> QuietSpells?
    private let now: () -> Date

    private var token: String?
    /// Addresses the computer has been given since launch. It may have dropped an earlier one.
    private var given: Set<String> = []
    /// Addresses the service has answered for since launch. It may have dropped one that Apple refused.
    private var known: Set<String> = []
    private var isSyncing = false
    private var syncAgain = false

    init(store: PairedComputerStore, computers: any ComputerClient, service: any ComputerPushClient = HTTPComputerPushClient(),
         shelf: Shelf = .device, system: System = .device, sandbox: Bool = ComputerPush.usesAppleSandbox(),
         isOn: @escaping () -> Bool, quiet: @escaping () -> (start: Int, end: Int)?,
         quietSpells: @escaping () -> QuietSpells? = { nil }, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.computers = computers
        self.service = service
        self.shelf = shelf
        self.system = system
        self.sandbox = sandbox
        self.isOn = isOn
        self.quiet = quiet
        self.quietSpells = quietSpells
        self.now = now
        Self.current = self
    }

    func received(token: Data) async {
        self.token = token.map { String(format: "%02x", $0) }.joined()
        await sync()
    }

    /// Someone just paired a computer, or turned this on: the one time iOS may be asked.
    func askAndSync() async {
        guard isOn() else { return }
        _ = await system.ask()
        await sync()
    }

    /// Makes what the service and the computers have match what is paired and switched on.
    func sync() async {
        guard !isSyncing else { syncAgain = true; return }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            syncAgain = false
            // A Keychain that can't be read or written is tried again at the next occasion.
            try? await syncOnce()
        } while syncAgain
    }

    private func syncOnce() async throws {
        store.load()
        var kept = try shelf.read()
        let had = !kept.addresses.isEmpty
        let wanted = isOn() ? store.computers : []
        for gone in kept.addresses where !wanted.contains(where: { $0.id == gone.computer && $0.key == gone.key }) {
            if let computer = store.computers.first(where: { $0.id == gone.computer }) { _ = await call("DELETE", on: computer) }
            kept.leaving.append(.init(id: gone.id, owner: gone.owner))
            kept.addresses.removeAll { $0.id == gone.id }
        }
        kept.quietStart = wanted.isEmpty ? nil : quiet()?.start
        kept.quietEnd = wanted.isEmpty ? nil : quiet()?.end
        kept.quietSpells = wanted.isEmpty ? nil : quietSpells()
        try save(kept)
        for leaving in kept.leaving {
            guard (try? await service.remove(id: leaving.id, owner: leaving.owner)) != nil else { continue }
            kept.leaving.removeAll { $0 == leaving }
            try save(kept)
        }
        guard !wanted.isEmpty else {
            // Even a computer that couldn't be told has nothing to notify now: Apple drops the token.
            if had {
                system.unregister()
                // Turned on again, it is asked for again.
                token = nil
            }
            isRefusedByPhone = false
            return
        }
        let allowed = await system.isAllowed()
        isRefusedByPhone = !allowed
        guard allowed else { return }
        guard let token else { return system.register() }
        for computer in wanted { try await keep(computer, token: token, in: &kept) }
    }

    private func keep(_ computer: PairedComputer, token: String, in kept: inout ComputerPushShelf) async throws {
        if let index = kept.addresses.firstIndex(where: { $0.computer == computer.id }) {
            var address = kept.addresses[index]
            (address.name, address.hosts) = (computer.name, computer.hosts)
            if !known.contains(address.id) || address.token != token || address.sandbox != sandbox || now().timeIntervalSince(address.renewedAt) > Self.renewEach {
                guard let isThere = try? await service.update(id: address.id, owner: address.owner, token: token, sandbox: sandbox) else { return }
                (address.token, address.sandbox, address.renewedAt) = (token, sandbox, now())
                if isThere {
                    kept.addresses[index] = address
                    known.insert(address.id)
                } else {
                    kept.addresses.remove(at: index)
                }
            } else {
                kept.addresses[index] = address
            }
            try save(kept)
        }
        if !kept.addresses.contains(where: { $0.computer == computer.id }) {
            // Asked first, so that nothing is made for a computer that is away or whose program is too old.
            guard await call("DELETE", on: computer), let keys = try? await service.make(token: token, sandbox: sandbox) else { return }
            kept.addresses.append(ComputerPushAddress(
                computer: computer.id, name: computer.name, hosts: computer.hosts, fingerprint: computer.fingerprint, key: computer.key,
                id: keys.id, send: keys.send, owner: keys.owner, token: token, sandbox: sandbox, renewedAt: now()))
            try save(kept)
            known.insert(keys.id)
        }
        guard let address = kept.addresses.first(where: { $0.computer == computer.id }), !given.contains(address.id) else { return }
        if await call("PUT", body: ["id": address.id, "key": address.send], on: computer) { given.insert(address.id) }
    }

    private func save(_ kept: ComputerPushShelf) throws {
        if try shelf.read() != kept { try shelf.write(kept) }
    }

    private func call(_ method: String, body: [String: String]? = nil, on computer: PairedComputer) async -> Bool {
        let call = ComputerCall(method: method, path: "/v1/push", body: body.flatMap { try? JSONEncoder().encode($0) })
        return (try? await computers.call(call, on: computer))?.status == 200
    }

    /// Takes away the notifications from a computer whose messages Avenkin now has.
    func clearShown(from computer: UUID) {
        guard let id = try? shelf.read().addresses.first(where: { $0.computer == computer })?.id else { return }
        Task {
            let shown = await UNUserNotificationCenter.current().deliveredNotifications()
            let ours = shown.filter { $0.request.content.userInfo["computer"] as? String == id }.map(\.request.identifier)
            if !ours.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ours) }
        }
    }

    /// Whether this copy's tokens are Apple's development ones: a copy from the App Store or TestFlight has no
    /// provisioning profile in it, and one installed from Xcode does.
    nonisolated static func usesAppleSandbox(profile: Data? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }) -> Bool {
        guard let profile, let key = profile.range(of: Data("<key>aps-environment</key>".utf8)) else { return false }
        let after = String(decoding: profile[key.upperBound...].prefix(80), as: UTF8.self)
        return after.contains("<string>development</string>")
    }
}
