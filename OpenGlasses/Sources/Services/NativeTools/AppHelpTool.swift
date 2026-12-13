import Foundation

/// A live model can retrieve instructions for this device without invoking the action it describes.
struct AppHelpTool: NativeTool {
    static let toolName = AppHelpTool().name
    let name = "app_help"
    let description = """
    Explain how to use Avenkin or find a setting, including how to start or finish a job, send \
    a report, change vaults, change the voice, or select an AI model. Pass the user’s full help \
    question in query. This is a read-only answer. Do not also call an action tool for the question.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": ["query": ["type": "string", "description": "The user’s question about using Avenkin."]],
        "required": ["query"],
    ]

    func execute(args: [String: Any]) async throws -> String {
        guard let query = args["query"] as? String else { return AppHelp.missing }
        return AppHelpEnvironment.current().answer(AppHelp.lookup(query))
    }
}
