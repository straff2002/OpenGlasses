import Foundation

/// Plan PW: the Set up lists against the real settings. Every write goes through the setter the
/// setting's own screen uses, so nothing is half switched on.
@MainActor
enum SetupListStore {

    static func reading(_ appState: AppState) -> SetupReading {
        var reading = SetupReading(conditions: .current(simpleMode: Config.simpleModeEnabled))
        reading.on = Set(SetupRowID.allCases.filter { isOn($0, appState) })
        reading.blocked = Set(SetupRowID.allCases.filter { id in
            guard case .permission(let permission) = SetupListCatalog.row(id).kind else { return false }
            return status(of: permission, appState).isChangedInSettings
        })
        if PolicyEnvelope.isLocked(.agentModeEnabled) { reading.locked.insert(.workOnItsOwn) }
        reading.medicalMode = Config.hipaaMode
        reading.modelCanSee = !HomeGridPhotoPolicy.blocksPhoto(activeModel: Config.activeModel)
        reading.hasMyManuals = PersonalManualLibrary.permitted
        return reading
    }

    /// How a permission stands. Reading it never asks.
    static func status(of permission: SetupPermission, _ appState: AppState) -> SetupPermission.Status {
        switch permission {
        case .location: return .init(appState.locationService.authorizationStatus)
        case .homeData: return .init(home: HomeKitTool.knownAuthorization)
        case .microphone, .speechRecognition, .bluetooth, .camera: return .notAnswered
        }
    }

    /// iOS's question, for a row that was just pressed.
    static func ask(for permission: SetupPermission, _ appState: AppState) async {
        switch permission {
        case .location: _ = await appState.locationService.requestAuthorization()
        case .homeData: _ = await HomeKitTool.requestAuthorization()
        case .microphone, .speechRecognition, .bluetooth, .camera: break
        }
    }

    /// A switch on a list. Rows of any other kind have none.
    static func set(_ id: SetupRowID, to on: Bool, _ appState: AppState) {
        switch id {
        case .myDay: SettingsGroupStore.setMember(.myDay, to: on, in: .myDayRoutines)
        // It is the change of this value that has the notification permission asked for
        // (`MyDayNotificationScheduler.reconcile`), as on its own screen.
        case .morningBriefing: Config.myDayMorningDeliveryEnabled = on
        case .memorySuggestions: SettingsGroupStore.setMember(.memorySuggestions, to: on, in: .memory)
        case .readingAccessibility: Config.setAccessibilityModeEnabled(on)
        case .parking: appState.setParkingAutoSave(on)
        case .workOnItsOwn: appState.setWorksOnItsOwn(on)
        case .appleHome, .homeAssistant, .visionModel, .describeScreenshots, .location, .translation,
             .emailChecks, .meetingRecords, .myManuals, .yourComputer, .toolServers, .wholePath:
            break
        }
    }

    private static func isOn(_ id: SetupRowID, _ appState: AppState) -> Bool {
        switch id {
        case .myDay: return SettingsGroupStore.isOn(.myDay)
        case .morningBriefing: return Config.myDayMorningDeliveryEnabled
        case .memorySuggestions: return SettingsGroupStore.isOn(.memorySuggestions)
        case .readingAccessibility: return Config.accessibilityModeEnabled
        case .parking: return Config.parkingAutoSaveEnabled
        case .workOnItsOwn: return Config.agentModeEnabled
        case .appleHome: return status(of: .homeData, appState).isAllowed
        case .location: return status(of: .location, appState).isAllowed
        case .homeAssistant: return !Config.homeAssistantURL.isEmpty && !Config.homeAssistantToken.isEmpty
        case .translation: return Config.translationCaptionsEnabled
        case .myManuals: return PersonalManualLibrary.permitted && !PersonalManualLibrary.shared.manuals.isEmpty
        case .yourComputer: return !appState.agentRelayWiring.computers.computers.isEmpty
        case .toolServers: return !Config.mcpServers.isEmpty
        // Nothing to say done about: Shortcuts doesn't tell the app what was added there, and the
        // others are a place to look rather than a thing to set up.
        case .visionModel, .describeScreenshots, .emailChecks, .meetingRecords, .wholePath: return false
        }
    }
}
