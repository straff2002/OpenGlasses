import Foundation

/// How EYEVUE frames read in the frame log. The log itself is `HeyCyanFrameLog`: capped, in memory only.
///
/// Only the payloads this app understands are shown. Photo blocks and audio are counted, and of anything
/// else only the first bytes are kept, because the glasses can announce things nobody has described.
enum EyevueFrameLog {

    private static let shown: Set<UInt8> = [0x17, 0x22, 0x42, 0x45, 0x53, 0x55, 0x56, 0x57, 0x59, 0x64, 0x95]
    static let preview = 4

    static func describe(_ frame: EyevueFrame, on channel: EyevueChannel) -> String {
        let head = String(format: "%02x len %d", frame.command, frame.payload.count)
        if channel == .photo {
            if frame.command == EyevuePhotoTransfer.blockCommand {
                return "photo \(head) \(max(0, frame.payload.count - 4)) bytes withheld"
            }
            return "photo \(head) \(HeyCyanFrameLog.hex(Array(frame.payload.prefix(8))))"
        }
        if frame.command == 0x46 { return "\(head) audio withheld" }
        let limit = shown.contains(frame.command) ? 16 : preview
        let rest = frame.payload.count - limit
        return "\(head) \(HeyCyanFrameLog.hex(Array(frame.payload.prefix(limit))))"
            + (rest > 0 ? " … \(rest) bytes withheld" : "")
    }
}
