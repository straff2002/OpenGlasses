import Foundation

/// The four live modes that watch through the camera (Plan OR).
///
/// The raw values are the `LiveAIMode` ids, and the same ids Plan OQ keys GPT-Live's watch blocks
/// by, so there is one set of modes whichever engine runs them.
enum WatchMode: String, CaseIterable, Equatable {
    /// Says what the wearer needs to know when it comes into view.
    case observation
    /// Describes what is happening as it happens.
    case audioDescription
    /// The wearer names a thing; says where it is when it is seen, then stops looking.
    case findSomething
    /// Watches and says nothing until asked.
    case silent

    var id: String { rawValue }

    init?(liveModeID: String) { self.init(rawValue: liveModeID) }

    /// Whether the mode ever says a line nobody asked for.
    var speaksUnasked: Bool { self != .silent }

    /// The English name, which is also the catalog key once the mode is listed.
    var name: String {
        switch self {
        case .observation: return "Observation"
        case .audioDescription: return "Audio Description"
        case .findSomething: return "Find Something"
        case .silent: return "Silent"
        }
    }

    var icon: String {
        switch self {
        case .observation: return "eye"
        case .audioDescription: return "captions.bubble"
        case .findSomething: return "magnifyingglass"
        case .silent: return "speaker.slash"
        }
    }

    var liveMode: LiveAIMode {
        LiveAIMode(id: id, name: name, icon: icon, promptPrefix: WatchModeInstructions.prefix(for: self))
    }
}
