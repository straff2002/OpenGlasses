import Foundation

/// A `0x41` control reply (`docs/heycyan-protocol.md` §4.2.2, §2.3), parsed with a length check
/// before every field.
///
/// # Layout (SDK, corrected from the Plan CQ P4 reconstruction)
///
/// Payload offset 0 is the direction byte (`02`; never read), offset 1 the **data type**, and the
/// fields follow. The CQ reconstruction read offset 0 as a "sub-type" and offset 1 as an error
/// code; the vendor SDK's reply parser shows that was one byte off and that the type, not a
/// sub-type allowlist, decides which fields exist.
///
/// # What an acknowledgement means
///
/// For a work-mode reply (type `01`) the SDK reads payload 3 as a status, "`00` = accepted", and
/// payload 4 as the mode now in progress. **Hardware disagrees with using that as a failure test.**
/// Three independent captures (one of them the vendor's own app) show accepted commands answered
/// `02 01 <mode> ff ff`, and one firmware answered find-device the same way and did nothing. So:
/// a well-formed reply echoing the requested mode is *acknowledged, outcome unknown*, whatever the
/// status bytes say; the raw status and the busy / current-mode byte are kept for the log; and a
/// capture's success is decided by the photo-ready event and the photo blocks, never by this
/// reply. ``ModeAcknowledgement/sdkReading`` keeps the SDK's reading alongside, so the frame log can
/// show both.
///
/// The one reply that does mean something on its own is the **locked** reply: a one-byte payload
/// `03`, sent by glasses the vendor's app has not authorised since they last restarted (field
/// report). It is its own case so that it can never be mistaken for a short acknowledgement.
enum CaptureControlReply: Equatable {

    /// Payload exactly `03`. The authorisation gate is closed; nothing will run.
    case locked
    /// A type-`01` (work mode) reply.
    case mode(ModeAcknowledgement)
    /// `02 <type>` and nothing else: a set acknowledged with no fields (field report, BV100: the
    /// recording-limit writes were answered `02 02` and `02 06`).
    case setAcknowledged(dataType: UInt8)
    /// Type `02`: video angle and duration in seconds (SDK).
    case videoLimits(angle: UInt8, seconds: UInt16)
    /// Type `03`: the glasses' Wi-Fi IP. **Inferred position** (payload 3–6 in order); the SDK's own
    /// reading repeats a byte, and the iOS SDK rotates the octets on some units (§4.2.2).
    case wiFiIP([UInt8])
    /// Type `04`: media counts (SDK), three little-endian counts.
    case mediaCounts(photos: UInt16, videos: UInt16, audio: UInt16)
    /// Type `06`: audio-recording limit in seconds (SDK).
    case audioLimit(seconds: UInt16)
    /// Type `05` or a type the SDK does not parse: nothing to read.
    case acknowledged(dataType: UInt8)
    /// Too short to say anything, or a field the type needs is missing. **Not a failure**: a short
    /// reply says nothing about whether the command ran.
    case unreadable(payload: [UInt8])

    /// A work-mode acknowledgement. `status` and `currentMode` are nil when the reply stops before
    /// them; a missing byte is never read as zero.
    struct ModeAcknowledgement: Equatable {
        let mode: UInt8
        let status: UInt8?
        let currentMode: UInt8?

        /// How the vendor SDK would read this reply. Kept for the log only: hardware shows
        /// `.notAccepted` on commands that worked, so nothing decides on it.
        enum SDKReading: Equatable {
            case accepted(currentMode: UInt8?)
            case notAccepted(status: UInt8, currentMode: UInt8?)
            case noStatus
        }

        var sdkReading: SDKReading {
            guard let status else { return .noStatus }
            return status == 0x00 ? .accepted(currentMode: currentMode) : .notAccepted(status: status, currentMode: currentMode)
        }

        /// Whether this reply is about `requested`. An acknowledgement that echoes another mode is
        /// not an answer to the request in flight.
        func echoes(_ requested: HeyCyanMode) -> Bool { mode == requested.rawValue }
    }

    // MARK: - Layout

    private static let dataTypeOffset = 1
    private static let lockedPayload: [UInt8] = [0x03]

    static func parse(_ payload: [UInt8]) -> CaptureControlReply {
        if payload == lockedPayload { return .locked }
        guard payload.count >= 2 else { return .unreadable(payload: payload) }
        let dataType = payload[dataTypeOffset]
        if payload.count == 2 { return .setAcknowledged(dataType: dataType) }

        switch dataType {
        case 0x01:
            return .mode(ModeAcknowledgement(
                mode: payload[2],
                status: payload.count > 3 ? payload[3] : nil,
                currentMode: payload.count > 4 ? payload[4] : nil
            ))
        case 0x02:
            guard payload.count >= 5 else { return .unreadable(payload: payload) }
            return .videoLimits(angle: payload[2], seconds: le16(payload, 3))
        case 0x03:
            guard payload.count >= 7 else { return .unreadable(payload: payload) }
            return .wiFiIP(Array(payload[3...6]))
        case 0x04:
            guard payload.count >= 8 else { return .unreadable(payload: payload) }
            return .mediaCounts(photos: le16(payload, 2), videos: le16(payload, 4), audio: le16(payload, 6))
        case 0x06:
            guard payload.count >= 5 else { return .unreadable(payload: payload) }
            return .audioLimit(seconds: le16(payload, 3))
        default:
            return .acknowledged(dataType: dataType)
        }
    }

    /// Whether this reply shows the authorisation gate is open: any well-formed reply that is not
    /// the locked one. An unreadable fragment shows nothing either way.
    var showsUnlocked: Bool {
        switch self {
        case .locked, .unreadable: return false
        default: return true
        }
    }

    private static func le16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }
}
