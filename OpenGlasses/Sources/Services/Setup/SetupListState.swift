import Foundation

/// A plain reading of the phone, for `SetupListState`. The store builds it; tests build it by hand.
struct SetupReading: Equatable, Sendable {
    /// Who is looking, exactly as settings search sees them.
    var conditions = SettingsSearchConditions()
    /// Switched on, set up, or allowed.
    var on: Set<SetupRowID> = []
    /// Refused in iOS, which won't ask again: only iOS Settings can change it.
    var blocked: Set<SetupRowID> = []
    /// Pinned by an organisation: nothing here could change it.
    var locked: Set<SetupRowID> = []
    /// Medical Compliance is on.
    var medicalMode = false
    /// The chosen model can be sent a picture.
    var modelCanSee = true
    /// This person has My Manuals and may use it here.
    var hasMyManuals = false
}

/// How each row of a list is drawn (Plan PW). Pure.
struct SetupListState: Equatable, Sendable {
    enum RowState: Equatable, Sendable {
        /// Not for this phone or this person, so not drawn.
        case hidden
        /// Dimmed until the named row is on.
        case waiting(SetupRowID)
        case off
        /// Only iOS Settings can change it.
        case blocked
        case done
    }

    let reading: SetupReading

    func state(of row: SetupRow) -> RowState {
        guard let entry = SettingsIndex.entry(row.indexID), isAllowed(row.id) else { return .hidden }
        var conditions = reading.conditions
        var waitingOn: SetupRowID?
        // The index leaves a row out until the one before it is on. Here it is dimmed instead, as
        // long as that one can be switched on from here. Every other condition still hides it.
        if let needed = row.needs, !reading.on.contains(needed),
           state(of: SetupListCatalog.row(needed)) != .hidden {
            waitingOn = needed
            switch needed {
            case .myDay: conditions.myDayOn = true
            case .workOnItsOwn: conditions.agentMode = true
            default: break
            }
        }
        guard SettingsIndex.isVisible(entry, in: conditions) else { return .hidden }
        if let waitingOn { return .waiting(waitingOn) }
        if reading.on.contains(row.id) { return .done }
        return reading.blocked.contains(row.id) ? .blocked : .off
    }

    /// The rows to draw, in order.
    func rows(for purpose: SetupPurpose) -> [(row: SetupRow, state: RowState)] {
        SetupListCatalog.rows(for: purpose).compactMap { row in
            let state = self.state(of: row)
            return state == .hidden ? nil : (row, state)
        }
    }

    /// The purposes with something in their list.
    var purposes: [SetupPurpose] { SetupPurpose.allCases.filter { !rows(for: $0).isEmpty } }

    /// What the index does not decide, by the rule each feature already has.
    private func isAllowed(_ id: SetupRowID) -> Bool {
        if reading.locked.contains(id) { return false }
        switch id {
        case .visionModel: return !reading.modelCanSee
        case .myManuals: return reading.hasMyManuals
        // A paired computer is not used in Medical Compliance (`AppState.computersAllowed`).
        case .yourComputer: return !reading.medicalMode
        default: return true
        }
    }
}
