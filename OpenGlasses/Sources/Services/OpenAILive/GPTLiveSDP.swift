import Foundation

/// What an offer must hold before it is worth posting, and whether the answer took the video.
enum GPTLiveSDP {
    enum Part: String, CaseIterable, Sendable { case audio, h264Video, dataChannel }

    static func missing(fromOffer sdp: String) -> [Part] {
        let sections = sections(in: sdp)
        return Part.allCases.filter { part in
            switch part {
            case .audio: return !sections.contains { $0.kind == "audio" }
            case .h264Video: return !sections.contains { $0.kind == "video" && $0.carriesH264 }
            case .dataChannel: return !sections.contains { $0.kind == "application" }
            }
        }
    }

    /// A refused section has port 0; one that will never carry media is `inactive`.
    static func videoAccepted(inAnswer sdp: String) -> Bool {
        sections(in: sdp).contains { section in
            section.kind == "video" && section.port != 0 && section.carriesH264
                && !section.attributes.contains("a=inactive")
        }
    }

    private struct Section {
        let kind: String
        let port: Int
        let formats: Set<String>
        var attributes: [String] = []

        /// `a=rtpmap:<pt> H264/90000`, for a payload type the media line lists.
        var carriesH264: Bool {
            attributes.contains { line in
                let prefix = "a=rtpmap:"
                guard line.hasPrefix(prefix) else { return false }
                let words = line.dropFirst(prefix.count).split(separator: " ")
                guard words.count >= 2, formats.contains(String(words[0])) else { return false }
                return words[1].uppercased() == "H264/90000"
            }
        }
    }

    private static func sections(in sdp: String) -> [Section] {
        var found: [Section] = []
        // Swift reads CRLF as one newline character, so this splits both line endings.
        for raw in sdp.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("m=") {
                let words = line.dropFirst(2).split(separator: " ").map(String.init)
                guard words.count >= 3 else { continue }
                let port = Int(words[1].split(separator: "/").first ?? "") ?? 0
                found.append(Section(kind: words[0], port: port, formats: Set(words.dropFirst(3))))
            } else if !found.isEmpty {
                found[found.count - 1].attributes.append(line)
            }
        }
        return found
    }
}
