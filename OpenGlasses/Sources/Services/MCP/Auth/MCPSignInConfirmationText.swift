import Foundation

/// The sentences of the screen that asks before a sign-in page opens, in the order they stand
/// (Plan OY P2). The hosts are as the app read them. The server's own words are only ever inside a
/// sentence that says whose words they are.
struct MCPSignInConfirmationText: Equatable, Sendable {
    let lines: [String]
    /// The hosts in the lines, for a screen that sets them apart.
    let hosts: [String]

    init(_ question: MCPSignInConfirmation) {
        let host = question.serverHost, signInHost = question.signInHost
        // The label is the wearer's own text. A line break or a hidden character in it must not
        // change how the rest of the screen reads.
        let label = MCPServerWords.line(question.serverLabel) ?? host

        var lines = [
            String(localized: "\(label) (\(host)) asks you to sign in at \(signInHost).",
                   comment: "Asked before a sign-in page opens. The first value is the server's name, the second its host, such as mcp.example.com, the third the host of the sign-in page."),
        ]
        if question.isDifferentSite {
            lines.append(String(localized: "That is a different site from the server.",
                                comment: "Follows 'Notes (mcp.example.com) asks you to sign in at login.example.net.'"))
        }
        lines.append(String(localized: "If you sign in, \(label) (\(host)) gets access to your account at \(signInHost).",
                            comment: "What signing in means. The first value is the server's name, the second its host, the third the host of the sign-in page."))
        if question.requestedScopes.isEmpty {
            lines.append(String(localized: "The server does not name the access it asks for.",
                                comment: "Shown before signing in to a tool server that does not say what it wants permission for."))
        } else {
            let names = question.requestedScopes.joined(separator: ", ")
            lines.append(String(localized: "It asks for this access, in the server's words: \(names).",
                                comment: "Shown before signing in to a tool server. %@ is a list of technical names, such as read, write."))
        }
        if let itself = question.serverCallsItself {
            lines.append(String(localized: "The server calls itself: \(itself)",
                                comment: "Shown before signing in to a tool server. %@ is a name the server gives itself, which the app has not checked."))
        }
        lines.append(String(localized: "The page opens in the system sign-in sheet, which shows the page's address. Avenkin cannot see what you type there.",
                            comment: "Shown before signing in to a tool server."))
        self.lines = lines
        hosts = host == signInHost ? [host] : [host, signInHost]
    }
}
