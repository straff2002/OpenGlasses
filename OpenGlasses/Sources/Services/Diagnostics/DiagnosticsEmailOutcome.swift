import Foundation
import MessageUI

/// How the Mail composer ended, in the terms the report screen reports back. Only `sent` means the
/// report left the phone; a draft in the Drafts folder has not reached anybody.
enum DiagnosticsEmailOutcome: Equatable {
    case sent
    case saved
    case cancelled
    case failed
}

extension DiagnosticsEmailOutcome {
    /// Mail's result code mapped onto what the screen says. Takes the raw value so a test can
    /// assert the mapping without MessageUI on screen; an error wins over whatever the code says.
    static func mail(result: Int, error: Error?) -> DiagnosticsEmailOutcome {
        if error != nil { return .failed }
        switch MFMailComposeResult(rawValue: result) {
        case .sent: return .sent
        case .saved: return .saved
        case .failed: return .failed
        default: return .cancelled
        }
    }
}
