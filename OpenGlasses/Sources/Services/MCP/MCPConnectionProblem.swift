import Foundation

/// Turns a failed MCP request into the line the wearer reads under the server, or nil when the app
/// has nothing certain to say about it. A line never holds the host, the address, the URL, a header
/// value or anything the server wrote. Only an HTTP status number comes from the answer.
enum MCPConnectionProblem {

    /// `host` is the server's host, and `sendsHeader` whether a saved header went with the request.
    /// They only choose between sentences.
    ///
    /// A sign-in that stopped (`MCPAuthError`) and a cancelled request say nothing here.
    static func line(for error: Error, host: String?, sendsHeader: Bool = false) -> String? {
        switch error as? MCPTransportError {
        case .refused(let refusal)?: return refusal.line
        case .badURL?: return MCPTransportError.badURL.errorDescription
        case .noCommonVersion?: return MCPTransportError.noCommonVersion.errorDescription
        case .unsupportedProtocolVersion?: return MCPTransportError.unsupportedProtocolVersion.errorDescription
        case .http(let status, _)?: return refusedByServer(status: status, sendsHeader: sendsHeader)
        case .notYetSupported?: return nil
        case nil: break
        }
        let bridged = error as NSError
        if bridged.domain == NSURLErrorDomain,
           bridged.code == URLError.appTransportSecurityRequiresSecureConnection.rawValue {
            return refusedByIOS(host: host)
        }
        if let hint = LocalNetworkAccessHint.line(for: error, host: host, target: .mcpServer) { return hint }
        if let failure = error as? MCPStreamFailure { return line(for: failure) }
        guard bridged.domain == NSURLErrorDomain else { return nil }
        return line(for: URLError.Code(rawValue: bridged.code))
    }

    /// The server answered the first request for its tools, and the answer is not a page of tools:
    /// a web page, a JSON-RPC error, a result with no tools in it, or a redirect that was not followed.
    static var notAToolList: String {
        String(localized: "The server answered, but not with a list of tools.",
               comment: "Shown under an MCP tool server that answered the request for its tools with something else, such as a web page or an error message.")
    }

    /// A 401 reaches here only when the wearer has no stored sign-in to the server: with one it is
    /// an `MCPAuthError`.
    private static func refusedByServer(status: Int, sendsHeader: Bool) -> String {
        switch status {
        case 401 where sendsHeader:
            return String(localized: "The server did not accept the header value sent with the request. Check the token in the Header value field.",
                          comment: "Shown under an MCP tool server that answered HTTP 401 to a request that carried the header saved with it. 'Header value' is the name of a field on the screen where the server is edited.")
        case 401:
            return String(localized: "The server asks for a token or a sign-in, and none was sent.",
                          comment: "Shown under an MCP tool server that answered HTTP 401 when no header is saved with it.")
        case 403 where sendsHeader:
            return String(localized: "The server refused the request (HTTP 403). Check that the token is allowed to use this server.",
                          comment: "Shown under an MCP tool server that answered HTTP 403 to a request that carried the header saved with it.")
        case 404:
            return String(localized: "The server has nothing at this address (HTTP 404). Check the path at the end of the address.",
                          comment: "Shown under an MCP tool server that answered HTTP 404. The path is the part of a web address after the host, such as /mcp.")
        case 405:
            return String(localized: "The server does not take this kind of request at this address (HTTP 405). Check the path at the end of the address.",
                          comment: "Shown under an MCP tool server that answered HTTP 405. The path is the part of a web address after the host, such as /mcp.")
        case 429:
            return String(localized: "The server says it has had too many requests. Try again later.",
                          comment: "Shown under an MCP tool server that answered HTTP 429.")
        case 500...599:
            return String(localized: "The server reported a fault of its own (HTTP \(status)).",
                          comment: "Shown under an MCP tool server that answered with an HTTP status from 500 to 599. The placeholder is that number.")
        default:
            return String(localized: "The server refused the request (HTTP \(status)).",
                          comment: "Shown under an MCP tool server that answered with an HTTP error status that has no line of its own. The placeholder is that number, such as 403.")
        }
    }

    private static func line(for failure: MCPStreamFailure) -> String {
        switch failure {
        case .silent, .outOfTime: return noAnswerInTime
        case .closedBeforeAnswer: return endedEarly
        // The limits count everything on the stream, so the answer itself may have been small.
        case .tooManyBytes, .tooManyEvents, .eventTooLarge:
            return String(localized: "The server sent more than Avenkin reads for one answer.",
                          comment: "Shown under an MCP tool server when the app stopped reading its answer because it was over the size limit.")
        }
    }

    /// Nil for every code with nothing certain to say, a cancelled request among them.
    private static func line(for code: URLError.Code) -> String? {
        switch code {
        case .timedOut: return noAnswerInTime
        case .networkConnectionLost: return endedEarly
        case .cannotFindHost, .dnsLookupFailed:
            return String(localized: "iOS could not find a server with this name. Check the address.",
                          comment: "Shown under an MCP tool server when the host name in its address could not be looked up.")
        case .cannotConnectToHost:
            return String(localized: "No connection could be made to this address. Check the port number, and that the server is running.",
                          comment: "Shown under an MCP tool server when no connection could be made to the host and port in its address.")
        case .notConnectedToInternet:
            return String(localized: "iOS found no network connection to reach the server.",
                          comment: "Shown under an MCP tool server when iOS reported no network connection for the app's request.")
        case .secureConnectionFailed:
            return String(localized: "A secure connection to the server could not be made.",
                          comment: "Shown under an MCP tool server whose address starts with https:// when the encrypted connection failed.")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return String(localized: "iOS does not trust the certificate the server presented.",
                          comment: "Shown under an MCP tool server when iOS refused its security certificate.")
        case .clientCertificateRequired, .clientCertificateRejected:
            return String(localized: "The server asks for a client certificate, which Avenkin does not send.",
                          comment: "Shown under an MCP tool server that only accepts clients that present their own security certificate.")
        default: return nil
        }
    }

    private static var noAnswerInTime: String {
        String(localized: "The server did not answer in time.",
               comment: "Shown under an MCP tool server when the request for its tools ran out of time.")
    }

    /// The connection may have ended before the answer began or partway through it.
    private static var endedEarly: String {
        String(localized: "The connection ended before the server finished answering.",
               comment: "Shown under an MCP tool server when the connection was lost or closed before its whole answer arrived.")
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
