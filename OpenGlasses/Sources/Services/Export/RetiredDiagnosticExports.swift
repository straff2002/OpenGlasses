import Foundation

/// `Caches/DiagnosticExports`, where Export Diagnostics put its file until the report screen
/// replaced it (Plan NO). Nothing is written there now, so anything in it was left by an earlier
/// build. No share can still be using it, so there's no hour to wait out: it all goes at launch.
enum RetiredDiagnosticExports {

    static let rootDirectoryName = "DiagnosticExports"

    /// Removes every file left there, and returns how many sessions that was.
    @discardableResult
    static func removeAll(store: ProtectedExportFileStore? = nil) -> Int {
        let store = store ?? ProtectedExportFileStore(rootDirectoryName: rootDirectoryName)
        let removed = store.revokeAll()
        if removed > 0 {
            PrivacyLog.transfer(.diagnosticsExport, .scavenged, count: removed)
        }
        return removed
    }
}
