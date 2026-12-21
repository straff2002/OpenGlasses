import Foundation

/// One file of an export: its name, and the size it is listed with.
struct ExportEntry: Equatable, Sendable {
    let name: String
    /// Uncompressed bytes, as listed. A listing can be wrong, so a source holds the bytes it
    /// returns to the limit as well.
    let size: Int
}

/// The files of an export, whichever way it came (Plan NZ § Folder or zip): the zip the provider
/// sent (`ZipArchiveReader`), or the folder it unpacked to (`ExportFolderSource`).
///
/// `ExportArchiveReader` and `ExportConversationReader` read either through this, so a layout is
/// recognised in one place and a folder reads as its zip does. Listing opens nothing; a file is
/// opened only when a reader asks for its bytes.
protocol ExportEntrySource {
    var exportEntries: [ExportEntry] { get }

    /// The whole of one listed file, at most `limit` bytes, or the named reason it could not be had.
    func contents(of entry: ExportEntry, limit: Int) -> Result<Data, ExportArchiveReader.FailureReason>
}

extension ZipArchiveReader: ExportEntrySource {
    var exportEntries: [ExportEntry] {
        entryMetadata.map { ExportEntry(name: $0.name, size: $0.uncompressedSize) }
    }

    func contents(of entry: ExportEntry, limit: Int) -> Result<Data, ExportArchiveReader.FailureReason> {
        guard entry.size <= limit else { return .failure(.entryTooLarge) }
        guard let data = entryData(named: entry.name, maximumUncompressedSize: limit) else {
            return .failure(.unreadableEntry)
        }
        return .success(data)
    }
}

/// Opens what the wearer chose in Files as the export it is.
enum ExportEntries {

    /// A folder is listed (`ExportFolderSource`); anything else is read as a zip where it is
    /// (mapped, not copied). The caller holds any security-scoped access.
    static func open(_ url: URL) -> Result<any ExportEntrySource, ExportArchiveReader.FailureReason> {
        if isFolder(url) {
            return ExportFolderSource.open(url).map { $0 as any ExportEntrySource }
        }
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else {
            return .failure(.unreadableFile)
        }
        return open(data)
    }

    static func open(_ data: Data) -> Result<any ExportEntrySource, ExportArchiveReader.FailureReason> {
        guard let zip = ZipArchiveReader(data: data) else { return .failure(.notAZip) }
        return .success(zip)
    }

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}
