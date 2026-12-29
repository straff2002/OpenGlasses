import Foundation
import UIKit

/// A drawn picture for one photo turn (Plan PG): some red circles on grey, 1 to 5 of them, in a
/// shape that changes from turn to turn, as the wearer's photos do. Drawn, so no photo of anyone or
/// anywhere is needed, and the right answer is known.
struct PhotoTurnPicture {
    let circles: Int
    let size: CGSize

    init(turn: Int) {
        circles = 1 + (turn * 3) % 5
        let sizes = [CGSize(width: 1512, height: 2016), CGSize(width: 1280, height: 720), CGSize(width: 720, height: 1280)]
        size = sizes[turn % sizes.count]
    }

    func jpeg() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.8, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.red.setFill()
            let step = size.width / CGFloat(circles + 1)
            let side = min(step, size.height) * 0.6
            for index in 1...circles {
                context.cgContext.fillEllipse(in: CGRect(x: step * CGFloat(index) - side / 2,
                                                         y: size.height / 2 - side / 2, width: side, height: side))
            }
        }
        return picture.jpegData(compressionQuality: 0.85) ?? Data()
    }

    func isAnswered(by reply: String) -> Bool {
        let words = ["one", "two", "three", "four", "five"]
        let said = reply.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return said.contains(String(circles)) || said.contains(words[circles - 1])
    }
}

/// Documents/photo-turns.jsonl: counts, times and memory. No reply is kept.
struct PhotoTurnLog {
    private struct Line: Encodable {
        var model: String
        var turn: Int
        var state: String
        var seconds: Double?
        var replyCharacters: Int?
        var right: Bool?
        var error: String?
        var footprintMegabytes: Int
        var thermal: Int
        var at: Date
    }

    let modelID: String
    private let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("photo-turns.jsonl")

    init(modelID: String) { self.modelID = modelID }

    func started(_ turn: Int) { write(turn, "started") }

    func finished(_ turn: Int, seconds: Double, characters: Int, right: Bool) {
        write(turn, "finished", seconds: seconds, characters: characters, right: right)
    }

    func failed(_ turn: Int, seconds: Double, error: Error) {
        write(turn, "failed", seconds: seconds, error: String(describing: type(of: error)))
    }

    private func write(_ turn: Int, _ state: String, seconds: Double? = nil, characters: Int? = nil,
                       right: Bool? = nil, error: String? = nil) {
        let line = Line(model: modelID, turn: turn, state: state, seconds: seconds, replyCharacters: characters,
                        right: right, error: error,
                        footprintMegabytes: Int(MemoryHeadroom.appFootprintBytes() / 1_048_576),
                        thermal: ProcessInfo.processInfo.thermalState.rawValue, at: Date())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let encoded = try? encoder.encode(line) else { return }
        let row = encoded + Data("\n".utf8)
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? row.write(to: url)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: row)
        // On the disk before the next turn: the process may not live to close the file.
        try? handle.synchronize()
    }
}
