import Foundation

/// How readily GPT-Live replies during a pause in the wearer's speech. Fixed when a session starts.
enum GPTLiveEagerness: String, Sendable {
    case low, medium, high
}

/// One message of the text history a session starts with.
struct GPTLiveHistoryMessage: Equatable, Sendable {
    enum Role: String, Sendable { case developer, user, assistant }
    let role: Role
    let text: String

    var json: [String: Any] {
        let part: [String: Any] = ["type": role == .assistant ? "output_text" : "input_text", "text": text]
        return ["type": "message", "role": role.rawValue, "content": [part]]
    }
}

/// The `POST /v1/live/sessions` that creates a session and carries the SDP offer (Plan OQ).
struct GPTLiveSessionRequest {
    static let endpoint = "https://api.openai.com/v1/live/sessions"
    /// The model OpenAI's guides start with for delegated work.
    static let defaultBackendModel = "gpt-6-luna"

    /// Who does the lookups and tool calls the Live model hands over.
    enum Delegation {
        /// OpenAI runs a Responses model with our function tools.
        case responses(model: String, instructions: String, tools: [[String: Any]])
        /// The app is told of the delegation and does the work itself.
        case client(acknowledgementDelayMs: Int?)
    }

    /// Pauses inference while nobody speaks. Only speech wakes it.
    struct Standby: Equatable, Sendable {
        let idleTimeoutSeconds: Int
        init(idleTimeoutSeconds: Int) {
            self.idleTimeoutSeconds = min(max(idleTimeoutSeconds, 5), 60)
        }
    }

    var apiKey: String
    var model: String
    var instructions: String
    var history: [GPTLiveHistoryMessage] = []
    var voice: String = ""
    var eagerness: GPTLiveEagerness = .medium
    var delegation: Delegation = .client(acknowledgementDelayMs: nil)
    var standby: Standby?

    /// `store` is always false, and no `safety_identifier` or `audio.format` is ever sent.
    func body(sdp: String) -> [String: Any] {
        var session: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "instructions": instructions,
            "store": false,
            "delegation": delegationJSON,
        ]
        if !history.isEmpty { session["input"] = history.map(\.json) }
        let voice = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        if !voice.isEmpty { session["audio"] = ["output": ["voice": voice]] }
        if eagerness != .medium { session["speech_eagerness"] = eagerness.rawValue }
        if let standby {
            let wake: [String: Any] = ["type": "speech", "vad_threshold": 0.5]
            session["wake_policy"] = wake
            session["idle_timeout_s"] = standby.idleTimeoutSeconds
        }
        let transport: [String: Any] = ["type": "webrtc", "sdp": sdp]
        return ["session": session, "transport": transport]
    }

    func bodyData(sdp: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: body(sdp: sdp), options: [.sortedKeys])
    }

    func urlRequest(sdp: String, build: EndpointPolicy.BuildFlavor = .current) throws -> URLRequest {
        var request = try Self.validatedRequest(apiKey: apiKey, model: model, build: build)
        request.httpBody = try bodyData(sdp: sdp)
        return request
    }

    /// The request without its body. A saved endpoint other than OpenAI's own is refused, so the
    /// key can only go to `api.openai.com`. Errors never carry the key or the address.
    static func validatedRequest(endpoint: String = Self.endpoint, apiKey: String, model: String,
                                 build: EndpointPolicy.BuildFlavor = .current) throws -> URLRequest {
        guard endpoint.trimmingCharacters(in: .whitespacesAndNewlines) == Self.endpoint,
              let url = URL(string: Self.endpoint),
              case .success = EndpointPolicy.validate(url: url, for: .openAILiveSession, build: build) else {
            throw RealtimeConnectionConfiguration.ValidationError.invalidEndpoint
        }
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RealtimeConnectionConfiguration.ValidationError.missingModel
        }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw RealtimeConnectionConfiguration.ValidationError.missingAPIKey
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// The app's tool declarations (OpenAI Realtime shape) as Responses function tools. Anything
    /// that is not a named function is left out: no hosted tool is ever declared.
    static func responsesTools(from declarations: [[String: Any]]) -> [[String: Any]] {
        declarations.compactMap { declaration in
            if let type = declaration["type"] as? String, type != "function" { return nil }
            guard let name = declaration["name"] as? String, !name.isEmpty else { return nil }
            let noParameters: [String: Any] = ["type": "object", "properties": [String: Any]()]
            let parameters = declaration["parameters"] as? [String: Any]
            return ["type": "function", "name": name,
                    "description": declaration["description"] as? String ?? "",
                    "parameters": parameters ?? noParameters]
        }
    }

    private var delegationJSON: [String: Any] {
        switch delegation {
        case .responses(let model, let instructions, let tools):
            var responses: [String: Any] = ["model": model, "instructions": instructions]
            // OpenAI refuses a tool choice with nothing to choose from.
            if !tools.isEmpty {
                responses["tools"] = tools
                responses["tool_choice"] = "auto"
                responses["parallel_tool_calls"] = true
            }
            return ["type": "responses", "responses": responses]
        case .client(let delay):
            var client: [String: Any] = ["type": "client"]
            if let delay { client["acknowledgement_delay_ms"] = min(max(delay, 0), 800) }
            return client
        }
    }
}
