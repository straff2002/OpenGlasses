import SwiftUI

/// Assistant › Voice & Triggers › Buttons and Gestures (Plan OF §7): every button and gesture the
/// app hears, what each does, and the rule it is held to. A controller's are chosen here. The
/// ring's and the glasses' are the same settings as on their own screens, listed only for someone
/// who has them.
struct ButtonsAndGesturesView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var input: ControllerInputService
    @ObservedObject private var adminGate = AdminGate.shared
    @AppStorage("simpleModeEnabled") private var simpleModeEnabled = false

    @State private var map = InputBindingStore().load()
    @State private var quickActions = Config.quickActions
    @State private var agentModeEnabled = Config.agentModeEnabled

    init(appState: AppState) {
        self.appState = appState
        self.input = appState.controllerInput
    }

    var body: some View {
        Form {
            controllerSection
            if !input.controllers.isEmpty { testSection }
            if !elements.isEmpty {
                gestureSection(.press)
                gestureSection(.hold)
                resetSection
            }
            #if !AVENKIN_PHONE_ONLY
            ringSection
            glassesSection
            #endif
        }
        .navigationTitle("Buttons and Gestures")
        .ogFormStyle()
        .onAppear {
            map = InputBindingStore().load()
            quickActions = Config.quickActions
            agentModeEnabled = Config.agentModeEnabled
        }
        .onDisappear { input.testMode = false }
    }

    // MARK: - The controller

    private var controllerSection: some View {
        Section {
            if input.controllers.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("No controller connected")
                    Text("Pair a small Bluetooth controller in iOS Settings › Bluetooth. A game controller works, and so does one in keyboard mode.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(input.controllers) { controller in
                HStack {
                    Image(systemName: controller.isKeyboard ? "keyboard" : "gamecontroller")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name(of: controller))
                        Text("Works while Avenkin is open on screen.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            InfoToggle(
                title: String(localized: "Keep the screen on"),
                isOn: $input.keepScreenOn,
                info: String(localized: "While a controller is connected and Avenkin is open on screen, your phone doesn't lock by itself. Uses more battery. It goes back to normal when the controller disconnects or you leave Avenkin.")
            )
            .accessibilityHint("Only while a controller is connected and Avenkin is open.")
        } header: {
            Text("Controller")
        } footer: {
            Text("iOS sends a controller's buttons only to the app on screen, so they do nothing while your phone is locked or in a pocket.")
        }
    }

    private func name(of controller: ConnectedController) -> String {
        if controller.isKeyboard { return String(localized: "Keyboard, or a controller in keyboard mode") }
        return controller.name ?? String(localized: "Game controller")
    }

    private var testSection: some View {
        Section {
            Toggle("Test Buttons", isOn: $input.testMode)
                .accessibilityHint("Says what each button does without doing it.")
            if input.testMode, let detection = input.lastDetection {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: InputGestureCopy.name(of: detection.gesture, names: input.elementNames))
                    Text(verbatim: InputGestureCopy.name(of: detection.binding))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Test")
        } footer: {
            Text("Press a button to hear what it does. Nothing runs while testing. A key you press is added to the lists below, so you can choose what it does.")
        }
    }

    // MARK: - What each button does

    /// One button's row in a section. Identified by its saved form, which is unique.
    private struct Row: Identifiable {
        let gesture: ControllerGesture
        var id: String { gesture.persisted }
    }

    private var elements: [ControllerElement] {
        InputGestureCopy.elements(controllers: input.controllers, seenKeys: input.seenKeys, bindings: map.controller)
    }

    private func gestureSection(_ kind: ControllerGesture.Kind) -> some View {
        Section {
            ForEach(elements.map { Row(gesture: ControllerGesture(kind: kind, element: $0)) }) { row in
                actionRow(InputGestureCopy.name(of: row.gesture.element, names: input.elementNames),
                          for: .controller(row.gesture),
                          rule: InputGestureCopy.rule(for: row.gesture, in: map.controller,
                                                      quickActions: quickActions))
            }
        } header: {
            Text(kind == .press ? "When You Press" : "When You Hold")
        } footer: {
            if kind == .hold {
                Text("Hold for half a second. Actions that take a picture or start a recording only run on a hold, so a button pressed by accident doesn't set them off.")
            }
        }
    }

    @ViewBuilder
    private var resetSection: some View {
        if !map.controller.chosen.isEmpty {
            Section {
                Button("Reset Controller Buttons") {
                    InputBindingStore().resetController()
                    map = InputBindingStore().load()
                }
                .accessibilityHint("Puts every controller button back to what it did at first.")
            }
        }
    }

    // MARK: - The ring and the glasses

    #if !AVENKIN_PHONE_ONLY
    private var devices: SettingPresentation { adminGate.presentation(.row(in: .devices)) }
    private var glasses: SettingPresentation { adminGate.presentation(.area(.glasses)) }

    @ViewBuilder
    private var ringSection: some View {
        if devices.isShown, appState.ringService.isPaired {
            Section {
                // One action for both clenches.
                actionRow(String(localized: "A clench"), for: .ring(.single),
                          rule: InputGestureCopy.ringRule(map.ring, quickActions: quickActions))
                    .disabled(!map.ring.enabled || !devices.isEditable)
            } header: {
                Text("Smart Ring")
            }
        }
    }

    private var hasGlasses: Bool {
        GlassesSupportPolicy.isSupported && (appState.glassesAdded || GlassesFamily.chosen != .meta)
    }

    @ViewBuilder
    private var glassesSection: some View {
        if hasGlasses, glasses.isShown {
            // Temple taps are unfinished, so they are listed only where their own screen is.
            ExperimentalOnly {
                Section {
                    ForEach(TempleGesture.allCases) { gesture in
                        actionRow(gesture.displayName, for: .templeTap(gesture),
                                  rule: Config.mediaTriggerEnabled
                                      ? nil : String(localized: "Off. Turn on Temple Taps in Glasses to use it."))
                            .disabled(!Config.mediaTriggerEnabled || !glasses.isEditable)
                    }
                } header: {
                    Text("Glasses")
                } footer: {
                    Text("A Bluetooth media remote counts as taps too, even with your phone locked: play or pause is one tap, next is two and previous is three.")
                }
            }
            if InputGestureCopy.listsMetaRows(family: GlassesFamily.chosen, captureButtonRuns: captureButtonRuns,
                                              bandSwipesRun: bandSwipesRun) {
                ExperimentalOnly { metaSection }
            }
        }
    }

    private var captureButtonRuns: Bool { DATExperimentalPolicy.current(.captureButtonTalk) == .runs }
    private var bandSwipesRun: Bool { DATExperimentalPolicy.current(.lensPageSwipes) == .runs }

    private var metaSection: some View {
        Section {
            if captureButtonRuns {
                ForEach(CaptureButtonGesture.allCases) { gesture in
                    actionRow(gesture.displayName, for: .captureButton(gesture), rule: nil)
                        .disabled(!glasses.isEditable)
                }
            }
            if bandSwipesRun {
                LabeledContent("Swipe left on the Neural Band", value: InputGestureCopy.bandAction(.left))
                LabeledContent("Swipe right on the Neural Band", value: InputGestureCopy.bandAction(.right))
            }
        } footer: {
            if bandSwipesRun {
                Text("Swipes turn a manual page while one is open on the lens.")
            }
        }
    }
    #endif

    // MARK: - A row

    private func actionRow(_ title: String, for gesture: InputGesture, rule: String?) -> some View {
        InputActionRow(title: title, rule: rule, options: options(for: gesture), selection: selection(for: gesture)) {
            TempleActionPicker.label(for: $0, quickActions: quickActions, agentModeEnabled: agentModeEnabled)
        }
    }

    private func selection(for gesture: InputGesture) -> Binding<TempleAction> {
        Binding(
            get: { action(for: gesture) },
            set: { newValue in
                InputBindingStore().assign(newValue, to: gesture)
                map = InputBindingStore().load()
            }
        )
    }

    private func options(for gesture: InputGesture) -> [TempleAction] {
        TempleActionPicker.options(current: action(for: gesture), quickActions: quickActions,
                                   agentModeEnabled: agentModeEnabled)
    }

    private func action(for gesture: InputGesture) -> TempleAction {
        // The ring's saved action, whether or not the clench is switched on.
        if case .ring = gesture { return map.ring.action }
        guard case .action(let action) = map.binding(for: gesture) else { return .nothing }
        return action
    }
}

/// A gesture, the picker for what it does, and its rule underneath. VoiceOver hears the rule as the
/// picker's hint, not as a second stop.
private struct InputActionRow: View {
    let title: String
    let rule: String?
    let options: [TempleAction]
    @Binding var selection: TempleAction
    let label: (TempleAction) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { action in
                    Text(verbatim: label(action)).tag(action)
                }
            }
            .accessibilityHint(Text(verbatim: rule ?? ""))
            if let rule {
                Text(verbatim: rule)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }
}
