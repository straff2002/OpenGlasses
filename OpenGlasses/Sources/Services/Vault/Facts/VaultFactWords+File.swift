import Foundation

extension VaultFactWords {

    /// Whether `url` is a file the app will read or copy as fact words (Plan MV P1): an ordinary
    /// file, never a link to somewhere else, of at most `maximumBytes`.
    static func isReadableFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else {
            return false
        }
        return values.isRegularFile == true && values.isSymbolicLink != true && (values.fileSize ?? .max) <= maximumBytes
    }
}
