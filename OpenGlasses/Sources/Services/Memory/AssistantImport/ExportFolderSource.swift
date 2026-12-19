import Foundation

/// The folder an export's zip unpacked to, read as the zip is (Plan NZ § Folder or zip). Safari on
/// a Mac unpacks what it downloads, and so does a tap on a zip in Files on iPhone, so a folder is
/// what many people have.
///
/// **Which folder.** The chosen one, if it directly holds a memories or conversations file;
/// otherwise the one folder directly inside it that does. Two that do is `severalExports`: two
/// exports are never mixed and none is guessed at. It never looks deeper than that, so choosing
/// Downloads or the top of iCloud Drive lists names and opens nothing.
///
/// **Which files.** Regular files only. Symbolic links, packages and hidden files are skipped, so
/// nothing outside the chosen folder is read. Listing a folder reads names and sizes; only a file a
/// reader asks for is opened (`contents(of:limit:)`), so an export's pictures and recordings never
/// are, nor is any file the readers do not know.
///
/// **iCloud Drive.** A listed file may not be on the phone yet. Each file is read through
/// `NSFileCoordinator`, on its own, which waits for that file to download; asking for the whole
/// folder could bring down hundreds of megabytes of media. One that cannot be had is
/// `folderFileUnavailable`. The read blocks, so never call it on the main thread.
struct ExportFolderSource: ExportEntrySource {

    /// How much of a folder is listed. Past either, the choice is not an export's folder and
    /// nothing is picked from the part that was seen.
    struct ListingLimits: Equatable, Sendable {
        /// Names looked at in all, in the chosen folder and the folders inside it.
        var items = 50_000
        /// Folders inside the chosen one that are listed.
        var subfolders = 500

        static let standard = ListingLimits()
    }

    let exportEntries: [ExportEntry]
    private let folder: URL

    private init(folder: URL, entries: [ExportEntry]) {
        self.folder = folder
        exportEntries = entries
    }

    // MARK: - Which folder

    static func open(_ chosen: URL, limits: ListingLimits = .standard)
        -> Result<ExportFolderSource, ExportArchiveReader.FailureReason> {
        var itemsLeft = limits.items
        let top: Listing
        switch list(chosen, itemsLeft: &itemsLeft) {
        case .success(let listing): top = listing
        case .failure(.tooManyItems): return .failure(.unknownLayout)
        case .failure(.unreadable): return .failure(.unreadableFile)
        }
        let topSource = ExportFolderSource(folder: chosen, entries: top.entries)
        if topSource.holdsAnExport { return .success(topSource) }
        guard top.subfolders.count <= limits.subfolders else { return .failure(.unknownLayout) }

        var found: ExportFolderSource?
        var someUnreadable = false
        for subfolder in top.subfolders {
            switch list(subfolder, itemsLeft: &itemsLeft) {
            case .failure(.tooManyItems): return .failure(.unknownLayout)
            case .failure(.unreadable): someUnreadable = true
            case .success(let listing):
                let source = ExportFolderSource(folder: subfolder, entries: listing.entries)
                guard source.holdsAnExport else { continue }
                if found != nil { return .failure(.severalExports) }
                found = source
            }
        }
        if let found { return .success(found) }
        // No export: the readers name what the chosen folder is instead (a manifest on its own,
        // or nothing they know), as they do for a zip. Unless one of its folders would not say.
        return someUnreadable ? .failure(.folderFileUnavailable) : .success(topSource)
    }

    private var holdsAnExport: Bool {
        let roles = ExportArchiveReader.Entries(exportEntries)
        return !roles.memoriesJSON.isEmpty || !roles.conversationsJSON.isEmpty
            || !roles.memoriesZips.isEmpty || !roles.conversationsZips.isEmpty
    }

    // MARK: - Listing

    private struct Listing {
        var entries: [ExportEntry] = []
        var subfolders: [URL] = []
    }

    private enum ListingFailure: Error { case unreadable, tooManyItems }

    private static let listedKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey, .fileSizeKey,
    ]

    /// The regular files and the folders directly in `folder`, names and sizes only.
    private static func list(_ folder: URL, itemsLeft: inout Int) -> Result<Listing, ListingFailure> {
        var failed = false
        guard let items = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(listedKeys), options: [.skipsSubdirectoryDescendants],
            errorHandler: { _, _ in failed = true; return false }) else { return .failure(.unreadable) }
        var listing = Listing()
        var waiting: [String] = []
        for case let item as URL in items {
            itemsLeft -= 1
            guard itemsLeft >= 0 else { return .failure(.tooManyItems) }
            let name = item.lastPathComponent
            guard !name.hasPrefix(".") else {
                if let standsFor = notDownloadedName(name) { waiting.append(standsFor) }
                continue
            }
            guard let values = try? item.resourceValues(forKeys: listedKeys),
                  values.isSymbolicLink != true, values.isHidden != true else { continue }
            if values.isDirectory == true {
                if values.isPackage != true, name != "__MACOSX" { listing.subfolders.append(item) }
            } else if values.isRegularFile == true {
                listing.entries.append(ExportEntry(name: name, size: values.fileSize ?? 0))
            }
        }
        guard !failed else { return .failure(.unreadable) }
        // Its size is not known until it is here; `contents(of:limit:)` holds the real bytes to the limit.
        let present = Set(listing.entries.map(\.name))
        listing.entries += waiting.filter { !present.contains($0) }.map { ExportEntry(name: $0, size: 0) }
        return .success(listing)
    }

    /// iCloud Drive may keep a hidden `.name.icloud` file in the place of `name` until `name` is
    /// downloaded. It is listed as the file it stands for, so a missing part of an export is said
    /// to be missing, not left out without a word. The hidden file itself is never opened.
    static func notDownloadedName(_ name: String) -> String? {
        let suffix = ".icloud"
        guard name.hasPrefix("."), name.hasSuffix(suffix), name.count > suffix.count + 1 else { return nil }
        return String(name.dropFirst().dropLast(suffix.count))
    }

    // MARK: - Reading

    func contents(of entry: ExportEntry, limit: Int) -> Result<Data, ExportArchiveReader.FailureReason> {
        guard entry.size <= limit else { return .failure(.entryTooLarge) }
        guard exportEntries.contains(entry) else { return .failure(.folderFileUnavailable) }
        var result: Result<Data, ExportArchiveReader.FailureReason> = .failure(.folderFileUnavailable)
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: folder.appendingPathComponent(entry.name, isDirectory: false),
            options: .withoutChanges, error: &coordinationError) { url in
            result = Self.read(url, limit: limit)
        }
        return result
    }

    /// One file's bytes, mapped where that is safe. Looked at again first: it is now downloaded,
    /// so its size is the real one, and it must still be a plain file and not a link to another.
    private static func read(_ listed: URL, limit: Int) -> Result<Data, ExportArchiveReader.FailureReason> {
        var url = listed
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            return .failure(.folderFileUnavailable)
        }
        guard (values.fileSize ?? 0) <= limit else { return .failure(.entryTooLarge) }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .failure(.folderFileUnavailable)
        }
        return data.count <= limit ? .success(data) : .failure(.entryTooLarge)
    }
}
