#if !AVENKIN_PHONE_ONLY
import Foundation

/// Which display the wearer has, as the glasses page shows it and asks for it.
///
/// `DisplayBackendChoice` says where a frame would be sent, and it always has an answer: Rokid for a
/// Rokid SDK wearer, Even G2 for someone who chose those glasses, Ray-Ban Display otherwise. Shown as it stands, that told everyone with camera-only
/// glasses that they had a display. So the page shows this instead: none, until display glasses have
/// been connected or chosen. Nothing about sending changes: glasses without a display are never sent
/// a frame (`GlassesDisplayService.deviceSupportsDisplay()`), and display glasses are still
/// recognised, and offered, the first time they connect.
enum GlassesDisplayChoice: String, CaseIterable {
    case none, metaRayBan, evenG2, rokidRV101

    var displayName: String {
        switch self {
        case .none: return String(localized: "None")
        case .metaRayBan: return DisplayBackendChoice.metaRayBan.displayName
        case .evenG2: return GlassesFamily.beta(DisplayBackendChoice.evenG2.displayName)
        case .rokidRV101: return GlassesFamily.beta(DisplayBackendChoice.rokidRV101.displayName)
        }
    }

    /// What to show.
    ///
    /// - `stored`: the backend chosen by hand, nil when it never was.
    /// - `declined`: None was chosen by hand, and the display has not been switched on since.
    /// - `displaySeen`: display glasses have been connected to this phone.
    /// - `displayEnabled`: the in-lens display switch is on.
    /// - `defaultRokid`, `defaultEven`: that family is chosen, and its display with it.
    static func shown(stored: DisplayBackendChoice?, declined: Bool, displaySeen: Bool,
                      displayEnabled: Bool, defaultRokid: Bool = false,
                      defaultEven: Bool = false) -> GlassesDisplayChoice {
        if declined, !displayEnabled { return .none }
        switch stored {
        case .evenG2?: return .evenG2
        case .metaRayBan?: return .metaRayBan
        case .rokidRV101?: return .rokidRV101
        case nil:
            if defaultRokid { return .rokidRV101 }
            if defaultEven { return .evenG2 }
            return displaySeen || displayEnabled ? .metaRayBan : .none
        }
    }
}

extension Config {
    static var glassesDisplayChoice: GlassesDisplayChoice {
        GlassesDisplayChoice.shown(
            stored: UserDefaults.standard.string(forKey: "displayBackend").flatMap(DisplayBackendChoice.init(rawValue:)),
            declined: displayDeclined, displaySeen: displayGlassesSeen, displayEnabled: glassesDisplayEnabled,
            defaultRokid: defaultRokidDisplay, defaultEven: defaultEvenDisplay)
    }

    /// The wearer's choice. **None** switches the in-lens display off and goes back to the default
    /// backend. Where no display has ever been seen it also forgets that the display question was
    /// answered, so display glasses bought later are still offered their display.
    static func chooseGlassesDisplay(_ choice: GlassesDisplayChoice) {
        displayDeclined = choice == .none
        switch choice {
        case .none:
            UserDefaults.standard.removeObject(forKey: "displayBackend")
            glassesDisplayEnabled = false
            displayOfferAnswered = displayGlassesSeen
        case .metaRayBan: displayBackend = .metaRayBan
        case .evenG2: displayBackend = .evenG2
        case .rokidRV101: displayBackend = .rokidRV101
        }
    }
}
#endif
