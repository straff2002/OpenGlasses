import SwiftUI

/// Plan PM P0: said during setup when the face blur starts on, because it pauses the camera while
/// the phone is locked and that would otherwise look like a fault. Not shown where an organisation
/// has pinned the blur: the wearer can't turn it off there.
struct BystanderBlurSetupNote: View {
    @ObservedObject var filter: PrivacyFilterService

    var body: some View {
        if filter.isEnabled, !PolicyEnvelope.isLocked(.privacyFilterEnabled) {
            let devices = SettingsHub.path(to: .devices)
            let screen = String(localized: "Hardware & Privacy")
            OGCard {
                // The subtitle stays a literal: a `String` here would send the title down the
                // verbatim overload, untranslated.
                OGRow(
                    "Faces are blurred",
                    icon: "eye.slash",
                    subtitle: "Avenkin blurs faces before a camera picture or video leaves this phone. It can only do that while it's open on screen, so the camera's pictures and video pause when the phone is locked or you use another app. You can turn the blur off in Settings, under \(devices), then \(screen).",
                    showsChevron: false
                )
            }
        }
    }
}
