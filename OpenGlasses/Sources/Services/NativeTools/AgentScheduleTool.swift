import Foundation
import CoreFoundation

/// Lets the agent manage its own scheduled tasks at runtime.
/// The agent can create, list, enable/disable, and delete tasks.
/// Tasks can call Shortcuts, run prompts, or check services.
///
/// This is how the agent self-improves: it discovers available
/// Shortcuts and creates scheduled tasks to check them periodically.
struct AgentScheduleTool: NativeTool {
    let name = "manage_schedule"
    let description = """
        Manage scheduled background tasks. You can:
        - List current tasks and their status
        - Create new scheduled tasks (prompts that run on an interval)
        - Enable or disable existing tasks
        - Delete tasks you no longer need
        - Assign tasks to a specific persona/agent (persona_id) or model (model_id)

        DELEGATION: You can create tasks that run on a cheaper/faster model. \
        For example, assign routine email checks to Haiku while keeping yourself \
        on Opus for complex reasoning. Use persona_id to delegate to another \
        agent persona, or model_id to specify a model directly.

        Tasks run automatically and only notify the user when there's something \
        worth reporting. Include "Run the shortcut 'ShortcutName'" in the prompt \
        to call Siri Shortcuts.
        """

    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "description": "What to do: 'list', 'create', 'enable', 'disable', 'delete'",
                "enum": ["list", "create", "enable", "disable", "delete"]
            ],
            "task_id": [
                "type": "string",
                "description": "Task ID (for enable/disable/delete)"
            ],
            "task_name": [
                "type": "string",
                "description": "Display name for new task (for create)"
            ],
            "task_prompt": [
                "type": "string",
                "description": "The prompt to run on each execution (for create). Include tool calls the agent should make."
            ],
            "interval_minutes": [
                "type": "number",
                "description": "How often to run, in minutes (for create). 0 = once daily."
            ],
            "speak_result": [
                "type": "boolean",
                "description": "Whether to speak the result to the user (for create). Default false: the result arrives as a silent notification. Set true only when the user asks to hear it."
            ],
            "persona_id": [
                "type": "string",
                "description": "Which persona/agent should run this task. Use a persona ID from the personas list. The task will use that persona's model and prompt. Useful for assigning cheap/fast models to routine checks."
            ],
            "model_id": [
                "type": "string",
                "description": "Specific model ID override for this task. Use this to assign a fast/cheap model (e.g., Haiku) for routine tasks while keeping the main agent on a smarter model."
            ]
        ],
        "required": ["action"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        await MainActor.run { executeOnMainActor(args: args) }
    }

    @MainActor
    private func executeOnMainActor(args: [String: Any]) -> String {
        ActivityToolReporting.title("Didn't change a scheduled task")
        guard let action = args["action"] as? String else {
            return "Specify an action: list, create, enable, disable, delete"
        }

        let tasks = AgentScheduler.savedTasks()

        switch action {
        case "list":
            ActivityToolReporting.noRow()
            if tasks.isEmpty {
                return "No scheduled tasks. Create one with action 'create'."
            }
            var lines: [String] = ["Scheduled tasks:"]
            for task in tasks {
                let status = task.enabled ? "enabled" : "disabled"
                let interval = task.intervalMinutes == 0 ? "once daily" : "every \(task.intervalMinutes) min"
                let lastRun = task.lastRun.map { "last ran \($0.formatted())" } ?? "never run"
                lines.append("- [\(task.id)] \(task.name) (\(status), \(interval), \(lastRun))")
            }
            return lines.joined(separator: "\n")

        case "create":
            return createTask(args: args, tasks: tasks)

        case "enable":
            guard let taskId = args["task_id"] as? String else {
                return "Provide the task_id to enable."
            }
            if let idx = tasks.firstIndex(where: { $0.id == taskId }) {
                var updated = tasks
                updated[idx].enabled = true
                let saved = updated
                AgentScheduler.saveTasks(saved)
                if !tasks[idx].enabled { ActivityToolReporting.title("Turned on a scheduled task") }
                return "Enabled task '\(tasks[idx].name)'."
            }
            return "Task '\(taskId)' not found."

        case "disable":
            guard let taskId = args["task_id"] as? String else {
                return "Provide the task_id to disable."
            }
            if let idx = tasks.firstIndex(where: { $0.id == taskId }) {
                var updated = tasks
                updated[idx].enabled = false
                let saved = updated
                AgentScheduler.saveTasks(saved)
                if tasks[idx].enabled { ActivityToolReporting.title("Turned off a scheduled task") }
                return "Disabled task '\(tasks[idx].name)'."
            }
            return "Task '\(taskId)' not found."

        case "delete":
            guard let taskId = args["task_id"] as? String else {
                return "Provide the task_id to delete."
            }
            if let idx = tasks.firstIndex(where: { $0.id == taskId }) {
                let name = tasks[idx].name
                var updated = tasks
                updated.remove(at: idx)
                let saved = updated
                AgentScheduler.saveTasks(saved)
                ActivityToolReporting.title("Deleted a scheduled task")
                return "Deleted task '\(name)'."
            }
            return "Task '\(taskId)' not found."

        default:
            return "Unknown action '\(action)'. Use: list, create, enable, disable, delete."
        }
    }

    @MainActor
    private func createTask(args: [String: Any], tasks: [AgentScheduler.ScheduledTask]) -> String {
        guard let taskName = args["task_name"] as? String, !taskName.isEmpty else {
            return "Provide a task_name for the new task."
        }
        guard let prompt = args["task_prompt"] as? String, !prompt.isEmpty else {
            return "Provide a task_prompt — what should the agent do on each run?"
        }
        guard let interval = Self.intervalMinutes(from: args["interval_minutes"]) else {
            return "Provide a non-negative number of minutes for interval_minutes, or 0 for once daily."
        }
        let speak = args["speak_result"] as? Bool ?? AgentScheduler.ScheduledTask.speakResultDefault
        let personaId = args["persona_id"] as? String
        let modelId = args["model_id"] as? String

        let slug = taskName.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let baseID = slug.isEmpty ? "task" : slug
        let existingIDs = Set(tasks.map(\.id)).union(AgentScheduler.retiredTaskIDs)
        var id = baseID
        var suffix = 2
        while existingIDs.contains(id) {
            id = "\(baseID)-\(suffix)"
            suffix += 1
        }

        let personaLabel = personaId.flatMap { pid in Config.enabledPersonas.first(where: { $0.id == pid })?.displayName } ?? ""
        let modelLabel = modelId.flatMap { mid in Config.savedModels.first(where: { $0.id == mid })?.name } ?? ""

        var newTask = AgentScheduler.ScheduledTask(
            id: id,
            name: taskName,
            prompt: prompt,
            intervalMinutes: interval,
            enabled: true,
            speakResult: speak
        )
        newTask.personaId = personaId
        newTask.modelId = modelId
        newTask.createdBy = "agent"

        let updatedTasks = tasks + [newTask]
        AgentScheduler.saveTasks(updatedTasks)
        ActivityToolReporting.title("Scheduled a task for you")

        let cadence = interval == 0 ? "once daily" : "every \(interval) min"
        var details = "Created task '\(taskName)' (ID: \(id), \(cadence)"
        if !personaLabel.isEmpty { details += ", agent: \(personaLabel)" }
        if !modelLabel.isEmpty { details += ", model: \(modelLabel)" }
        details += "). It will run on the next scheduler cycle."
        return details
    }

    private static func intervalMinutes(from value: Any?) -> Int? {
        guard let value else { return 30 }
        let minutes: Double
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            minutes = number.doubleValue
        } else if let text = value as? String, let number = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            minutes = number
        } else {
            return nil
        }
        guard minutes.isFinite, minutes >= 0 else { return nil }
        return Int(exactly: minutes.rounded())
    }
}
