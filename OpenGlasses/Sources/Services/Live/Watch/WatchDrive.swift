import Foundation

/// How a live engine can come to say a line nobody asked for, and so which watch modes it can be
/// offered (Plan OR §1). A mode is listed only where the engine can keep its promise.
enum WatchDrive: Equatable {
    /// The model speaks by itself. The phone only keeps it quiet, or nudges it.
    case engine
    /// The model answers only when asked, sees frames and takes a text turn. The phone asks.
    case asked
    /// It cannot be asked, or cannot see.
    case none

    /// - Parameter speaksByItself: the engine has unprompted speech of its own and it is switched
    ///   on for this session. Nothing on `main` does yet; the engine that gains it passes `true`.
    static func drive(seesFrames: Bool, takesTextTurn: Bool, speaksByItself: Bool) -> WatchDrive {
        guard seesFrames else { return .none }
        if speaksByItself { return .engine }
        return takesTextTurn ? .asked : .none
    }

    static func drive(for capabilities: RealtimeCapabilities, speaksByItself: Bool = false) -> WatchDrive {
        drive(seesFrames: capabilities.vision, takesTextTurn: capabilities.textTurn,
              speaksByItself: speaksByItself)
    }

    /// Silent needs only a model that sees: it answers when asked, as any mode does. The other
    /// three need a way to an unasked line. `seesFrames` is the session's, so it is false with the
    /// camera off or on a model without vision.
    static func offered(_ mode: WatchMode, drive: WatchDrive, seesFrames: Bool) -> Bool {
        guard seesFrames else { return false }
        return mode.speaksUnasked ? drive != .none : true
    }

    /// The one answer every list of live modes asks. A live mode that is not a watch mode is
    /// always offered.
    static func offered(liveModeID: String, drive: WatchDrive, seesFrames: Bool) -> Bool {
        guard let mode = WatchMode(liveModeID: liveModeID) else { return true }
        return offered(mode, drive: drive, seesFrames: seesFrames)
    }
}
