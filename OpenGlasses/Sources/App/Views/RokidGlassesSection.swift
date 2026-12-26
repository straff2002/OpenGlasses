#if !AVENKIN_PHONE_ONLY
import SwiftUI

struct RokidGlassesSection: View {
    private let forCamera: Bool

    init(forCamera: Bool = true) {
        self.forCamera = forCamera
    }

    var body: some View {
        Section {
            RokidConnectionRows(forCamera: forCamera)
        } header: {
            Text("Rokid Glasses")
        } footer: {
            if RokidSession.included && forCamera {
                Text("Pair your glasses in Hi Rokid first. Allow camera access there for still photos. Voice uses your Bluetooth headset.")
            } else if RokidSession.included {
                Text("Pair your glasses in Hi Rokid first. Only the in-lens display will be used.")
            }
        }
    }
}

struct RokidConnectionRows: View {
    @ObservedObject private var session = RokidSession.shared
    let forCamera: Bool

    var body: some View {
        LabeledContent(GlassesFamily.rokid.displayName, value: session.status.label)
        switch session.status {
        case .unavailable:
            Text(GlassesFamilyDescriptor.notAvailableYetLine).font(.footnote)
        case .idle, .failed:
            Button("Connect through Hi Rokid") { session.connect(camera: forCamera) }
        case .connecting, .authorizing:
            Button("Cancel") { session.disconnect() }
        case .connected, .paused:
            if forCamera && !session.cameraAllowed {
                Button("Allow photos through Hi Rokid") { session.connect(camera: true) }
            }
            Button("Disconnect") { session.disconnect() }
        }
    }
}
#endif
