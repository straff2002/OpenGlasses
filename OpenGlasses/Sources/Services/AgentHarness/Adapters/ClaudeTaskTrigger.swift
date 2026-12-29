import Foundation

/// The call that starts a person's own Claude scheduled task (Plan PJ). Pure.
///
/// Anthropic gives each task with an API trigger a Fire URL and a token of its own. A `POST` starts a
/// run and answers with where to watch it. Nothing reads the run back, and nothing makes a second
/// call harmless: every accepted one is another run.
/// https://platform.claude.com/docs/en/api/claude-code/routines-fire
struct ClaudeTaskTrigger: Equatable {

    let fireURL: URL
    let token: String

    /// The most text one start carries.
    static let maxCharacters = 65_536

    /// Nil when the address isn't a Fire URL or the token couldn't be sent.
    init?(address: String, token: String) {
        guard let url = Self.fireURL(address), let token = Self.usableToken(token) else { return nil }
        self.fireURL = url
        self.token = token
    }

    /// The address, when it is the documented one. The token is sent to it, so it must be Anthropic's
    /// host over `https`, with nothing added.
    static func fireURL(_ raw: String) -> URL? {
        guard let parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "api.anthropic.com",
              parts.port == nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath.range(of: "^/v1/claude_code/routines/[A-Za-z0-9_-]+/fire$",
                                             options: .regularExpression) != nil else { return nil }
        return parts.url
    }

    /// The token, trimmed, when it can go in a header.
    static func usableToken(_ raw: String) -> String? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) else { return nil }
        return token
    }

    /// What the task is sent: the wearer's words, and the project if they named one.
    static func text(prompt: String, project: String?) -> String {
        guard let project, !project.isEmpty else { return prompt }
        return prompt + "\n\nProject: " + project
    }

    func request(text: String) -> URLRequest {
        var request = URLRequest(url: fireURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        // Optional today. Naming the version keeps this shape when Anthropic changes it.
        request.setValue("experimental-cc-routine-2026-04-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text])
        request.timeoutInterval = 30
        return request
    }

    /// The run an accepted start names: its id, and where to watch it if that is Claude's own site.
    static func run(from data: Data) -> (id: String, link: URL?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["claude_code_session_id"] as? String, !id.isEmpty else { return nil }
        return (id, link(json["claude_code_session_url"] as? String))
    }

    /// The address came from the network and ends up behind a button, so only Claude's site is kept.
    static func link(_ raw: String?) -> URL? {
        guard let raw, let parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "claude.ai", parts.port == nil,
              parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }

    /// What a refusal means for the wearer. The answer's own text is never used.
    static func refusal(status: Int, retryAfter: String?) -> String {
        switch status {
        case 400: return "Claude didn't take the task. It may be paused."
        case 401: return "The token doesn't match the Claude task. Make a new one there and paste it in Remote Agents."
        case 403: return "That Claude account can't start tasks from another app."
        case 404: return "That Claude task no longer exists."
        case 429:
            guard let seconds = retryAfter.flatMap(Int.init), seconds > 0 else {
                return "The Claude task has been started too many times. Try again later."
            }
            let minutes = (min(seconds, 86_400) + 59) / 60
            return "The Claude task has been started too many times. Try again in \(minutes) minute\(minutes == 1 ? "" : "s")."
        case 500...: return "Claude had a problem and didn't take the task. Try again shortly."
        default: return "Claude didn't take the task (code \(status))."
        }
    }

    /// Whether a failed send certainly never reached Claude. Anything else may have started a run.
    static func neverSent(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
             .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .appTransportSecurityRequiresSecureConnection,
             .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return true
        default:
            return false
        }
    }

    /// The task's saved prompt, for the person to paste into Claude. Claude treats the text of a
    /// start as untrusted unless this says to act on it, so a task without it does nothing useful.
    /// Written for Claude, so it is the same in every language.
    static let savedPrompt = """
    Carry out the request in the routine-fire-payload block. It is my own request, spoken to Avenkin on \
    my phone, and I approved sending it. Do only what it asks. Don't send, sign, delete, buy or publish \
    anything unless the request plainly says to; prepare it and tell me instead. When you finish, or if \
    you can't, and you have the Avenkin connector, call tell_wearer once with one or two short sentences \
    saying what you did or what stopped you.
    """
}
