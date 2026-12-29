import Foundation

/// Home Assistant integration via REST API.
/// Three-layer entity resolution:
///   1. LLM picks from real device list (injected into system prompt)
///   2. Fuzzy matching catches near-misses against cached entities
///   3. HA Conversation API fallback — send natural language, let HA figure it out
struct HomeAssistantTool: NativeTool {
    let name = "home_assistant"
    let description = "Control Home Assistant: turn on/off devices, run automations, check sensor states. You can also use 'converse' action to send natural language commands directly to HA's voice assistant."

    var parametersSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "action": ["type": "string", "description": "call_service, get_state, list_entities, run_automation, toggle, or converse"],
                "entity_id": ["type": "string", "description": "Entity ID (e.g. light.living_room, switch.fan). Not needed for converse."],
                "service": ["type": "string", "description": "Service to call (e.g. turn_on, turn_off, toggle). For call_service action."],
                "domain": ["type": "string", "description": "Entity domain filter for list_entities (e.g. light, switch, sensor, automation)"],
                "text": ["type": "string", "description": "Natural language command for converse action (e.g. 'turn on the living room lights')"],
                "data": ["type": "object", "description": "Optional service data for call_service. Only media_content_id, media_content_type, volume_level (0-1) and source are accepted."],
            ],
            "required": ["action"],
        ]
    }

    func execute(args: [String: Any]) async throws -> String {
        switch (args["action"] as? String ?? "").lowercased() {
        case "run_automation": ActivityToolReporting.title("Didn't run a home automation")
        case "get_state", "list_entities", "list": ActivityToolReporting.noRow()
        default: ActivityToolReporting.title("Didn't send a command to your home")
        }
        guard MedicalEgressGuard.allows(.homeAssistantCommand) else { return MedicalEgressRefusal.userMessage }
        guard !Config.homeAssistantURL.isEmpty else {
            return "Home Assistant not configured. Add your HA URL and access token in Settings → Everyday → Home, Music & Messages → Home Assistant."
        }
        guard !Config.homeAssistantToken.isEmpty else {
            return "Home Assistant access token not set. Generate a Long-Lived Access Token in HA → Profile → Security."
        }

        // Refresh entity cache in background
        await HomeAssistantEntityCache.shared.refreshIfNeeded()

        let action = (args["action"] as? String ?? "").lowercased()
        let rawEntityId = args["entity_id"] as? String ?? ""

        // Resolve entity ID via fuzzy matching
        let entityId = await resolveEntityId(rawEntityId, action: action)
        // What was always allowed was the name that was asked for, not whatever it turned out to match.
        if StandingApprovalScope.isActive, !entityId.isEmpty,
           !StandingApprovalPolicy.coversHomeAssistant(entityID: entityId) {
            return StandingApprovalScope.refusal(device: entityId)
        }

        switch action {
        case "converse":
            let text = args["text"] as? String ?? ""
            guard !text.isEmpty else { return "What should I tell Home Assistant?" }
            return await converse(text: text)

        case "toggle":
            guard !entityId.isEmpty else { return "Which entity should I toggle?" }
            return await callServiceWithFallback(
                domain: entityId.split(separator: ".").first.map(String.init) ?? "homeassistant",
                service: "toggle", entityId: entityId, naturalLanguage: "toggle \(friendlyDescription(entityId))")

        case "call_service":
            let service = args["service"] as? String ?? "toggle"
            guard !entityId.isEmpty else { return "Which entity?" }
            let domain = entityId.split(separator: ".").first.map(String.init) ?? "homeassistant"
            // Service data is allowlisted (Plan GS): media keys only, typed and range-checked.
            var data = HomeAssistantServiceData.empty
            if let raw = args["data"] as? [String: Any], !raw.isEmpty {
                switch HomeAssistantServiceData.validated(raw) {
                case .success(let validated): data = validated
                case .failure(let error): return HomeAssistantServiceData.refusal(for: error)
                }
            }
            return await callServiceWithFallback(
                domain: domain, service: service, entityId: entityId, data: data,
                naturalLanguage: "\(service.replacingOccurrences(of: "_", with: " ")) \(friendlyDescription(entityId))")

        case "get_state":
            guard !entityId.isEmpty else { return "Which entity should I check?" }
            return await getState(entityId: entityId)

        case "list_entities", "list":
            let domain = args["domain"] as? String
            return await listEntities(domain: domain)

        case "run_automation":
            guard !entityId.isEmpty else { return "Which automation should I run?" }
            return await callServiceWithFallback(
                domain: "automation", service: "trigger", entityId: entityId,
                naturalLanguage: "run automation \(friendlyDescription(entityId))")

        default:
            return "Unknown action '\(action)'. Use: toggle, call_service, get_state, list_entities, run_automation, or converse."
        }
    }

    /// Plan LC §6: run one of the wearer's Home Assistant quick actions pressed on the lens
    /// (`HomeFavouriteRunner`). The guards `execute` applies — Medical egress, the configured URL and
    /// token, Plan GS's service-data allowlist — and no Conversation fallback, so the answer is a
    /// plain yes or no: no when the call failed, or when the device was read back and had not changed.
    /// The confirmation floor is the caller's (it asks before calling this).
    func runFavourite(domain: String, service: String, entityId: String, data raw: [String: Any]) async -> Bool {
        guard MedicalEgressGuard.allows(.homeAssistantCommand),
              !Config.homeAssistantURL.isEmpty, !Config.homeAssistantToken.isEmpty else { return false }
        var data = HomeAssistantServiceData.empty
        if !raw.isEmpty {
            guard case .success(let validated) = HomeAssistantServiceData.validated(raw) else { return false }
            data = validated
        }
        switch await callService(domain: domain, service: service, entityId: entityId, data: data) {
        case .sent(.notChanged), .failed: return false
        case .sent(.confirmed), .sent(.unconfirmed): return true
        }
    }

    // MARK: - Entity Resolution

    private func resolveEntityId(_ raw: String, action: String) async -> String {
        guard !raw.isEmpty else { return "" }

        let cache = HomeAssistantEntityCache.shared
        let all = await cache.allEntities()

        if all.contains(where: { $0.entityId == raw }) {
            return raw
        }

        let preferDomain: String? = {
            if raw.contains(".") {
                return String(raw.split(separator: ".").first ?? "")
            }
            return nil
        }()

        if let matched = await cache.fuzzyMatch(raw, preferDomain: preferDomain) {
            // Entity ids name a room and a device in someone's house — regulated class. Hashing
            // would not anonymise a dictionary that small, so only the match kind is recorded.
            PrivacyLog.homeEntityResolved(.fuzzy)
            return matched
        }

        return raw
    }

    /// Convert entity_id to a human-readable description for conversation fallback.
    private func friendlyDescription(_ entityId: String) -> String {
        entityId
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: ".")
            .last
            .map(String.init) ?? entityId
    }

    // MARK: - Conversation API

    /// Send natural language to HA's Conversation API.
    /// HA's Assist pipeline handles intent matching and entity resolution.
    private func converse(text: String) async -> String {
        let url = "\(Config.homeAssistantURL)/api/conversation/process"
        let body: [String: Any] = ["text": text, "language": "en"]

        do {
            let data = try await haRequest(url: url, method: "POST", body: body)
            // The home took the words. What it did with them is only its own reply.
            ActivityToolReporting.title("Sent a command to your home")
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let response = json["response"] as? [String: Any],
               let speech = response["speech"] as? [String: Any],
               let plain = speech["plain"] as? [String: Any],
               let reply = plain["speech"] as? String {
                // The command and the reply are both spoken content: sizes only.
                PrivacyLog.homeOperation(.converse, success: true, replyCharacters: reply.count)
                // Plan LA: Home Assistant's own words about what it did are not a confirmed state.
                ActionCompletionReport.record(.partial(reason: .unverified))
                return reply
            }
            return "Home Assistant processed the command but gave no response."
        } catch {
            PrivacyLog.homeOperation(.converse, success: false)
            return "Home Assistant conversation error: \(error.localizedDescription)"
        }
    }

    // MARK: - API Calls with Fallback

    /// Try direct service call first; on failure, fall back to Conversation API.
    private func callServiceWithFallback(domain: String, service: String, entityId: String,
                                         data: HomeAssistantServiceData = .empty,
                                         naturalLanguage: String) async -> String {
        switch await callService(domain: domain, service: service, entityId: entityId, data: data) {
        case .sent(let landing):
            // A device that did not change is reported, never sent the command a second time here.
            return landing.reply(service: service, entityId: entityId)
        case .failed(let message):
            // Handed over as words, the home picks the device itself. That is not what was allowed.
            guard !StandingApprovalScope.isActive else { return message }
            PrivacyLog.homeFallback(.callService)
            let conversationResult = await converse(text: naturalLanguage)
            // If conversation API also failed, return the original error
            if conversationResult.contains("error") || conversationResult.contains("Error") {
                return message
            }
            return conversationResult
        }
    }

    /// How a service call went: Home Assistant took it, or the request itself failed.
    private enum ServiceCall {
        case sent(HomeAssistantLanding)
        case failed(String)
    }

    private func callService(domain: String, service: String, entityId: String,
                             data: HomeAssistantServiceData = .empty) async -> ServiceCall {
        let url = "\(Config.homeAssistantURL)/api/services/\(domain)/\(service)"
        let body = data.body(entityId: entityId)

        do {
            let response = try await haRequest(url: url, method: "POST", body: body)
            PrivacyLog.homeOperation(.callService, success: true)
            ActivityToolReporting.title(domain == "automation" && service == "trigger"
                                        ? "Asked your home to run an automation" : "Sent a command to your home")
            // Plan LA: done only when Home Assistant says the entity is now in the state asked for,
            // in its answer to the call or when the entity is read back.
            var landing = HomeAssistantLanding.unconfirmed
            if case .done(let summary) = HomeAssistantCompletion.completion(
                service: service, entityId: entityId, responseBody: response) {
                landing = .confirmed(summary: summary)
            } else if let wanted = HomeAssistantLanding.stateToReadBack(service: service, entityId: entityId) {
                landing = await readBack(entityId: entityId, wanted: wanted)
            }
            ActionCompletionReport.record(landing.completion)
            return .sent(landing)
        } catch {
            PrivacyLog.homeOperation(.callService, success: false)
            return .failed("Home Assistant error: \(error.localizedDescription)")
        }
    }

    /// Reads the entity until it is in the state asked for, or the waits run out. The list of changed
    /// states that answers a call is empty both when the device was already there and when it never
    /// moved (switched off at the wall, out of range), and only the entity's own state tells them apart.
    private func readBack(entityId: String, wanted: String) async -> HomeAssistantLanding {
        var landing = HomeAssistantLanding.unconfirmed
        for wait in HomeAssistantLanding.readBackWaits {
            try? await Task.sleep(for: wait)
            guard let body = try? await haRequest(url: "\(Config.homeAssistantURL)/api/states/\(entityId)",
                                                  method: "GET", timeout: 5) else { return landing }
            landing = HomeAssistantLanding.reading(body, entityId: entityId, wanted: wanted)
            if case .confirmed = landing { return landing }
        }
        return landing
    }

    private func getState(entityId: String) async -> String {
        let url = "\(Config.homeAssistantURL)/api/states/\(entityId)"

        do {
            let data = try await haRequest(url: url, method: "GET")
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let state = json["state"] as? String ?? "unknown"
                let friendlyName = (json["attributes"] as? [String: Any])?["friendly_name"] as? String ?? entityId
                return "\(friendlyName) is \(state)."
            }
            return "Couldn't parse state for \(entityId)."
        } catch {
            return "Error getting state: \(error.localizedDescription)"
        }
    }

    private func listEntities(domain: String?) async -> String {
        let cache = HomeAssistantEntityCache.shared
        let cached = await cache.allEntities(domain: domain)

        if !cached.isEmpty {
            let names = cached.prefix(30).map { "\($0.friendlyName) (\($0.entityId)): \($0.state)" }
            return "\(cached.count) entities\(domain != nil ? " (\(domain!))" : ""): \(names.joined(separator: ". "))"
        }

        let url = "\(Config.homeAssistantURL)/api/states"

        do {
            let data = try await haRequest(url: url, method: "GET")
            guard let states = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return "Couldn't parse entity list."
            }

            let filtered = domain != nil
                ? states.filter { ($0["entity_id"] as? String ?? "").hasPrefix("\(domain!).") }
                : states

            let names = filtered.prefix(20).compactMap { entity -> String? in
                let id = entity["entity_id"] as? String ?? ""
                let state = entity["state"] as? String ?? ""
                let friendly = (entity["attributes"] as? [String: Any])?["friendly_name"] as? String
                return "\(friendly ?? id): \(state)"
            }

            if names.isEmpty { return "No entities found\(domain != nil ? " for domain '\(domain!)'" : "")." }
            return "\(filtered.count) entities\(domain != nil ? " (\(domain!))" : ""): \(names.joined(separator: ". "))"
        } catch {
            return "Error listing entities: \(error.localizedDescription)"
        }
    }

    private func haRequest(url: String, method: String, body: [String: Any]? = nil,
                           timeout: TimeInterval = 15) async throws -> Data {
        // Home Assistant is one of the documented local-network exceptions, so the private-address
        // and cleartext rules relax here — but only here, and only for a private destination.
        let requestURL = try EndpointPolicy.requireOpenable(url, for: .homeAssistantCommand)
        var request = URLRequest(url: requestURL)
        request.httpMethod = method
        request.setValue("Bearer \(Config.homeAssistantToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: config)
        let (data, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode >= 400 {
            // The body is the home's own state — status class only.
            PrivacyLog.requestFailed(.homeAssistant, .http(status: httpResponse.statusCode))
            throw URLError(.badServerResponse)
        }
        return data
    }
}

/// Whether a Home Assistant service call is known to have landed (Plan LA §1). Pure.
///
/// `POST /api/services/<domain>/<service>` answers with the states that changed while the service
/// ran. A call is done only when that list holds the entity in the state the service asks for —
/// `turn_on` → "on", `turn_off` → "off", `toggle` → either, `lock` → "locked" is left out on
/// purpose: a lock reports "locking" first, and a door is not a thing to be quiet about. Anything
/// else (an empty list, another state, an automation, a scene, a speaker command) is sent but not
/// confirmed: `.partial(.unverified)`, and spoken.
enum HomeAssistantCompletion {
    /// The kinds of device whose "on" or "off" is the whole answer.
    static let confirmableDomains: Set<String> = ["light", "switch", "fan", "input_boolean"]

    /// The device's own name in Home Assistant, else one made from its entity id.
    static func name(of entry: [String: Any], entityId: String) -> String {
        ((entry["attributes"] as? [String: Any])?["friendly_name"] as? String)
            ?? entityId.split(separator: ".").last.map { $0.replacingOccurrences(of: "_", with: " ") }
            ?? entityId
    }

    static func completion(service: String, entityId: String, responseBody: Data) -> ActionCompletion {
        guard let states = try? JSONSerialization.jsonObject(with: responseBody) as? [[String: Any]],
              let entry = states.first(where: { ($0["entity_id"] as? String) == entityId }),
              let state = (entry["state"] as? String)?.lowercased() else {
            return .partial(reason: .unverified)
        }
        let domain = entityId.split(separator: ".").first.map(String.init) ?? ""
        guard confirmableDomains.contains(domain) else {
            return .partial(reason: .unverified)
        }
        let expected: Set<String>
        switch service.lowercased() {
        case "turn_on": expected = ["on"]
        case "turn_off": expected = ["off"]
        case "toggle": expected = ["on", "off"]
        default: return .partial(reason: .unverified)
        }
        guard expected.contains(state) else { return .partial(reason: .unverified) }
        return .done(summary: "\(name(of: entry, entityId: entityId)) \(state)")
    }
}

/// What is known about a device after Home Assistant took a command for it. Pure.
enum HomeAssistantLanding: Equatable {
    /// Home Assistant says the device is in the state asked for.
    case confirmed(summary: String)
    /// The device was read back and is in some other state ("on", "unavailable").
    case notChanged(name: String, state: String)
    /// The command was taken and nothing says what came of it.
    case unconfirmed

    /// Before each reading: most devices report within the first, a slow one by the second.
    static let readBackWaits: [Duration] = [.milliseconds(300), .milliseconds(1500)]

    /// The state to look for after a call that did not confirm itself, or nil when reading the
    /// entity could not settle it. A toggle is nil: either state could be the old one. The kinds of
    /// device are `HomeAssistantCompletion`'s, so a lock is still never vouched for.
    static func stateToReadBack(service: String, entityId: String) -> String? {
        let domain = entityId.split(separator: ".").first.map(String.init) ?? ""
        guard HomeAssistantCompletion.confirmableDomains.contains(domain) else { return nil }
        switch service.lowercased() {
        case "turn_on": return "on"
        case "turn_off": return "off"
        default: return nil
        }
    }

    /// Reads the answer to `GET /api/states/<entity>`.
    static func reading(_ body: Data, entityId: String, wanted: String) -> HomeAssistantLanding {
        guard let entry = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let state = (entry["state"] as? String)?.lowercased() else { return .unconfirmed }
        let name = HomeAssistantCompletion.name(of: entry, entityId: entityId)
        return state == wanted ? .confirmed(summary: "\(name) \(state)") : .notChanged(name: name, state: state)
    }

    var completion: ActionCompletion {
        switch self {
        case .confirmed(let summary): return .done(summary: summary)
        case .notChanged, .unconfirmed: return .partial(reason: .unverified)
        }
    }

    /// What the model is told.
    func reply(service: String, entityId: String) -> String {
        switch self {
        case .confirmed(let summary):
            return "Done — \(summary)."
        case .notChanged(let name, let state):
            return "Home Assistant took the command, but \(name) did not change: it reads \(state). "
                + "Tell the user that. Do not say it is done, and do not send it again unless they ask."
        case .unconfirmed:
            return "Sent \(service) to \(entityId.replacingOccurrences(of: "_", with: " ")). Home Assistant took it "
                + "but has not confirmed the result, so say it was sent, not that it is done."
        }
    }
}
