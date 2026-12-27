import CoreLocation
import UIKit

/// When iOS may ask for the wearer's location: on setup's own Location row, when they ask for
/// something that needs to know where they are, or when they open or switch on something built on it.
/// Never at launch, never because setup ended, and never for work the app begins by itself.
enum LocationAsk {
    static func shouldAsk(status: CLAuthorizationStatus, phoneInFront: Bool) -> Bool {
        status == .notDetermined && phoneInFront
    }

    /// How long a request waits for the question to be answered, and then for the first position.
    /// Together they leave a tool on the router's 30 seconds time to do its own work.
    static let answerLimit: TimeInterval = 15
    static let firstFixLimit: TimeInterval = 5

    static let needsPermissionLine = "Avenkin needs permission to use the location first. Tell the user to open Avenkin on their iPhone, answer iOS's question about location there, and ask again."
}

/// Whether a permission question would be seen now. Never in unit tests: nobody is there to answer.
enum PermissionMoment {
    @MainActor static var phoneInFront: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            && UIApplication.shared.applicationState == .active
    }
}
