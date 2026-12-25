#if DAT_EXPERIMENTAL
import SwiftUI

// Plan JV P1. Compiled only in a project generated with AVENKIN_DAT_EXPERIMENTAL=1 (TestFlight
// only, never submitted for review); `DATExperimentalGuardTests` keeps it that way.

/// Glasses › Experimental, in a flagged build only: the wearer's switches for Meta's experimental
/// glasses features. Rows, not a section: `ExperimentalRows` puts them after our own (Plan OI).
struct DATExperimentalSettingsRows: View {
    @State private var voiceInvocationOn = DATExperimentalPolicy.isSwitchOn(.voiceInvocation)
    @State private var pageSwipesOn = DATExperimentalPolicy.isSwitchOn(.lensPageSwipes)
    @State private var twistZoomOn = DATExperimentalPolicy.isSwitchOn(.lensTwistZoom)
    @State private var twistReversed = DATExperimentalPolicy.isTwistReversed()
    @State private var armPanOn = DATExperimentalPolicy.isSwitchOn(.lensArmPan)
    @State private var captureButtonOn = DATExperimentalPolicy.isSwitchOn(.captureButtonTalk)
    @State private var fullSizePhotosOn = DATExperimentalPolicy.isSwitchOn(.fullSizePhotos)
    @State private var captureMap = CaptureButtonMapStore().load()
    @State private var quickActions = Config.quickActions
    @State private var agentModeEnabled = Config.agentModeEnabled

    /// Why the feature cannot run in this copy whatever the switch says, if it cannot.
    private var heldReason: String? {
        switch DATExperimentalPolicy.current(.voiceInvocation) {
        case .runs, .switchedOff, .notInThisBuild: return nil
        case .heldOnThisChannel: return String(localized: "Not available in this copy of the app.")
        case .glassesNotSupported: return String(localized: "Smart glasses aren't supported in this version.")
        }
    }

    var body: some View {
        Group {
            Toggle("Hey Meta, open Avenkin", isOn: $voiceInvocationOn)
                .onChange(of: voiceInvocationOn) { _, on in
                    DATExperimentalPolicy.setSwitch(.voiceInvocation, on: on)
                    DATExperimentalFeatures.settingChanged()
                }
            Text("Say “Hey Meta, open Avenkin” to the glasses to start talking to Avenkin, with your phone in your pocket.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Swipe through manual pages", isOn: $pageSwipesOn)
                .onChange(of: pageSwipesOn) { _, on in
                    DATExperimentalPolicy.setSwitch(.lensPageSwipes, on: on)
                    DATExperimentalFeatures.settingChanged()
                }
            Text("On glasses with a display, swipe left or right with the Neural Band to move between the two halves of a close-up of a manual page, to the page before or after when a page is shown full width, or across a page you have zoomed into.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Twist to zoom manual pages", isOn: $twistZoomOn)
                .onChange(of: twistZoomOn) { _, on in
                    DATExperimentalPolicy.setSwitch(.lensTwistZoom, on: on)
                    DATExperimentalFeatures.settingChanged()
                }
            if twistZoomOn {
                Toggle("Reverse the twist", isOn: $twistReversed)
                    .onChange(of: twistReversed) { _, reversed in
                        DATExperimentalPolicy.setTwistReversed(reversed)
                    }
            }
            Text("Pinch and hold with the Neural Band, then turn your wrist like a dial: clockwise zooms in, anticlockwise zooms out. Reverse the twist if it goes the wrong way for you.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Pinch and move your arm to pan", isOn: $armPanOn)
                .onChange(of: armPanOn) { _, on in
                    DATExperimentalPolicy.setSwitch(.lensArmPan, on: on)
                    DATExperimentalFeatures.settingChanged()
                }
            Text("Pinch and hold with the Neural Band, then move your arm to move across a zoomed-in manual page.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Capture button to talk", isOn: $captureButtonOn)
                .onChange(of: captureButtonOn) { _, on in
                    DATExperimentalPolicy.setSwitch(.captureButtonTalk, on: on)
                    DATExperimentalFeatures.settingChanged()
                }
            if captureButtonOn {
                ForEach(CaptureButtonGesture.allCases) { gesture in
                    Picker(gesture.displayName, selection: captureBinding(for: gesture)) {
                        ForEach(captureOptions(for: gesture), id: \.self) { action in
                            Text(TempleActionPicker.label(for: action, quickActions: quickActions,
                                                          agentModeEnabled: agentModeEnabled)).tag(action)
                        }
                    }
                }
            }
            Text("Press the capture button on your glasses to talk to Avenkin. Holding it stays with your glasses. Meta may also take a photo when you press. Keeps the glasses' session open, which uses some battery.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if captureButtonOn {
                Text("While this is on, your glasses keep a single tap for themselves, so Avenkin plays or pauses the music for you. That works for Apple Music and Home Assistant speakers, not for other apps. With Temple Taps on, it does what you chose for one tap.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("Full-size photos", isOn: $fullSizePhotosOn)
                .onChange(of: fullSizePhotosOn) { _, on in
                    // Read at each photo, so nothing needs telling.
                    DATExperimentalPolicy.setSwitch(.fullSizePhotos, on: on)
                }
            Text("Photos you take yourself are saved at the full size the glasses' camera can take. Each one takes longer, and the live view pauses for it. While you're recording, live or in a call, and when Avenkin takes a photo to answer you, photos stay the usual size.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let heldReason {
                Text(heldReason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            captureMap = CaptureButtonMapStore().load()
            quickActions = Config.quickActions
            agentModeEnabled = Config.agentModeEnabled
        }
    }

    // MARK: - The capture button's pickers (Plan OD decision 3)

    private func captureBinding(for gesture: CaptureButtonGesture) -> Binding<TempleAction> {
        Binding(
            get: { captureMap.action(for: gesture) },
            set: { newValue in
                captureMap.set(newValue, for: gesture)
                CaptureButtonMapStore().save(captureMap)
            }
        )
    }

    /// The temple taps' list, so a press can do anything a tap can.
    private func captureOptions(for gesture: CaptureButtonGesture) -> [TempleAction] {
        TempleActionPicker.options(current: captureMap.action(for: gesture), quickActions: quickActions,
                                   agentModeEnabled: agentModeEnabled)
    }
}
#endif
