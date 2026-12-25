import Foundation

/// What the app calls itself to a server.
struct MCPClientInfo: Equatable, Sendable {
    var name = "Avenkin"
    var version: String

    static var app: MCPClientInfo {
        MCPClientInfo(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
    }

    var json: [String: Any] { ["name": name, "version": version] }
}

/// Puts one JSON-RPC message into the shape a server's era asks for: the body, and the protocol's
/// own headers (Plan OY). Pure; the transport adds the content type and the server's sign-in.
enum MCPRequestBuilder {

    static let paramHeaderPrefix = "Mcp-Param-"

    /// `id` replaces whatever the payload carried. Nil makes it a notification.
    static func build(_ payload: [String: Any], era: MCPProtocolEra, id: Int?,
                      clientInfo: MCPClientInfo,
                      paramHeaders: [String: String] = [:]) -> (body: [String: Any], headers: [String: String]) {
        var body = payload
        body["id"] = id
        var headers: [String: String] = [:]

        switch era {
        case .older(let version, let sessionID):
            if let sessionID, !sessionID.isEmpty { headers["mcp-session-id"] = sessionID }
            if let version, MCPProtocolVersion.sendsVersionHeader(version) {
                headers["MCP-Protocol-Version"] = version
            }

        case .modern(let version):
            var params = payload["params"] as? [String: Any] ?? [:]
            var meta = params["_meta"] as? [String: Any] ?? [:]
            meta["io.modelcontextprotocol/protocolVersion"] = version
            meta["io.modelcontextprotocol/clientCapabilities"] = [String: Any]()
            meta["io.modelcontextprotocol/clientInfo"] = clientInfo.json
            params["_meta"] = meta
            body["params"] = params

            headers = paramHeaders.filter { $0.key.hasPrefix(paramHeaderPrefix) }
            headers["MCP-Protocol-Version"] = version
            if let method = payload["method"] as? String {
                headers["Mcp-Method"] = method
                if let name = subject(of: method, params: params) { headers["Mcp-Name"] = headerValue(name) }
            }
        }
        return (body, headers)
    }

    static func initializePayload(clientInfo: MCPClientInfo) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": 0,
            "method": "initialize",
            "params": [
                "protocolVersion": MCPProtocolVersion.older[0],
                "capabilities": [String: Any](),
                "clientInfo": clientInfo.json,
            ] as [String: Any],
        ]
    }

    /// Whether a header belongs to the protocol, so a header saved with the server cannot set it.
    static func isReserved(header name: String) -> Bool {
        let name = name.lowercased()
        return reserved.contains(name) || name.hasPrefix(paramHeaderPrefix.lowercased())
    }

    private static let reserved: Set<String> = ["mcp-protocol-version", "mcp-method", "mcp-name",
                                                "mcp-session-id", "content-type", "accept"]

    /// Text as a header value: as it is when it is plain visible text, else Base64 between the
    /// protocol's markers. Text that already looks marked is encoded too, so it is never read as
    /// something it is not. Works on scalars: a line break is one character but two scalars.
    static func headerValue(_ text: String) -> String {
        let scalars = text.unicodeScalars
        let plain = scalars.allSatisfy { (0x20...0x7E).contains($0.value) || $0.value == 0x09 }
        let blank: (Unicode.Scalar?) -> Bool = { $0 == " " || $0 == "\t" }
        let marked = text.hasPrefix("=?base64?") && text.hasSuffix("?=")
        if plain, !blank(scalars.first), !blank(scalars.last), !marked { return text }
        return "=?base64?" + Data(text.utf8).base64EncodedString() + "?="
    }

    private static func subject(of method: String, params: [String: Any]) -> String? {
        switch method {
        case "tools/call", "prompts/get": return params["name"] as? String
        case "resources/read": return params["uri"] as? String
        default: return nil
        }
    }
}
