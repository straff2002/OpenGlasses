import Foundation

struct AppHelpContext {
    enum FieldAccess { case unavailable, off, ready }
    enum ReportStatus { case needsSend, queued, sending, sent, failed }

    var fieldAccess: FieldAccess = .ready
    var jobOpen = false
    var reportStatus: ReportStatus?
    var modelSelected = true
    var online = true
    var assisting = false
    var medicalMode = false
    var personalManuals = true
    var manualAnswers = true
    var glassesSupported = true
    var managed = false
    var agentModeOn = true
    var agentReady = true
}

extension AppHelp {
    static func answer(_ request: Request, context: AppHelpContext,
                       settingsPath: (String) -> String?) -> String {
        switch request {
        case .browse: return browse
        case .unknown: return missing
        case .ambiguous:
            return String(localized: "Which part would you like help with first? You can also search for it in Settings, then Help.")
        case .topic(let id):
            guard let topic = topic(id) else { return missing }
            return answer(topic, context: context, settingsPath: settingsPath)
        }
    }

    static func answer(_ topic: AppHelpTopic, context: AppHelpContext,
                       settingsPath: (String) -> String?) -> String {
        let path = topic.settingsID.flatMap(settingsPath)
        if let reason = unavailable(topic, context: context, settingsPath: settingsPath) {
            return reason
        }
        if topic.settingsID != nil, path == nil, context.managed {
            return String(localized: "Your organisation manages access to this setting. Ask your administrator if you need it changed.")
        }

        var parts = [topic.explanation]
        // An open job retains its own vault even when the default changes.
        if topic.id == "vault", context.jobOpen {
            parts.append(String(localized: "Your open job keeps the vault it started with. The new selection applies to your next job."))
        }
        if topic.id == "job-start", context.jobOpen {
            return String(localized: "A job is already open. Open Jobs to resume it or finish it. Then use Add new job.")
        }
        if topic.id == "report-status", let status = context.reportStatus {
            parts.insert(reportStatusLine(status), at: 0)
        }
        if topic.id == "model-trouble" {
            if !context.modelSelected {
                parts.insert(String(localized: "There’s no AI model selected."), at: 0)
            } else if !context.online {
                parts.insert(String(localized: "This device is offline."), at: 0)
            }
        }
        if topic.id == "remote-agents" {
            if !context.agentModeOn {
                parts.insert(String(localized: "Avenkin isn't allowed to work on its own yet."), at: 0)
            } else if !context.agentReady {
                parts.insert(String(localized: "Avenkin may work on its own, but no remote agent is set up yet."), at: 0)
            } else {
                parts.insert(String(localized: "Avenkin may work on its own, and a remote agent is set up."), at: 0)
            }
        }
        if topic.settingsID != nil {
            if let path {
                parts.append(String(localized: "In Settings, open \(path)."))
            } else {
                parts.append(String(localized: "If this option is hidden, check your app mode and device support. Some settings are hidden in Simple Mode."))
            }
        }
        return parts.joined(separator: " ")
    }

    private static func reportStatusLine(_ status: AppHelpContext.ReportStatus) -> String {
        switch status {
        case .needsSend: return String(localized: "The open job’s report is prepared and still needs Send.")
        case .queued: return String(localized: "The open job’s report is queued.")
        case .sending: return String(localized: "The open job’s report is being sent.")
        case .sent: return String(localized: "The send queue marks the open job’s report as sent.")
        case .failed: return String(localized: "The last send for the open job’s report needs attention.")
        }
    }

    static func unavailable(_ topic: AppHelpTopic, context: AppHelpContext,
                            settingsPath: (String) -> String?) -> String? {
        switch topic.requirement {
        case .fieldAssist, .openJob, .fieldAssistOrAssisting, .clinicStockCheck:
            if topic.requirement == .fieldAssistOrAssisting, context.assisting { return nil }
            switch context.fieldAccess {
            case .unavailable:
                return String(localized: "This needs Field Assist access. Check your plan or ask your organisation’s administrator.")
            case .off:
                if let path = settingsPath("enable-field-assist") {
                    return String(localized: "Field Assist is off. In Settings, open \(path).")
                }
                return String(localized: "Field Assist is off and its switch is hidden. Ask the person who manages the device.")
            case .ready: break
            }
            if topic.requirement == .openJob, !context.jobOpen {
                return String(localized: "There’s no job open. Open Jobs to start or resume a job first.")
            }
            if topic.requirement == .clinicStockCheck, !context.medicalMode {
                return String(localized: "These clinic stock checks require Medical Compliance. Ask your clinic administrator about access.")
            }
        case .clinicalMode:
            if !context.medicalMode {
                return String(localized: "This needs Medical Compliance to be on. Confirm the required settings with your clinic administrator before working with clinical information.")
            }
        case .personalManuals:
            if context.medicalMode {
                return String(localized: "My Manuals is unavailable while Medical Compliance is on.")
            }
            if context.managed {
                return String(localized: "Your organisation manages the manuals available on this device. Ask your administrator about access.")
            }
            if !context.personalManuals {
                return String(localized: "My Manuals requires access. Open Settings, then My Manuals to review your plan or restore a purchase.")
            }
            if topic.id == "manual-ask" {
                if context.fieldAccess == .ready {
                    return String(localized: "Field Assist uses the manuals in the job’s vault. To ask your own My Manuals library, use a regular conversation with Field Assist off.")
                }
                if !context.manualAnswers {
                    return String(localized: "Manual answers are off. In My Manuals, turn on Use my manuals in answers.")
                }
            }
        case .glasses:
            if !context.glassesSupported {
                return String(localized: "This edition doesn’t offer glasses controls. Use the phone camera and audio controls instead.")
            }
        case .none: break
        }
        return nil
    }
}
