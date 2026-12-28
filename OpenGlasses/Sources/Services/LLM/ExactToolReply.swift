import Foundation

/// A reply a tool has already written for the technician, from a tool to the local tool loop that
/// ran it (Plan MV P1). The loop says it word for word, so no model rewords a number.
///
/// **It can't be stale.** A slot is opened round one call and read when that call returns, as
/// [[ToolReportText]]'s is. The reply is then part of that call's result and of nothing else: no
/// service, tool or turn keeps it. A call that fails, is cancelled or isn't one of `tools` gives
/// none, and one that times out writes into a slot nobody reads. Nothing opens a slot for a cloud
/// model, so its result is its result.
enum ExactToolReply {

    /// The tools whose replies can be said as they are.
    static let tools: Set<String> = ["table_lookup", "reading", "show_source", "size_check"]

    /// A reply, with its safety notes still apart from its words. The loop is handed its text.
    struct Reply: Equatable {
        let reply: ManualReply
        let isRequired: Bool

        var text: String { reply.text }
        var exact: LocalToolLoop.ExactReply { .init(text: text, isRequired: isRequired) }
    }

    final class Slot {
        fileprivate(set) var reply: Reply?
    }

    @TaskLocal static var slot: Slot?

    /// A tool gives the reply for the call it is running. Nothing happens outside `collect`.
    static func record(_ reply: ManualReply, isRequired: Bool) {
        slot?.reply = .init(reply: reply, isRequired: isRequired)
    }

    /// The local path's half: run one call of `tool` and read the reply it gave, if any.
    static func collect<T>(for tool: String, _ work: () async throws -> T) async rethrows
        -> (T, Reply?) {
        let collector = Slot()
        let value = try await $slot.withValue(collector) { try await work() }
        return (value, tools.contains(tool) ? collector.reply : nil)
    }
}
