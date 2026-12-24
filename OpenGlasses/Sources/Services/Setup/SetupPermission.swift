import AVFoundation
import CoreLocation
import Foundation
import HomeKit
import Speech
#if !AVENKIN_PHONE_ONLY
import CoreBluetooth
#endif

/// The permissions setup asks for, how each one stands, and the words for it. The view reads the
/// system's status and asks; what a status means and what is said about it is decided here.
enum SetupPermission: CaseIterable, Hashable {
    case microphone, speechRecognition, location, bluetooth, homeData, camera

    enum Status: Equatable, CaseIterable {
        /// iOS hasn't asked, or hasn't had an answer.
        case notAnswered
        case allowed
        /// The wearer said no. iOS won't ask again.
        case refused
        /// Screen Time or a device profile decides it, so the wearer was never asked.
        case restricted
        /// It couldn't be set up at all, whatever the wearer allows.
        case unavailable

        var isAllowed: Bool { self == .allowed }
        /// The row can only be changed in iOS Settings, so it offers that instead of asking.
        var isChangedInSettings: Bool { self == .refused || self == .restricted }
    }

    /// The name used in a sentence.
    var spokenName: String {
        switch self {
        case .microphone: return String(localized: "Microphone")
        case .speechRecognition: return String(localized: "Speech recognition")
        case .location: return String(localized: "Location")
        case .bluetooth: return String(localized: "Bluetooth")
        case .homeData: return String(localized: "Home data")
        case .camera: return String(localized: "Camera")
        }
    }

    /// How the permission stands, in words, for each status.
    func line(for status: Status) -> String {
        switch status {
        case .allowed:
            if self == .bluetooth { return String(localized: "Bluetooth is ready") }
            return String(localized: "\(spokenName) access granted")
        case .refused:
            return String(localized: "\(spokenName) access not granted. iOS only asks once, so the row now offers an Open Settings button instead.")
        case .restricted:
            return String(localized: "\(spokenName) access is blocked on this iPhone, by Screen Time or by whoever manages it. The row now offers an Open Settings button instead.")
        case .notAnswered:
            return String(localized: "\(spokenName) access has no answer yet. Use the Grant button to ask again.")
        case .unavailable:
            if self == .bluetooth {
                return String(localized: "Bluetooth couldn't be set up, so glasses can't connect yet. Finish setup, close Avenkin and open it again, then connect them in Settings › Devices & Privacy › Glasses.")
            }
            return String(localized: "\(spokenName) couldn't be set up")
        }
    }

    /// The accessible name of a row's button. The button and any sentence that names it both read
    /// it from here, so a sentence can't name a button that isn't there.
    static func grantLabel(for rowTitle: String) -> String {
        String(localized: "Grant \(rowTitle) access")
    }
}

extension SetupPermission.Status {
    /// Microphone and camera.
    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .allowed
        case .denied: self = .refused
        case .restricted: self = .restricted
        case .notDetermined: self = .notAnswered
        @unknown default: self = .notAnswered
        }
    }

    init(_ status: SFSpeechRecognizerAuthorizationStatus) {
        switch status {
        case .authorized: self = .allowed
        case .denied: self = .refused
        case .restricted: self = .restricted
        case .notDetermined: self = .notAnswered
        @unknown default: self = .notAnswered
        }
    }

    init(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: self = .allowed
        case .denied: self = .refused
        case .restricted: self = .restricted
        case .notDetermined: self = .notAnswered
        @unknown default: self = .notAnswered
        }
    }

    /// Home data. Nil is a HomeKit manager that doesn't exist yet: creating it is what asks.
    init(home status: HMHomeManagerAuthorizationStatus?) {
        guard let status, !status.isEmpty else { self = .notAnswered; return }
        if status.contains(.authorized) {
            self = .allowed
        } else {
            self = status.contains(.restricted) ? .restricted : .refused
        }
    }

    #if !AVENKIN_PHONE_ONLY
    /// Bluetooth is two facts: whether the glasses' SDK could be set up, and whether iOS lets the
    /// app use Bluetooth. `setupFailed` is a set-up that was tried and didn't work.
    init(bluetooth authorization: CBManagerAuthorization, configured: Bool, setupFailed: Bool) {
        guard configured else { self = setupFailed ? .unavailable : .notAnswered; return }
        switch authorization {
        case .denied: self = .refused
        case .restricted: self = .restricted
        default: self = .allowed
        }
    }
    #endif
}
