import Foundation

/// Resolves help against the same settings access and labels as Settings search.
@MainActor
struct AppHelpEnvironment {
    let context: AppHelpContext
    let settings: SettingsSearchConditions

    static func current() -> AppHelpEnvironment {
        let settings = SettingsSearchConditions.current(simpleMode: Config.simpleModeEnabled)
        let fieldAccess: AppHelpContext.FieldAccess = settings.fieldAssistUnlocked
            ? (settings.fieldAssistOn ? .ready : .off) : .unavailable
        let app = AppStateProvider.shared
        let activeJob = FieldSessionService.shared.activeSession
        let report = activeJob.flatMap { job in
            app?.jobSends.queue.queue.entries.last { $0.sessionId == job.id && $0.documentKind == .report }
        }
        return AppHelpEnvironment(
            context: AppHelpContext(
                fieldAccess: fieldAccess,
                jobOpen: activeJob != nil,
                reportStatus: report?.state.helpStatus,
                modelSelected: Config.activeModel != nil,
                online: app?.reachability.isOnline ?? true,
                assisting: settings.assistingPresent,
                medicalMode: Config.hipaaMode,
                personalManuals: FieldAssistEntitlement.shared.has(.personalManuals),
                manualAnswers: Config.myManualsEnabled,
                glassesSupported: !settings.phoneOnlyBuild && settings.phone.glassesSupported,
                managed: AdminGate.shared.isRestricted,
                agentModeOn: Config.agentModeEnabled,
                agentReady: AgentHarnessKind.allCases.contains { AgentSessionService.shared.isReady($0) }),
            settings: settings)
    }

    func setting(_ id: String) -> SettingsIndexEntry? {
        guard let entry = SettingsIndex.entry(id), SettingsIndex.isVisible(entry, in: settings) else { return nil }
        return entry
    }

    func settingsPath(_ id: String) -> String? {
        guard let entry = setting(id) else { return nil }
        let parent = SettingsIndex.breadcrumb(for: entry, on: settings.phone)
        if parent.isEmpty || parent == String(localized: "Settings") { return entry.title }
        return [parent, entry.title].joined(separator: " › ")
    }

    func answer(_ request: AppHelp.Request) -> String {
        AppHelp.answer(request, context: context, settingsPath: settingsPath)
    }
}

private extension QueuedSend.State {
    var helpStatus: AppHelpContext.ReportStatus? {
        switch self {
        case .staged: return .needsSend
        case .immediate: return .queued
        case .sending: return .sending
        case .sent: return .sent
        case .failed: return .failed
        case .cancelled: return nil
        }
    }
}
