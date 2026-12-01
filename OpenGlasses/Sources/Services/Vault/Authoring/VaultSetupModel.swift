import Foundation

/// Plan NN §5: setting up a first vault: a trade, a name, the equipment (optional), then a manual.
///
/// Nothing is made until the equipment step is done, so leaving before then leaves nothing behind.
/// The vault is complete from that moment: a manual can be added then, later or never, and one that
/// fails to import doesn't change it. It makes the vault through `VaultAuthoring.createVault` and
/// stores no default, so the only vault on the phone is used because it is the only one.
@MainActor
final class VaultSetupModel: ObservableObject {

    enum Step: Int, CaseIterable, Sendable {
        case trade, name, equipment, manual
    }

    typealias Make = @MainActor (_ name: String, _ template: TradeTemplate,
                                 _ models: [VaultStarter.Model]) throws -> VaultManifest

    @Published private(set) var step: Step = .trade
    /// Nothing is chosen for the user.
    @Published private(set) var trade: TradeTemplate.ID?
    @Published var name = ""
    @Published var modelsText = ""
    /// The vault once it is made.
    @Published private(set) var vault: VaultManifest?
    @Published private(set) var errorMessage: String?

    private var suggestedName = ""
    private let make: Make

    init(make: @escaping Make = { try VaultAuthoring.createVault(name: $0, template: $1, models: $2) }) {
        self.make = make
    }

    var template: TradeTemplate { trade.map(TradeTemplate.template(id:)) ?? .general }

    /// The models the typed text names: what is saved, shown before it is.
    var models: [VaultStarter.Model] { VaultAuthoring.models(fromText: modelsText) }

    var canContinue: Bool {
        switch step {
        case .trade: return trade != nil
        case .name: return !trimmedName.isEmpty
        case .equipment: return trade != nil && !trimmedName.isEmpty
        case .manual: return vault != nil
        }
    }

    /// Once the vault is made there is no way back to change what it was made from.
    var canGoBack: Bool { vault == nil && step != .trade }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Suggests a name with the trade, and keeps one the user typed.
    func choose(_ id: TradeTemplate.ID) {
        trade = id
        let suggestion = String(localized: "My \(TradeTemplate.template(id: id).name) vault")
        if trimmedName.isEmpty || name == suggestedName { name = suggestion }
        suggestedName = suggestion
    }

    /// Add a model the user tapped in a nameplate's reading, once.
    func addModel(_ token: String) {
        let key = VaultModelIndex.key(token)
        let known = models.flatMap { [$0.name] + $0.aliases }.map(VaultModelIndex.key)
        guard !known.contains(key) else { return }
        let typed = modelsText.trimmingCharacters(in: .whitespacesAndNewlines)
        modelsText = typed.isEmpty ? token : typed + "\n" + token
    }

    func next() {
        guard canContinue else { return }
        errorMessage = nil
        switch step {
        case .trade: step = .name
        case .name: step = .equipment
        case .equipment: create()
        case .manual: break
        }
    }

    func back() {
        guard canGoBack, let previous = Step(rawValue: step.rawValue - 1) else { return }
        errorMessage = nil
        step = previous
    }

    private func create() {
        guard vault == nil, let trade else { return }
        do {
            vault = try make(trimmedName, TradeTemplate.template(id: trade), models)
            step = .manual
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
