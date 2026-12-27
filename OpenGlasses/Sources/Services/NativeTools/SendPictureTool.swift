import Foundation

/// "Send this to Claude": one picture of what the wearer is looking at, to an agent of their own
/// (Plan OB) or to a computer of theirs, where a coding agent can look at it (Plan IC). Faces are blurred whatever the setting, and nothing goes when they can't be.
///
/// Offered only while there is somewhere to send one. The wearer is asked before each one
/// (`ToolEffectClassifier.messagingTools`), and hears where it is going.
@MainActor
final class SendPictureTool: NativeTool, ConditionallyOfferedTool {
    nonisolated static let toolName = "send_picture"

    let name = SendPictureTool.toolName
    var description: String {
        let names = sender()?.destinations.map(\.name) ?? []
        return """
        Send one picture of what the user is looking at, from the camera (\(GlassesSupportPolicy.toolCameraSource)), \
        to one of the user's own AI agents or their own computer. Use only when they ask to send or show a picture to one, \
        such as 'send this to \(names.first ?? "Claude")' or 'show \(names.first ?? "Claude") this screen'. \
        \(names.isEmpty ? "" : "It can go to: \(names.joined(separator: ", ")). ")\
        The agent sees it when the user next asks that agent about it: it does not answer here. \
        To answer a question about the view yourself, use capture_photo instead.
        """
    }
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "to": ["type": "string", "description": "Which agent or computer, by its name. 'My computer' is fine when there is one computer. Leave out if they named none."],
            "note": ["type": "string", "description": "What the user said about the picture or wants done with it, in their words. Leave out if they said nothing."],
        ],
        "required": [] as [String],
    ]
    var egressProfile: NativeEgressProfile? { .pictureNote }

    private let cameraService: any FilteredStillProviding
    private let sender: @MainActor () -> (any PictureSending)?
    private let now: () -> Date

    init(cameraService: any FilteredStillProviding, sender: @escaping @MainActor () -> (any PictureSending)?,
         now: @escaping () -> Date = Date.init) {
        self.cameraService = cameraService
        self.sender = sender
        self.now = now
    }

    var isOfferedNow: Bool { sender()?.destinations.isEmpty == false }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't send a picture")
        guard let sender = sender(), !sender.destinations.isEmpty else {
            return "Nothing was sent. There is nowhere to send a picture yet. In Settings, Agentic Features, the user can open Your agents, "
                + "choose one and set 'See pictures you send it' to Always, or open Your computer and add one."
        }
        let destination: PictureDestination
        switch PictureDestinationMatch.find(args["to"] as? String, in: sender.destinations) {
        case .one(let found): destination = found
        case .ask(let several):
            return "Nothing was sent. Ask the user which one they mean: \(several.map(\.name).joined(separator: ", "))."
        case .none:
            return "Nothing was sent. No agent or computer by that name can get a picture. "
                + "These can: \(sender.destinations.map(\.name).joined(separator: ", "))."
        }

        // A fresh photo, not the last frame: small print on a screen is what this is for.
        var result = await cameraService.filteredStill(for: .agentPicture, source: .photoOnly)
        if result.unavailableReason?.mayFallBackToCapture == true {
            result = await cameraService.filteredStill(for: .agentPicture, source: .cachedFrameOnly)
        }
        guard let still = result.still else {
            if let reason = result.unavailableReason, !reason.mayFallBackToCapture {
                return "Nothing was sent. Faces in the picture couldn't be blurred just now, and a picture never goes to an agent without that. "
                    + "It works with Avenkin open and the phone unlocked."
            }
            return CameraRefusalReply.reply("Nothing was sent. The camera gave no picture.",
                                            refusal: await cameraService.cameraRefusalNotice())
        }
        guard let picture = OutgoingPicture(still: still, note: args["note"] as? String, sentAt: now()) else {
            return "Nothing was sent. The picture couldn't be prepared. The user can try again."
        }
        let sent = await sender.send(picture, to: destination)
        if sent == .sent {
            if destination.isComputer { ActivityToolReporting.title("Sent a picture to your computer") }
            else { ActivityToolReporting.title("Sent a picture to your agent") }
        }
        return Self.reply(sent, to: destination)
    }

    static func reply(_ result: PictureSendResult, to destination: PictureDestination) -> String {
        let name = destination.name
        return destination.isComputer ? computerReply(result, name) : agentReply(result, name)
    }

    private static func computerReply(_ result: PictureSendResult, _ name: String) -> String {
        switch result {
        case .sent:
            return "The picture was sent to \(name), with any faces blurred. An agent on that computer sees it when the user asks it to look, "
                + "for example 'look at the picture from my glasses'. It is kept there for a day."
        case .notAllowed: return "Nothing was sent. Pictures can't go to \(name) now."
        case .pairAgain:
            return "Nothing was sent. The computer that answered doesn't know this phone. The user can pair it again in Settings, Agentic Features, Your computer."
        case .unreachable, .nobodyThere, .paused:
            return "The picture may not have been sent: there was no answer from \(name). Avenkin Desk has to be running on it, on the same network as the phone."
        case .refused: return "Nothing was sent. \(name) didn't keep the picture. The user can try again in a moment."
        }
    }

    private static func agentReply(_ result: PictureSendResult, _ name: String) -> String {
        switch result {
        case .sent:
            return "The picture was sent to \(name), with any faces blurred. \(name) sees it when the user asks it to look, "
                + "for example 'look at the picture I sent'. It is kept for a day, or until the next one."
        case .notAllowed: return "Nothing was sent. \(name) may not see pictures now."
        case .nobodyThere: return "Nothing was sent. \(name) isn't signed in. The user can sign it in again in Settings, Agentic Features, Your agents."
        case .paused: return "Nothing was sent. The user's subscription has ended, so their agents are paused."
        case .unreachable: return "The picture may not have been sent: there was no answer. The user can try again."
        case .refused, .pairAgain: return "Nothing was sent. The relay didn't take the picture. The user can try again in a moment."
        }
    }
}
