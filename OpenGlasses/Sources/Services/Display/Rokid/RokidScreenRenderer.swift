import Foundation

/// Stable node IDs let CXR-L update only the text that changed. Actions stay on the phone.
struct RokidView: Equatable {
    let title: String
    let body: String

    private struct Node: Encodable {
        let type: String
        let props: [String: String]
        var children: [Node]?
    }

    func layout() throws -> String {
        func text(_ id: String, _ value: String, size: String) -> Node {
            Node(type: "TextView", props: [
                "id": id, "text": value, "textSize": size, "textColor": "#FF00FF00",
                "layout_width": "match_parent", "layout_height": "wrap_content"
            ])
        }
        // Rokid's schema refuses a root node without an id.
        let tree = Node(type: "LinearLayout", props: [
            "id": "root", "orientation": "vertical", "gravity": "center_vertical",
            "layout_width": "match_parent", "layout_height": "match_parent"
        ], children: [text("title", title, size: "18sp"), text("body", body, size: "16sp")])
        return String(decoding: try JSONEncoder().encode(tree), as: UTF8.self)
    }

    /// The text that differs from `old`; every node when `old` is nil.
    func changes(from old: Self?) throws -> String? {
        struct Change: Encodable {
            let action = "update"
            let id: String
            let props: [String: String]
        }
        var edits: [Change] = []
        if title != old?.title { edits.append(Change(id: "title", props: ["text": title])) }
        if body != old?.body { edits.append(Change(id: "body", props: ["text": body])) }
        guard !edits.isEmpty else { return nil }
        return String(decoding: try JSONEncoder().encode(edits), as: UTF8.self)
    }
}
