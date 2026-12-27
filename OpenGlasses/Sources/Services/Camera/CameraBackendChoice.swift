import Foundation

/// Which device family serves the camera. Camera only — display and audio run on their own
/// services. Read once, when `CameraService` is built, so a change applies from the next launch.
///
/// Plan IG P4 added HeyCyan-family glasses, Plan JU the Rokid RV101 and Plan OZ EYEVUE; all share this one list and
/// the `cameraBackend` key. Since Plan OC this key is where `GlassesFamily` is stored, chosen in
/// Devices & Privacy › Glasses and in onboarding; read it through `GlassesFamily.chosen`.
enum CameraBackendChoice: String, CaseIterable {
    case metaRayBan
    case heyCyan
    case eyevue
    case rokidRV101
    /// Display glasses with no camera (Plan OP): photos use the phone's.
    case evenG2
    /// Glasses with no camera this app can reach (Plan MF P0): photos use the phone's.
    case voiceOnly

    // The phone-only binary must not carry the glasses' product names (check-phone-only-artifact).
    #if !AVENKIN_PHONE_ONLY
    var displayName: String {
        switch self {
        case .metaRayBan: return "Ray-Ban Meta"
        case .heyCyan: return "HeyCyan"
        case .eyevue: return "EYEVUE"
        case .rokidRV101: return "Rokid RV101"
        case .evenG2: return "Even G2"
        case .voiceOnly: return "Other Bluetooth"
        }
    }
    #endif
}

extension Config {
    static var cameraBackend: CameraBackendChoice {
        get {
            UserDefaults.standard.string(forKey: "cameraBackend")
                .flatMap(CameraBackendChoice.init(rawValue:)) ?? .metaRayBan
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "cameraBackend") }
    }
}
