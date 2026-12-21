import Foundation

/// Which device family serves the camera. Camera only — display and audio run on their own
/// services. Read once, when `CameraService` is built, so a change applies from the next launch.
///
/// Plan IG P4 added HeyCyan-family glasses. The case names and the `cameraBackend` key match the
/// setting another glasses backend introduces on its own branch, so the two merge as one list.
/// Since Plan OC this key is where `GlassesFamily` is stored, chosen in Devices & Privacy ›
/// Glasses and in onboarding; read it through `GlassesFamily.chosen`.
enum CameraBackendChoice: String, CaseIterable {
    case metaRayBan
    case heyCyan
    /// Glasses with no camera this app can reach (Plan MF P0): photos use the phone's.
    case voiceOnly

    // The phone-only binary must not carry the glasses' product names (check-phone-only-artifact).
    #if !AVENKIN_PHONE_ONLY
    var displayName: String {
        switch self {
        case .metaRayBan: return "Ray-Ban Meta"
        case .heyCyan: return "HeyCyan"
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
