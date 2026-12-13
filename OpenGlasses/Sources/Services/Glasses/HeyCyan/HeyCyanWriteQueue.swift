import Foundation

/// A serialised write queue for the serial characteristic. Pure: the BLE transport asks it what to
/// write next and tells it when the link can take more.
///
/// Whole frames go in; MTU-sized chunks come out, strictly in order, one frame's chunks never
/// interleaved with another's. Write-without-response is used when the characteristic offers it
/// (it does on known units), else write-with-response, where the next chunk waits for the write
/// callback. The chunk size is the peripheral's `maximumWriteValueLength` for that write type,
/// logged by the transport (one client needed an ATT MTU of at least 49 for audio and 106 for the
/// version reply); until it is known, the 20-byte floor.
struct HeyCyanWriteQueue: Equatable {

    enum WriteType: String, Equatable, Sendable {
        case withoutResponse
        case withResponse
    }

    var writeType: WriteType = .withoutResponse
    private(set) var chunkSize = CapturePacket.minimumWriteLength
    private(set) var pending: [[UInt8]] = []
    /// Waiting for a with-response write's callback.
    private(set) var awaitingAcknowledgement = false

    init() {}

    mutating func setMaximumWriteLength(_ length: Int) {
        chunkSize = max(CapturePacket.minimumWriteLength, length)
    }

    mutating func enqueue(frame: [UInt8]) {
        guard !frame.isEmpty else { return }
        pending.append(contentsOf: stride(from: 0, to: frame.count, by: chunkSize).map {
            Array(frame[$0..<min($0 + chunkSize, frame.count)])
        })
    }

    /// The next chunk to write, if the link can take it now. `canSendWithoutResponse` is
    /// CoreBluetooth's flow-control answer for write-without-response.
    mutating func next(canSendWithoutResponse: Bool) -> [UInt8]? {
        guard !pending.isEmpty else { return nil }
        switch writeType {
        case .withoutResponse:
            guard canSendWithoutResponse else { return nil }
        case .withResponse:
            guard !awaitingAcknowledgement else { return nil }
            awaitingAcknowledgement = true
        }
        return pending.removeFirst()
    }

    /// A with-response write completed.
    mutating func acknowledged() { awaitingAcknowledgement = false }

    mutating func clear() {
        pending.removeAll()
        awaitingAcknowledgement = false
    }
}
