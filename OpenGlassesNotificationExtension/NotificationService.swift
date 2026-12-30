import Foundation
import UserNotifications

/// Puts the words in a notification from a paired computer (Plan IC P8). It arrives saying only that
/// something is waiting; this fetches what from the computer itself, over the wearer's own network, so the
/// words go through neither Avenkin's service nor Apple's. Out of reach of the computer, it is shown as it came.
final class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var finish: ((UNNotificationContent) -> Void)?
    private var asItCame: UNNotificationContent?
    private var fetching: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        lock.withLock { finish = contentHandler }
        guard let shelf = try? ComputerPushShelf.read(),
              let id = request.content.userInfo["computer"] as? String,
              let address = shelf.addresses.first(where: { $0.id == id }),
              let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return show(request.content) }
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        if shelf.isQuiet(minute: (now.hour ?? 0) * 60 + (now.minute ?? 0)) {
            content.sound = nil
            content.interruptionLevel = .passive
        }
        content.title = address.name
        content.threadIdentifier = id
        lock.withLock { asItCame = content.copy() as? UNNotificationContent }
        fetching = Task {
            if let notices = await Self.notices(at: address), !notices.isEmpty {
                content.subtitle = ComputerNotice.session(of: notices) ?? ""
                content.body = ComputerNotice.body(of: notices)
            }
            show(content)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        fetching?.cancel()
        if let content = lock.withLock({ asItCame }) { show(content) }
    }

    /// Once: whichever is first, the words or the end of the time iOS gives.
    private func show(_ content: UNNotificationContent) {
        lock.withLock { defer { finish = nil }; return finish }?(content)
    }

    /// One address after the other: asked at two, the computer would give the words to one of them only.
    private static func notices(at address: ComputerPushAddress) async -> [ComputerNotice]? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 8
        for host in address.hosts {
            guard !Task.isCancelled, let url = URL(string: "https://" + host + ComputerNotice.path) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer " + address.key, forHTTPHeaderField: "Authorization")
            let session = URLSession(configuration: configuration, delegate: CertificatePin(fingerprint: address.fingerprint),
                                     delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            guard let (body, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200, body.count <= 64 * 1024 else { continue }
            return ComputerNotice.read(body)
        }
        return nil
    }
}
