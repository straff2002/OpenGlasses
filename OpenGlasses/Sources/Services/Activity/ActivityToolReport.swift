import Foundation

/// What a native tool says its own call came to, for the Activity trail.
///
/// The trail used to title a call from its action alone, so a refused load read "Loaded parts onto
/// your van". `ToolExecutionOutcome.completed` only says the tool returned, and a refusal or a
/// question is a returned sentence too. Only the tool knows which it was, so it says so here, on
/// the side, and the model's reply is left alone. A tool that reports keeps a template title that
/// claims nothing ("Tried to…"): that is what a call that failed, timed out or reported nothing is
/// titled, and it stays true if an unknown call is settled as done later, which changes only the
/// row's outcome.
enum ActivityToolReport: Equatable, Sendable {
    /// The row's title: fixed words the tool chose, never the wearer's or the model's.
    case titled(String)
    /// No row: the call only read, or showed nothing.
    case unlisted
}

/// The side channel a native tool's `ActivityToolReport` travels through. The router opens a slot
/// around each native tool's `execute` and reads it when that call returns. A call has its own slot,
/// so a composed child never titles its parent. Anything outside a routed call (a screen, an MCP
/// server, the gateway) has none, and `record` does nothing there.
@MainActor
enum ActivityToolReporting {

    @MainActor
    final class Slot {
        fileprivate(set) var report: ActivityToolReport?
        init() {}
    }

    @TaskLocal static var slot: Slot?

    /// Says what this call came to. The last report of the call wins.
    static func record(_ report: ActivityToolReport) {
        slot?.report = report
    }

    /// Titles this call's row. A `StaticString`, so the words can only be ones written in the code.
    ///
    /// A tool says at the top of `execute` that nothing happened ("Didn't request a part"), and says
    /// otherwise only where the change is made. Every reply in between, a refusal or a question, is
    /// then titled truthfully without having to say so itself.
    static func title(_ words: StaticString) {
        record(.titled("\(words)"))
    }

    /// This call makes no row: it only read.
    static func noRow() {
        record(.unlisted)
    }
}
