import Foundation

/// The waits between tries at a Bluetooth link that dropped, shared by everything this app connects to
/// itself. How many tries there are, and what ends them, is each device's own policy.
enum LinkReconnectDelays {
    static let seconds: [TimeInterval] = [2, 5, 15, 30, 60]
}
