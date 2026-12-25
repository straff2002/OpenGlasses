import Foundation

/// Turns a failed MCP request into the line the wearer reads under the server, or nil when the app
/// has nothing certain to say about it. A line never holds the host, the address or the URL.
enum MCPConnectionProblem {

    /// `host` is the server's host. It only chooses between sentences.
    static func line(for error: Error, host: String?) -> String? {
        switch error as? MCPTransportError {
        case .refused(let refusal)?: return refusal.line
        case .badURL?: return MCPTransportError.badURL.errorDescription
        case .noCommonVersion?: return MCPTransportError.noCommonVersion.errorDescription
        case .unsupportedProtocolVersion?: return MCPTransportError.unsupportedProtocolVersion.errorDescription
        case .notYetSupported?, .http?: return nil
        case nil: break
        }
        let bridged = error as NSError
        if bridged.domain == NSURLErrorDomain,
           bridged.code == URLError.appTransportSecurityRequiresSecureConnection.rawValue {
            return refusedByIOS(host: host)
        }
        return LocalNetworkAccessHint.line(for: error, host: host, target: .mcpServer)
    }

    /// iOS refused the unencrypted connection itself. The numeric addresses Tailscale hands out are
    /// among those it refuses.
    private static func refusedByIOS(host: String?) -> String {
        if let host, URLFetchGuard.hostClass(host) == .sharedAddressSpace {
            return String(localized: "iOS does not allow an unencrypted connection to a Tailscale address written as numbers. Use an address that starts with https://, or your server's address on your home network.",
                          comment: "Shown under an MCP tool server whose address is a Tailscale number such as http://100.64.0.1. Tailscale is a product name; keep https:// as it is.")
        }
        return String(localized: "iOS did not allow an unencrypted connection to this address. Use an address that starts with https://.",
                      comment: "Shown under an MCP tool server whose address starts with http:// when iOS itself refused the connection.")
    }
}
