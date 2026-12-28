import SwiftUI

/// Plan NT P2: the phone page of a practice run. The same run is on the lens's task card while this
/// page is open, unless a real task is already there.
struct PracticeView: View {
    let hudRouter: HUDRouter
    @StateObject private var session: PracticeSession

    init(procedure: Procedure, hudRouter: HUDRouter) {
        self.hudRouter = hudRouter
        _session = StateObject(wrappedValue: PracticeSession(procedure))
    }

    var body: some View {
        Form {
            if let step = session.current {
                Section {
                    Text(step.title)
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("practice.title")
                    if let safety = step.safetyNote, !safety.isEmpty {
                        Label(safety, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(OGTheme.warnLabel)
                    }
                    if let instruction = step.instruction, !instruction.isEmpty {
                        Text(instruction)
                    }
                }
                Section {
                    if session.choices.isEmpty {
                        Button("Next") { Task { await session.complete() } }
                    } else {
                        ForEach(session.choices) { choice in
                            Button(choice.label) { session.pick(choice.id) }
                        }
                    }
                    if session.run?.canGoBack == true {
                        Button("Back") { Task { await session.back() } }
                    }
                }
            } else {
                Section {
                    Label("Practice finished", systemImage: "checkmark.seal")
                    Button("Practise again") {
                        session.restart()
                        showOnLens()
                    }
                }
            }
            Section {} footer: {
                Text("Practice is only for you. It isn't saved, and it never goes into a job or its sign-off.")
            }
        }
        .navigationTitle(Text(session.title))
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear(perform: showOnLens)
        .onDisappear { hudRouter.stopTask(ifDriving: session) }
        .onChange(of: session.current) { _, step in
            guard let step else { return }
            let words = [step.title, step.instruction].compactMap { $0 }.joined(separator: ". ")
            AccessibilityNotification.Announcement(words).post()
        }
    }

    /// Never takes the lens from a job's procedure or a playbook.
    private func showOnLens() {
        guard !hudRouter.isPresentingTask, session.current != nil else { return }
        hudRouter.startTask(session)
    }
}
