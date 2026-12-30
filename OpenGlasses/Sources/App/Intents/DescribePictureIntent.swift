import AppIntents
import UniformTypeIdentifiers

/// "Describe Picture with Avenkin": the end of the Avenkin Describe Screenshot Shortcut, which starts
/// when the wearer takes a screenshot. The active model describes the screen for someone who can't see
/// it (`PictureDescription`), and the wearer is told once (`DescribePictureRun`).
///
/// Nothing here asks for approval. The wearer took the screenshot and turned the automation on, and the
/// call can't act: the model has no tools.
struct DescribePictureIntent: AppIntent {
    static var title: LocalizedStringResource = "Describe Picture with Avenkin"
    static var description = IntentDescription(
        "Give Avenkin a screenshot and hear what is on it. The picture goes to the AI model you use in Avenkin."
    )

    static var isDiscoverable: Bool { true }
    // The wearer is in another app, and opening this one would take them out of it.
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Picture", description: "The screenshot to describe", supportedContentTypes: [.image])
    var picture: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await DescribePictureRun.run(picture))
    }
}

extension PictureDescription.Failure: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notAPicture:
            return "Avenkin couldn't open this as a picture."
        case .tooLarge:
            return "This picture is too large for Avenkin to describe."
        case .noModel:
            return "Avenkin has no AI model it can use for this. Choose one in Avenkin's settings."
        case .onDeviceModel:
            return "Avenkin's on-device model can't run in the background. Choose a cloud model to have screenshots described."
        case .modelTakesNoPictures:
            return "The AI model you use in Avenkin can't take pictures. Choose one that can."
        case .sharingNotAllowed:
            return "Avenkin needs your permission to use this service. You can allow it in Devices & Privacy > Cloud AI Sharing."
        case .failed:
            return "Avenkin couldn't describe the screenshot this time. Take another to try again."
        }
    }
}
