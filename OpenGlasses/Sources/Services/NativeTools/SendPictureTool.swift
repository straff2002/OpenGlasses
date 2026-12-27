import Foundation

/// "Send this to Claude": one picture of what the wearer is looking at, to an agent of their own
/// (Plan OB). Faces are blurred whatever the setting, and nothing goes when they can't be.
///
/// Offered only while some agent may see pictures. The wearer is asked before each one
/// (`ToolEffectClassifier.messagingTools`), and hears where it is going.
@MainActor
final class SendPictureTool: NativeTool, ConditionallyOfferedTool {
    nonisolated static let toolName = "send_picture"

    let name = SendPictureTool.toolName
    var description: String {
        let names = sender()?.destinations.map(\.name) ?? []
        return """
        Send one picture of what the user is looking at, from the camera (\(GlassesSupportPolicy.toolCameraSource)), \
        to one of the user's own AI agents. Use only when they ask to send or show a picture to an agent, \
        such as 'send this to \(names.first ?? "Claude")' or 'show \(names.first ?? "Claude") this screen'. \
        \(names.isEmpty ? "" : "It can go to: \(names.joined(separator: ", ")). ")\
        The agent sees it when the user next asks that agent about it: it does not answer here. \
        To answer a question about the view yourself, use capture_photo instead.
        """
    }
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "to": ["type": "string", "description": "Which agent, by the name the user gave it. Leave out if they named none."],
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
            return "Nothing was sent. No agent may see pictures yet. The user can allow it in Settings, Agentic Features, Your agents: "
                + "choose the agent, then set 'See pictures you send it' to Always."
        }
        let destination: PictureDestination
        switch PictureDestinationMatch.find(args["to"] as? String, in: sender.destinations) {
        case .one(let found): destination = found
        case .ask(let several):
            return "Nothing was sent. Ask the user which one they mean: \(several.map(\.name).joined(separator: ", "))."
        case .none:
            return "Nothing was sent. There is no agent by that name that may see pictures. "
                + "These may: \(sender.destinations.map(\.name).joined(separator: ", "))."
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
        if sent == .sent { ActivityToolReporting.title("Sent a picture to your agent") }
        return Self.reply(sent, name: destination.name)
    }

    static func reply(_ result: PictureSendResult, name: String) -> String {
        switch result {
        case .sent:
            return "The picture was sent to \(name), with any faces blurred. \(name) sees it when the user asks it to look, "
                + "for example 'look at the picture I sent'. It is kept for a day, or until the next one."
        case .notAllowed: return "Nothing was sent. \(name) may not see pictures now."
        case .nobodyThere: return "Nothing was sent. \(name) isn't signed in. The user can sign it in again in Settings, Agentic Features, Your agents."
        case .paused: return "Nothing was sent. The user's subscription has ended, so their agents are paused."
        case .unreachable: return "The picture may not have been sent: there was no answer. The user can try again."
        case .refused: return "Nothing was sent. The relay didn't take the picture. The user can try again in a moment."
        }
    }
}
