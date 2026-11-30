import Foundation

/// App events as technical details and Export Diagnostics print them: a name the app doesn't define
/// itself prints as `custom`.
///
/// `PrivacyToken` checks a value's shape, not what it means, and a few fields can hold a name that a
/// person, a company, a server or a pack chose: the tool and model someone named, a pack's version,
/// the id and error type a server sent back. Those print only from a list built into the app, never
/// from the live tool registry or the saved models, which hold custom names too. If it can't be
/// told, it's `custom`. Full reports keep the event ring's own lines.
///
/// Pure: one line in, one line out, in `PrivacyEventEncoder`'s format (`[category] name key=value`,
/// and no value has a space in it). A line that isn't an event, such as the ring's note of a gap, is
/// the app's own words and is left alone.
enum TechnicalEventLine {

    static let custom = "custom"

    /// Where a field that usually holds a fixed word can hold a tool's or model's name instead:
    /// the event's name and its `event=` value.
    static let namedDetails: Set<String> = [
        "model.modelSubstituted", "model.hopToolRan", "model.toolsPayloadRejected",
        "model.yieldedToHuman", "realtimeSession.modelSubstituted", "store.recovered",
    ]

    static func filtered(_ line: String) -> String {
        var parts = line.components(separatedBy: " ")
        guard parts.count > 2, parts[0].hasPrefix("["), parts[0].hasSuffix("]") else { return line }
        let name = parts[1]
        let event = parts.first { $0.hasPrefix("event=") }.map { String($0.dropFirst("event=".count)) } ?? ""
        for index in 2..<parts.count {
            guard let equals = parts[index].firstIndex(of: "=") else { continue }
            let key = String(parts[index][..<equals])
            let value = String(parts[index][parts[index].index(after: equals)...])
            parts[index] = "\(key)=\(allowed(value, key: key, name: name, event: event))"
        }
        return parts.joined(separator: " ")
    }

    private static func allowed(_ value: String, key: String, name: String, event: String) -> String {
        let isAllowed: Bool
        switch key {
        case PrivacyEvent.Key.tool.rawValue:
            isAllowed = BuiltInNames.tools.contains(value)
        case PrivacyEvent.Key.model.rawValue:
            isAllowed = BuiltInNames.models.contains(value)
        // A pack's author writes its version. The app's own are numbers, or none.
        case PrivacyEvent.Key.version.rawValue:
            isAllowed = value == "none" || value.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
        // The id a model's server gave the request.
        case PrivacyEvent.Key.request.rawValue:
            isAllowed = false
        // The end of a link that was turned away: the wearer's own persona or quick action, or
        // whatever another app put there.
        case PrivacyEvent.Key.action.rawValue where name == PrivacyEvent.Name.deepLink.rawValue:
            isAllowed = BuiltInNames.linkActions.contains(value)
        // The role a gateway says it granted.
        case PrivacyEvent.Key.detail.rawValue where name == PrivacyEvent.Name.gatewayConnection.rawValue
            && event == PrivacyLog.GatewayConnectionEvent.helloReceived.rawValue:
            isAllowed = GatewayWire.Role(rawValue: value) != nil
        case PrivacyEvent.Key.detail.rawValue where namedDetails.contains("\(name).\(event)"):
            isAllowed = value == "other" || BuiltInNames.tools.contains(value)
                || BuiltInNames.models.contains(value)
        case PrivacyEvent.Key.error.rawValue:
            return error(value, name: name)
        default:
            isAllowed = true
        }
        return isAllowed || value == PrivacyToken.placeholder ? value : custom
    }

    /// An AI service's error outside an event line: `category(detail)#code`, with an error type the
    /// app doesn't know as `custom`.
    static func serviceError(_ summary: SafeErrorSummary) -> String {
        error(summary.description, name: PrivacyEvent.Name.model.rawValue)
    }

    /// `category(detail)#code`, where the detail can be the error type a server sent.
    private static func error(_ value: String, name: String) -> String {
        guard let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")"), open < close else {
            return value
        }
        let category = String(value[..<open])
        let detail = String(value[value.index(after: open)..<close])
        guard canBeAServersWords(category, name: name), !BuiltInNames.errorDetails.contains(detail) else {
            return value
        }
        return category + "(\(custom))" + value[value.index(after: close)...]
    }

    /// The categories an answer from a server gets (`ProviderRejection.summary`,
    /// `SafeErrorSummary.remote`). Any other category's detail is a case or type name in the code.
    private static func canBeAServersWords(_ category: String, name: String) -> Bool {
        switch SafeErrorSummary.Category(rawValue: category) {
        case .badServerResponse, .unauthorized, .forbidden, .notFound, .rateLimited, .serverError, .clientError:
            return true
        case .unknown, nil:
            return name == PrivacyEvent.Name.model.rawValue
        default:
            return false
        }
    }
}

/// Names the app defines itself. Fixed lists only, so nothing a person, company or server named can
/// be in them.
enum BuiltInNames {

    /// Every built-in tool (`OfflineToolPolicyTests` holds the table to the tools' own sources), the
    /// gateway's one tool, and the name a plan is approved under.
    static let tools = Set(OfflineToolPolicy.table.keys).union(["execute", "agent_plan"])

    /// Model ids written into the app: each provider's defaults, the price table, the on-device
    /// catalogues and the templates. A dated or newer id isn't one of them, so it prints as custom.
    static let models: Set<String> = {
        var ids = Set(LLMProvider.allCases.map(\.defaultModel))
        for role in ModelRole.allCases {
            ids.formUnion(LLMProvider.allCases.compactMap { ModelRoleDefaults.model(for: role, provider: $0) })
        }
        ids.formUnion(ModelPricing.defaults.keys)
        ids.formUnion(LocalModelCatalog.entries.map(\.descriptor.id.rawValue))
        ids.formUnion(LocalModelCatalog.bundledGGUFEntries().map(\.descriptor.id.rawValue))
        ids.formUnion(RealtimeProviderCatalog.templates.map(\.model))
        ids.formUnion(RealtimeProviderCatalog.chatTemplates.map(\.model))
        ids.formUnion([OpenAIRealtimeModelRetirement.full, OpenAIRealtimeModelRetirement.mini,
                       "appleOnDevice", "unknown"])
        ids.remove("")
        return ids
    }()

    /// The link actions `privacyAction(for:)` names.
    static let linkActions: Set<String> = ["connect", "disconnect", "ask", "photo", "describe",
                                           "on", "off", "toggle"]

    /// Error types the providers document, and the app's own words for an answer it couldn't use.
    static let errorDetails = Set<String>([
        "http", "unknown", "invalidResponse", "streamInterrupted", "missingAPIKey", "invalidConfiguration",
        "URLError", "NSError", "NSURLError", "redirectMissingLocation", "redirectLoop", "tooManyRedirects",
        "badResponse", "unsupportedTransferEncoding", "unsupportedContentEncoding", "unacceptableMIMEType",
        "responseTooLarge", "truncatedResponse",
        // Anthropic
        "invalid_request_error", "authentication_error", "billing_error", "permission_error",
        "not_found_error", "request_too_large", "rate_limit_error", "timeout_error", "api_error",
        "overloaded_error",
        // OpenAI and services compatible with it
        "invalid_api_key", "insufficient_quota", "rate_limit_exceeded", "model_not_found",
        "context_length_exceeded", "server_error", "requests", "tokens", "unsupported_parameter",
        "unsupported_value", "invalid_value", "missing_required_parameter",
        // Gemini
        "INVALID_ARGUMENT", "FAILED_PRECONDITION", "UNAUTHENTICATED", "PERMISSION_DENIED", "NOT_FOUND",
        "RESOURCE_EXHAUSTED", "CANCELLED", "INTERNAL", "UNAVAILABLE", "DEADLINE_EXCEEDED",
    ]).union(OAuthErrorCode.allCases.map(\.rawValue))
}
