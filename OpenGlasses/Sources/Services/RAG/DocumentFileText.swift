import Foundation
import PDFKit

/// The text of a file someone adds to their documents: a PDF's text layer (PDFKit) or a UTF-8
/// text or CSV file. Shared by the chat's attach button and Settings › Documents so both take the
/// same files.
///
/// There is no OCR: a scanned PDF has no text layer and comes back empty, and the caller says it
/// couldn't read the file rather than saving an empty document.
enum DocumentFileText {
    /// The file's text, trimmed, or nil when there is none to read.
    nonisolated static func text(from url: URL) -> String? {
        let raw: String?
        if url.pathExtension.lowercased() == "pdf" {
            raw = PDFDocument(url: url)?.string
        } else {
            raw = try? String(contentsOf: url, encoding: .utf8)
        }
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
