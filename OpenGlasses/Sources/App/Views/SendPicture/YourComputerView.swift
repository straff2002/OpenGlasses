import SwiftUI

/// Settings › Automation & Agents › Your computer: pairing with `avenkin-desk`, so a picture can go
/// straight to a computer on the wearer's own network (Plan IC).
struct YourComputerView: View {
    static var screenTitle: String { BetaMark.name(String(localized: "Your computer")) }

    @ObservedObject var store: PairedComputerStore
    let client: any ComputerClient
    @ObservedObject var push: ComputerPush

    @State private var scanning = false
    @State private var typing = false
    @State private var typed = ""
    @State private var problem: String?
    @State private var pairing = false
    @State private var checking: UUID?
    @State private var outcome: (id: UUID, reached: Bool, words: String)?
    @State private var removing: PairedComputer?
    @State private var saysMessages = Config.computerMessagesEnabled
    @State private var notifies = Config.computerNotificationsEnabled
    @State private var owner = Config.computerOwnerName
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if !store.computers.isEmpty { computers }
            add
            Section {
                TextField("Your name", text: $owner)
                    .textContentType(.givenName)
                    .onChange(of: owner) { _, name in Config.computerOwnerName = name }
            } header: {
                Text("Your name")
            } footer: {
                Text("Optional. Avenkin Desk shows it on your computer, so you can see whose phone is connected.")
            }
            Section {
                Text("Say \"send this to\" and your computer's name. Avenkin takes a photo, blurs any faces in it, and asks you before it goes.")
                Text("The picture goes straight to your computer over your own network, encrypted, and never through Avenkin. Your computer keeps the last 20, for a day. An agent you ask to look at one, such as Codex or Claude Code, passes it to its own service.")
            } header: {
                Text("What is sent")
            }
            Section {
                Text("Open Claude Code on your computer with avenkin-desk claude, in your project's folder. Then say \"ask my computer\" and your question. The answer is read out.")
                Text("To carry on a past Claude Code conversation, say what it was about, such as \"in my tea conversation on my computer, add a green one\". It has to be closed on your computer first. Avenkin says which one it found.")
                Text("For something that takes a while, add \"and check in every 30 minutes\". Avenkin says how it's going about that often, while it's open or listening, and reads out the answer at the end.")
                Text("When Claude Code needs permission, you hear what it wants to do and can say approve or deny. Anything too long to read out is shown here to approve.")
                Text("Your question goes straight to your computer, and Claude Code passes it to its own service.")
            } header: {
                Text("Ask Claude Code")
            }
            Section {
                Toggle("Say messages and questions from your computer", isOn: $saysMessages)
                    .onChange(of: saysMessages) { _, on in Config.computerMessagesEnabled = on }
            } header: {
                Text("Messages")
            } footer: {
                Text("On your computer, run avenkin-desk tell and the words you want to hear, such as avenkin-desk tell \"The build finished\". Avenkin collects messages while it's open or listening, on the same network. In quiet hours, or with your glasses off, a message is shown in the conversation instead of said.")
            }
            Section {
                Toggle("Notify me when Avenkin isn't open", isOn: $notifies)
                    .onChange(of: notifies) { _, on in
                        Config.computerNotificationsEnabled = on
                        Task { await push.askAndSync() }
                    }
                if notifies, push.isRefusedByPhone, !store.computers.isEmpty {
                    OGStatusLabel(String(localized: "This iPhone doesn't allow notifications from Avenkin."), kind: .warn)
                    Button("Allow notifications") {
                        Task {
                            await push.askAndSync()
                            if push.isRefusedByPhone, let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                                openURL(settings)
                            }
                        }
                    }
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("When an answer, a message or a question is waiting on your computer, and Avenkin is neither open nor listening, your iPhone shows a notification. Your computer tells Avenkin's server only that something is waiting. Your iPhone then gets the words straight from your computer. If it can't reach it, the notification says only that something is waiting. The words can show on your Lock Screen, unless you turn previews off in iPhone Settings.")
            }
            Section {
                Text("An agent you connected can ask you something partway through its work. Tell it \"ask me through Avenkin if you need anything\".")
                Text("Avenkin says the question and listens for your answer, then sends what it heard. Say \"skip it\" not to answer. You can also type the answer here.")
            } header: {
                Text("Questions from an agent")
            }
        }
        .navigationTitle(Text(verbatim: Self.screenTitle))
        .ogFormStyle()
        .onAppear { store.load() }
        .task { await push.sync() }
        .sheet(isPresented: $scanning) {
            OrgCodeScannerView(title: "Computer Code",
                               prompt: "Point the camera at the code on your computer's screen.") { pair($0) }
        }
        .alert("Paste the code", isPresented: $typing) {
            TextField("avenkin-desk://…", text: $typed)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Add") { pair(typed); typed = "" }
            Button("Cancel", role: .cancel) { typed = "" }
        }
        .confirmationDialog("Remove this computer?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { computer in
            Button("Remove", role: .destructive) { remove(computer) }
        } message: { computer in
            Text("Pictures can no longer be sent to \(computer.name). The ones it already has stay there.")
        }
    }

    private var computers: some View {
        Section {
            ForEach(store.computers) { computer in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: computer.name)
                    if checking == computer.id {
                        Text("Checking…").font(.footnote).foregroundStyle(.secondary)
                    } else if let outcome, outcome.id == computer.id {
                        OGStatusLabel(outcome.words, kind: outcome.reached ? .ok : .error)
                    }
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { removing = computer }
                }
                Button("Check the connection") { Task { await check(computer) } }
                    .disabled(checking != nil)
                    .accessibilityLabel(Text("Check the connection to \(computer.name)"))
                Button("Remove", role: .destructive) { removing = computer }
                    .accessibilityLabel(Text("Remove \(computer.name)"))
            }
        } header: {
            Text("Paired")
        }
    }

    private var add: some View {
        Section {
            Button("Scan the code") { problem = nil; scanning = true }
                .disabled(pairing)
            Button("Paste the code") { problem = nil; typing = true }
                .disabled(pairing)
            if pairing {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Pairing…")
                }
                .accessibilityElement(children: .combine)
            }
            if let problem { OGStatusLabel(problem, kind: .error) }
        } header: {
            Text("Add a computer")
        } footer: {
            Text("On your Mac, Windows or Linux computer, run Avenkin Desk. It shows a code. The phone and the computer have to be on the same network. The code works once, for ten minutes. Paired Phones on the computer lists this phone, and can remove it.")
        }
    }

    private func pair(_ code: String) {
        guard !pairing else { return }
        do {
            switch try PairedComputer.read(code: code) {
            case .computer(let computer):
                try store.add(computer)
                Task {
                    await check(computer)
                    await push.askAndSync()
                }
            case .invitation(let invitation):
                pairing = true
                Task { await claim(invitation) }
            }
        } catch {
            show(error)
        }
    }

    private func claim(_ invitation: PairingInvitation) async {
        do {
            let computer = try await store.pair(invitation, through: client)
            pairing = false
            await check(computer)
            await push.askAndSync()
        } catch {
            pairing = false
            show(error)
        }
    }

    private func show(_ error: Error) {
        let words = error is ComputerClientError ? Self.words(for: error) : error.localizedDescription
        problem = words
        AccessibilityNotification.Announcement(words).post()
    }

    private func remove(_ computer: PairedComputer) {
        do { try store.remove(computer.id) } catch { problem = error.localizedDescription }
    }

    private func check(_ computer: PairedComputer) async {
        checking = computer.id
        defer { checking = nil }
        let words: String, reached: Bool
        do {
            store.answered(computer.id, at: try await client.hello(computer))
            let open = (try? await client.sessions(on: computer)) ?? nil
            words = open.map { $0.isEmpty ? String(localized: "Connected. No Claude Code session is open.")
                : String(localized: "Connected. Claude Code is open in \($0.formatted(.list(type: .and))).",
                         comment: "The names are the folders the sessions are open in.") } ?? String(localized: "Connected")
            reached = true
        } catch {
            (words, reached) = (Self.words(for: error), false)
        }
        outcome = (computer.id, reached, words)
        AccessibilityNotification.Announcement(words).post()
    }

    static func words(for error: Error) -> String {
        switch error as? ComputerClientError {
        case .pairAgain:
            return String(localized: "The computer that answered doesn't know this phone. On your computer, choose Connect a Phone or run avenkin-desk pair, then scan the new code.")
        case .refused:
            return String(localized: "The computer answered with an error. Update Avenkin Desk on it and try again.")
        case .codeUsedOrOld:
            return String(localized: "That code has been used or is more than ten minutes old. On your computer, choose Connect a Phone for a new one, or run avenkin-desk pair.")
        case .computerIsFull:
            return String(localized: "That computer already has ten phones paired. On it, open Paired Phones and remove one, then try again.")
        default:
            return String(localized: "No answer. Check that Avenkin Desk is running, that both are on the same network, and that Avenkin may use the local network in iPhone Settings.")
        }
    }
}
