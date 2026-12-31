import Foundation
import Photos
import UIKit

/// The pure half of the Glasses-album save path: which authorization states may save, which album
/// a save should target given what the identifier cache and a title lookup found, and whether a
/// failed create was PhotoKit's "an album with that title already exists" race.
///
/// No PhotoKit calls happen here, so all of it is unit-testable headless; `GlassesPhotoAlbum` is
/// the thin edge that talks to the library.
enum GlassesPhotoAlbumPolicy {

    /// Whether a save may proceed under this authorization status.
    ///
    /// `.limited` counts, as it did before the consolidation: the wearer has granted access to a
    /// selection and adding new assets still works. Album *targeting* may not, which the save path
    /// handles by falling back to an untargeted save rather than by refusing.
    static func canSave(_ status: PHAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .limited:
            return true
        case .notDetermined, .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    /// Where the next save should get its album from.
    enum Resolution: Equatable {
        /// The cached local identifier still resolves — use it, no title lookup needed. This is
        /// the steady state, and the reason the cache exists: a title fetch on every save is both
        /// slower and ambiguous once the wearer has an album of their own with the same name.
        case useCached(String)
        /// No usable cached identifier, but an album with our title exists — adopt it and cache
        /// its identifier so the next save takes the fast path.
        case adoptFoundByTitle
        /// Nothing to adopt: create the album (and cache what comes back).
        case create
    }

    static func resolution(cachedIdentifier: String?,
                           cachedAlbumStillExists: Bool,
                           albumFoundByTitle: Bool) -> Resolution {
        if let cachedIdentifier, cachedAlbumStillExists { return .useCached(cachedIdentifier) }
        return albumFoundByTitle ? .adoptFoundByTitle : .create
    }

    /// The error code PhotoKit reports when a collection with that title already exists. Two saves
    /// racing the first-ever create both try; the loser has to adopt the winner's album instead of
    /// logging a failure and dropping the asset loose in the library.
    static let albumAlreadyExistsCode = 3311

    static func isAlbumAlreadyExists(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == PHPhotosErrorDomain && nsError.code == albumAlreadyExistsCode
    }

    /// A word for an authorization status, for the on-screen diagnostics panel. "Photo library
    /// access denied" was the only thing a failed save ever said, which cannot tell apart a wearer
    /// who declined, a device where the library is restricted, and a prompt that was never
    /// presented at all — three cases that look identical from the outside and need completely
    /// different answers.
    static func describe(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .limited: return "limited"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not determined"
        @unknown default: return "unknown"
        }
    }

    /// The same distinction in the logging vocabulary: one word, no spaces, so `PrivacyToken`
    /// keeps it rather than dropping "not determined" as sentence-shaped. It lives beside
    /// `describe` so the panel's prose and the log's token cannot drift apart.
    static func statusToken(_ status: PHAuthorizationStatus) -> PrivacyToken {
        switch status {
        case .authorized: return PrivacyToken("authorized")
        case .limited: return PrivacyToken("limited")
        case .denied: return PrivacyToken("denied")
        case .restricted: return PrivacyToken("restricted")
        case .notDetermined: return PrivacyToken("notDetermined")
        @unknown default: return PrivacyToken("unknown")
        }
    }
}

/// How a save to the photo library ended.
///
/// Three outcomes rather than a Bool, because "it didn't save" is not one thing: a library the
/// wearer has never been asked about, one they said no to, and a change request that failed all
/// need to be told apart — the first two are answered in Settings and the third is not.
enum PhotoLibrarySaveResult: Equatable, Sendable {
    case saved
    /// Authorization does not allow adding — carries the status seen so the caller can say which.
    case notPermitted(PHAuthorizationStatus)
    /// Authorized, but the asset did not land.
    case failed

    var didSave: Bool { self == .saved }
}

/// Every write this app makes to the photo library goes through here.
///
/// It used to go through two: `CameraService` and `VideoRecordingService` each carried a private
/// `fetchGlassesAlbum()` and each requested authorization itself, so the wearer could be asked for
/// the photo library twice and the two copies were free to drift apart. One place asks, one place
/// resolves the album, one place saves.
///
/// Authorization is `.readWrite`, requested exactly once — on the first save of any kind.
/// Add-only is the narrower ask and was the obvious thing to want, but album *targeting* needs
/// read access: `PHAssetCollection.fetchAssetCollections` returns nothing under `.addOnly`, so the
/// cached identifier fails to validate on every save, the title lookup finds nothing either, and
/// the create path runs again — a fresh empty "Glasses" album per photo, or none at all. Until
/// PhotoKit can target an album without reading one, readWrite-once is the honest trade.
enum GlassesPhotoAlbum {

    /// Name of the Photos album where glasses photos and recordings are saved.
    #if AVENKIN_PHONE_ONLY
    static let albumName = "Avenkin"
    #else
    static let albumName = "Glasses"
    #endif

    private static let albumIDKey = "GlassesPhotoAlbumLocalIdentifier"

    /// Reported to the on-screen diagnostics log. Set once at app start; nothing here depends on
    /// it being wired. `nonisolated(unsafe)` because this type is a namespace of statics reached
    /// from every capture path — it is assigned exactly once, before any capture can run.
    nonisolated(unsafe) static var onDebugEvent: (@Sendable (String) -> Void)?

    /// Serialises the synchronous PhotoKit work off the main thread. Serial rather than concurrent
    /// so two saves racing the first-ever create cannot both create an album.
    private static let queue = DispatchQueue(label: "openglasses.photo-album", qos: .utility)

    // MARK: - Saving

    /// Save a still image into the Glasses album. A library that has not been granted is a normal
    /// outcome here rather than an error, and it comes back distinguishable from a save that was
    /// allowed and still failed.
    @discardableResult
    static func saveImage(_ image: UIImage) async -> PhotoLibrarySaveResult {
        await saveStill { await saveDecoded(image) }
    }

    /// Save a photo as the file its camera made, so the library holds exactly those bytes: the full
    /// quality, the size, and the time and camera written in the file.
    ///
    /// `decoded` is the same photo as a picture. It is saved instead if the library refuses the file,
    /// because a re-encoded photo is better than none.
    ///
    /// A landscape version is saved as an edit of it (Plan PI): one photo in the library, shown as
    /// landscape, with the uncut one a Revert away. If the edit is refused, the uncut photo is saved
    /// and the landscape one beside it.
    @discardableResult
    static func savePhoto(_ photo: ShapedPhoto, decoded image: UIImage) async -> PhotoLibrarySaveResult {
        await saveStill {
            if let landscape = photo.landscape {
                if await saveTargetingAlbum({ editedRequest(original: photo.original, landscape: landscape) }) {
                    return true
                }
                PrivacyLog.photoLibrary(.editRefused, asset: .image)
                _ = await saveTargetingAlbum { photoRequest(landscape) }
            }
            let kept = await saveTargetingAlbum { photoRequest(photo.original) }
            if kept { return true }
            PrivacyLog.photoLibrary(.originalRefused, asset: .image)
            return await saveDecoded(image)
        }
    }

    private static func photoRequest(_ data: Data) -> PHAssetCreationRequest {
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, data: data, options: nil)
        return request
    }

    /// Names the edit, so that Photos knows it as ours and offers to undo it.
    static let landscapeEditIdentifier = "com.avenkin.landscape-photo"

    /// The original file with the landscape version as its edit. Without the edit when there is
    /// nowhere to write it: the request exists by then, so the uncut photo is saved whatever is
    /// returned. Called inside a change block, as a created asset's edit must be.
    private static func editedRequest(original: Data, landscape: Data) -> PHAssetChangeRequest {
        let request = photoRequest(original)
        guard let placeholder = request.placeholderForCreatedAsset else { return request }
        let edit = PHContentEditingOutput(placeholderForCreatedAsset: placeholder)
        edit.adjustmentData = PHAdjustmentData(formatIdentifier: landscapeEditIdentifier, formatVersion: "1",
                                               data: Data(PhotoShape.landscape.rawValue.utf8))
        do {
            try landscape.write(to: edit.renderedContentURL(for: .jpeg), options: .atomic)
        } catch {
            PrivacyLog.photoLibrary(.editRefused, asset: .image, error: SafeErrorSummary(error))
            return request
        }
        request.contentEditingOutput = edit
        return request
    }

    private static func saveDecoded(_ image: UIImage) async -> Bool {
        await saveTargetingAlbum {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }

    private static func saveStill(_ save: () async -> Bool) async -> PhotoLibrarySaveResult {
        let status = await ensureCanSave()
        guard GlassesPhotoAlbumPolicy.canSave(status) else {
            PrivacyLog.photoLibrary(.saveNotPermitted, asset: .image,
                                    status: GlassesPhotoAlbumPolicy.statusToken(status))
            report("Photo library \(GlassesPhotoAlbumPolicy.describe(status)) — image not saved")
            return .notPermitted(status)
        }
        let saved = await save()
        PrivacyLog.photoLibrary(saved ? .saved : .saveFailed, asset: .image)
        report(saved ? "Photo saved to the \(albumName) album" : "Photo library save failed")
        return saved ? .saved : .failed
    }

    /// Save a video file into the Glasses album. Callers keep their on-disk copy whatever this
    /// returns (`RecordingFiler` files to Documents before this runs).
    @discardableResult
    static func saveVideo(at url: URL) async -> PhotoLibrarySaveResult {
        let status = await ensureCanSave()
        guard GlassesPhotoAlbumPolicy.canSave(status) else {
            PrivacyLog.photoLibrary(.saveNotPermitted, asset: .video,
                                    status: GlassesPhotoAlbumPolicy.statusToken(status))
            report("Photo library \(GlassesPhotoAlbumPolicy.describe(status)) — recording not saved")
            return .notPermitted(status)
        }
        let saved = await saveTargetingAlbum {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
        PrivacyLog.photoLibrary(saved ? .saved : .saveFailed, asset: .video)
        report(saved ? "Recording saved to the \(albumName) album" : "Photo library save failed")
        return saved ? .saved : .failed
    }

    // MARK: - Authorization (the one prompt)

    /// The authorization status a save may proceed on, asking for it if it has never been asked.
    ///
    /// Runs on the main actor. Presenting the system prompt is UI work, and a request made from a
    /// background context is exactly the shape of failure the field report showed: no prompt ever
    /// appeared on a fresh install, every save declined, nothing said. The status seen is returned
    /// rather than a Bool so the caller can be specific about why nothing landed.
    @MainActor
    private static func ensureCanSave() async -> PHAuthorizationStatus {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .notDetermined else { return status }
        PrivacyLog.photoLibrary(.authorizationRequested)
        report("Asking for photo library access")
        let requested = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        PrivacyLog.photoLibrary(.authorizationSettled,
                                status: GlassesPhotoAlbumPolicy.statusToken(requested))
        report("Photo library access \(GlassesPhotoAlbumPolicy.describe(requested))")
        return requested
    }

    /// The on-screen diagnostics line. It carries prose for a human reading the debug panel on
    /// their own device; the device log gets the typed event instead, emitted at each call site
    /// where the outcome is known.
    private static func report(_ message: String) {
        onDebugEvent?(message)
    }

    // MARK: - The change request

    private static func saveTargetingAlbum(
        _ makeRequest: @escaping () -> PHAssetChangeRequest?
    ) async -> Bool {
        let album = await resolveAlbum()
        if await commit(album: album, makeRequest: makeRequest) { return true }
        guard album != nil else { return false }

        // Album targeting is the fragile half — a collection that has since been deleted fails the
        // whole change block, taking the asset with it. Forget it and save the asset loose rather
        // than lose the capture; the next save re-resolves from scratch.
        forgetCachedAlbum()
        PrivacyLog.photoLibrary(.albumRetriedUntargeted)
        return await commit(album: nil, makeRequest: makeRequest)
    }

    private static func commit(album: PHAssetCollection?,
                               makeRequest: @escaping () -> PHAssetChangeRequest?) async -> Bool {
        // PhotoKit reports an empty change block as a *successful* set of changes, so a request it
        // declined to build (an unreadable file, an asset type it won't take) would otherwise be
        // reported to the caller as a save that landed.
        let built = RequestFlag()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                guard let request = makeRequest() else { return }
                built.value = true
                if let album, let placeholder = request.placeholderForCreatedAsset {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
        } catch {
            PrivacyLog.photoLibrary(.saveFailed, error: SafeErrorSummary(error))
            return false
        }
        if !built.value {
            PrivacyLog.photoLibrary(.changeRequestUnbuildable)
        }
        return built.value
    }

    /// Carries the "did we actually build a request" answer out of the change block, which runs
    /// on PhotoKit's own queue.
    private final class RequestFlag: @unchecked Sendable {
        var value = false
    }

    // MARK: - Album resolution

    private static func resolveAlbum() async -> PHAssetCollection? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: resolveAlbumSynchronously()) }
        }
    }

    private static func resolveAlbumSynchronously() -> PHAssetCollection? {
        let cachedIdentifier = UserDefaults.standard.string(forKey: albumIDKey)
        let cachedAlbum = cachedIdentifier.flatMap { fetchAlbum(localIdentifier: $0) }
        let foundByTitle = cachedAlbum == nil ? findAlbumByTitle() : nil

        switch GlassesPhotoAlbumPolicy.resolution(cachedIdentifier: cachedIdentifier,
                                                  cachedAlbumStillExists: cachedAlbum != nil,
                                                  albumFoundByTitle: foundByTitle != nil) {
        case .useCached:
            return cachedAlbum
        case .adoptFoundByTitle:
            guard let foundByTitle else { return nil }
            cacheAlbumID(foundByTitle.localIdentifier)
            return foundByTitle
        case .create:
            forgetCachedAlbum()
            return createAlbum()
        }
    }

    private static func fetchAlbum(localIdentifier: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [localIdentifier],
                                                options: nil).firstObject
    }

    private static func findAlbumByTitle() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        return PHAssetCollection.fetchAssetCollections(with: .album,
                                                       subtype: .any,
                                                       options: options).firstObject
    }

    private static func createAlbum() -> PHAssetCollection? {
        var localIdentifier: String?
        do {
            try PHPhotoLibrary.shared().performChangesAndWait {
                let request = PHAssetCollectionChangeRequest
                    .creationRequestForAssetCollection(withTitle: albumName)
                localIdentifier = request.placeholderForCreatedAssetCollection.localIdentifier
            }
        } catch {
            if GlassesPhotoAlbumPolicy.isAlbumAlreadyExists(error), let existing = findAlbumByTitle() {
                cacheAlbumID(existing.localIdentifier)
                return existing
            }
            PrivacyLog.photoLibrary(.albumCreateFailed, error: SafeErrorSummary(error))
            return nil
        }

        guard let localIdentifier else { return nil }
        cacheAlbumID(localIdentifier)
        return fetchAlbum(localIdentifier: localIdentifier)
    }

    // MARK: - Identifier cache

    private static func cacheAlbumID(_ localIdentifier: String) {
        UserDefaults.standard.set(localIdentifier, forKey: albumIDKey)
    }

    private static func forgetCachedAlbum() {
        UserDefaults.standard.removeObject(forKey: albumIDKey)
    }
}
