import Foundation

/// The copy the system makes of a file it hands to the app.
///
/// A file tapped in Files is opened where it is (`LSSupportsOpeningDocumentsInPlace`) and belongs to
/// the person: it is read and left alone. One that arrives by AirDrop, Mail or a share sheet is
/// copied into the app's container first, and once it has been read that copy is only a second,
/// forgotten set of somebody's job, tour or stock.
enum OpenedFileCopy {

    /// Deletes `url` if it is the system's copy. Anything else is left where it is.
    static func discard(_ url: URL) {
        guard isSystemCopy(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Whether `url` sits directly in one of the two folders the system copies into.
    static func isSystemCopy(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let folder = path(url.deletingLastPathComponent())
        return inboxes.contains { path($0) == folder }
    }

    /// `Documents/Inbox`, and `tmp/<bundle id>-Inbox`, which is where a share sheet's copy goes.
    static var inboxes: [URL] {
        let files = FileManager.default
        var folders = files.urls(for: .documentDirectory, in: .userDomainMask).prefix(1).map {
            $0.appendingPathComponent("Inbox", isDirectory: true)
        }
        if let bundle = Bundle.main.bundleIdentifier {
            folders.append(files.temporaryDirectory.appendingPathComponent("\(bundle)-Inbox", isDirectory: true))
        }
        return folders
    }

    /// One spelling for a folder: the system says `/private/var` in some places and `/var` in others.
    private static func path(_ folder: URL) -> String {
        folder.resolvingSymlinksInPath().standardizedFileURL.path
    }
}
