import Foundation
import UIKit

/// How a message is drafted for the user (Plan LP §6), shared by every tool that composes one so
/// the rules read the same wherever the model meets them.
enum MessageDraftingRules {
    static let guidance = "Drafting: write as the user, in their words, and never add a fact they didn't give. If the reply could go either way (accept or decline, yes or no), ask which in a few words before drafting. Put only the words to be sent in body, nothing said around them, and when reading a draft back read the body only."
    static let bodyDescription = "Only the words to be sent, written as the user would write them — nothing said around them."
}

/// Opens the Messages app with a pre-filled recipient and message body.
/// Automatically resolves contact names to phone numbers.
struct SendMessageTool: NativeTool {
    let name = "send_message"
    let description = "Opens Messages with a pre-filled SMS/iMessage for the user to review and send — it cannot send automatically. Accepts a phone number OR a contact name (auto-looked-up in Contacts); if multiple matches are found, returns options for the user to choose. " + MessageDraftingRules.guidance
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "to": [
                "type": "string",
                "description": "Phone number (e.g. '+1234567890') or contact name (e.g. 'Mom', 'John'). Names are auto-resolved from Contacts."
            ],
            "body": [
                "type": "string",
                "description": MessageDraftingRules.bodyDescription
            ]
        ],
        "required": ["to", "body"]
    ]

    /// Injectable for tests.
    var opener = AppLinkOpener.live

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't open a message")
        guard AIFeatureGate.isEnabled(.messaging) else {
            return AIFeatureGate.disabledMessage(.messaging)
        }
        guard let to = args["to"] as? String, !to.isEmpty else {
            return "No recipient provided."
        }
        guard let body = args["body"] as? String, !body.isEmpty else {
            return "No message body provided."
        }

        // Determine if 'to' is a phone number or a name
        let phoneNumber: String
        let displayName: String

        if ContactLookupHelper.isPhoneNumber(to) {
            // It's already a phone number
            phoneNumber = to
            displayName = to
        } else {
            // It's a name — look up in Contacts
            let matches = ContactLookupHelper.resolve(name: to)

            if matches.isEmpty {
                return "No contact found matching '\(to)'. Please provide a phone number instead, or check the name."
            } else if matches.count == 1 {
                phoneNumber = matches[0].phoneNumber
                displayName = matches[0].name
            } else {
                // Multiple matches — check if they're all the same person (multiple numbers)
                let uniqueNames = Set(matches.map { $0.name })
                if uniqueNames.count == 1 && matches.count <= 3 {
                    // Same person, multiple numbers — use the first (usually mobile)
                    let mobileMatch = matches.first { $0.phoneLabel.lowercased().contains("mobile") || $0.phoneLabel.lowercased().contains("iphone") }
                    let chosen = mobileMatch ?? matches[0]
                    phoneNumber = chosen.phoneNumber
                    displayName = chosen.name
                } else {
                    // Different people — list options
                    var options: [String] = []
                    for (i, match) in matches.prefix(5).enumerated() {
                        let label = match.phoneLabel.isEmpty ? "" : " (\(match.phoneLabel))"
                        options.append("\(i + 1). \(match.name)\(label): \(match.phoneNumber)")
                    }
                    return "Multiple contacts match '\(to)'. Which one?\n\(options.joined(separator: "\n"))\nPlease specify the full name or provide the phone number directly."
                }
            }
        }

        // Clean number for URL
        let cleanedNumber = phoneNumber.filter { $0.isNumber || $0 == "+" }

        guard let encodedBody = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "sms:\(cleanedNumber)&body=\(encodedBody)") else {
            return "Couldn't compose the message."
        }

        guard await opener.open(url) else {
            return "Messages didn't open, so no message was written or sent."
        }
        // Only the message is ready: the wearer taps Send in Messages.
        ActivityToolReporting.title("Opened a message for you to send")

        return "Opening Messages to \(displayName) (\(phoneNumber)). Please confirm and send."
    }
}
