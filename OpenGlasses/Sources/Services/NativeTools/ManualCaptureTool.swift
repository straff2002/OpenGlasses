import Foundation

@MainActor
final class ManualCaptureTool: NativeTool {
    let name = "manual_capture"
    let description = "Photograph a paper manual with the phone's document camera. 'start' opens a request on the phone; the technician must photograph and save the pages. 'status' or 'list' reads local captures and recognition progress; 'discard' with the exact capture id forgets it. These are unreviewed photographed manuals, not pool-approved documents. Recognition reads text only; verify numbers and diagrams against the photographed page. Never photograph customer paperwork or service logs."
    let parametersSchema: [String:Any] = ["type":"object","properties":[
        "action":["type":"string","enum":["start","status","list","discard"]],
        "title":["type":"string"],"id":["type":"string"]],"required":["action"]]
    func execute(args:[String:Any]) async throws -> String {
        switch args["action"] as? String {
        case "start": ActivityToolReporting.title("Didn't open the camera for a manual")
        case "discard": ActivityToolReporting.title("Didn't remove a photographed manual")
        default: ActivityToolReporting.noRow()
        }
        if !ManualAuthority.isWork {
            let action = args["action"] as? String ?? "status"
            if action == "start" {
                let capture = PersonalManualCapture.shared
                let waiting = capture.request?.id
                let reply = await capture.start(title: args["title"] as? String ?? "Photographed manual")
                if let opened = capture.request?.id, opened != waiting {
                    ActivityToolReporting.title("Opened the camera for pages of a manual")
                }
                return reply
            }
            if action == "discard", let id = args["id"] as? String,
               let manual = PersonalManualLibrary.shared.manuals.first(where: { $0.id == id && $0.document.personalCapture == true }) {
                await PersonalManualLibrary.shared.remove(manual)
                if !PersonalManualLibrary.shared.manuals.contains(where: { $0.id == id }) {
                    ActivityToolReporting.title("Removed a photographed manual")
                }
                return PersonalManualLibrary.shared.status
            }
            guard PersonalManualLibrary.canManage else { return MyManualsPaywallCopy.locked }
            return PersonalManualLibrary.shared.manuals.filter { $0.document.personalCapture == true }
                .map { "\($0.id): \($0.document.title)" }.joined(separator: "; ")
                + " " + PersonalManualCapture.shared.status
        }
        let service = ManualCaptureService.shared
        let action = args["action"] as? String ?? "status"
        if action == "discard" {
            guard let id = args["id"] as? String else { return "Name the exact photographed-manual id to forget." }
            // Forgetting an id that names nothing succeeds, so only one that was there counts.
            let known = service.holds(id)
            do {
                try service.discard(id)
                if known { ActivityToolReporting.title("Removed a photographed manual") }
                return service.status
            }
            catch { return "The manual could not be fully removed. Unlock the phone and try again." }
        }
        guard CapturedManualCatalog.mayUse else { return "Photographed manuals are unavailable under the current Field Assist, privacy or organisation policy." }
        switch action {
        case "start":
            let waiting = service.request != nil
            let reply = service.start(title: args["title"] as? String)
            if !waiting, service.request != nil {
                ActivityToolReporting.title("Opened the camera for pages of a manual")
            }
            return reply
        case "status","list":return service.list().isEmpty ? "No photographed manuals are saved." : service.list()
        default:return "Use start, status, list or discard."
        }
    }
}
