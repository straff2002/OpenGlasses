import Foundation

/// Apple Music on the phone (Plan GS P0 + MusicKit phase).
///
/// Two paths, one provider:
/// - **Catalogue** (MusicKit): when the wearer has allowed Apple Music access and their account can
///   play catalogue content, play-by-name searches the whole Apple Music catalogue and plays the
///   best match on the system player.
/// - **Library** (MediaPlayer): otherwise — and whenever the catalogue finds nothing — it plays
///   from the wearer's own library, exactly as the tool always has.
///
/// It is never a dead end: a catalogue miss falls through to the library, and when the library has
/// nothing either the answer is one sentence that says why (no subscription, no access, Medical
/// Local Only). Both seams are injected; tests never reach MediaPlayer or MusicKit.
@MainActor
final class AppleMusicProvider: MusicProvider {

    let id: MusicProviderID = .appleMusic
    let capabilities: Set<MusicCapability> = [.transport, .nowPlaying, .playByName, .search, .addToLibrary]

    private let library: MusicLibraryPlaying
    private let catalog: MusicCatalogServing
    private let catalogueAllowed: () -> Bool
    private let canPromptForAccess: () -> Bool
    private let settle: () async -> Void

    /// - Parameters:
    ///   - catalogueAllowed: false under Medical Local Only — catalogue search terms go to Apple,
    ///     so they stay on the phone and only the library is searched.
    ///   - canPromptForAccess: whether the system permission prompt can be shown now (the app is
    ///     in the foreground). A locked phone cannot show it.
    ///   - settle: the pause between looks at the player after a skip (tests pass none).
    init(library: MusicLibraryPlaying,
         catalog: MusicCatalogServing,
         catalogueAllowed: @escaping () -> Bool,
         canPromptForAccess: @escaping () -> Bool,
         settle: @escaping () async -> Void = { try? await Task.sleep(for: .milliseconds(250)) }) {
        self.library = library
        self.catalog = catalog
        self.catalogueAllowed = catalogueAllowed
        self.canPromptForAccess = canPromptForAccess
        self.settle = settle
    }

    // MARK: - Catalogue access

    enum CatalogueAccess: Equatable {
        case available
        case noSubscription
        case blockedLocalOnly
        case denied
        /// Access was never asked for and the prompt cannot be shown right now.
        case needsPhone
        /// The subscription check failed (offline, service error).
        case unavailable
    }

    func catalogueAccess() async -> CatalogueAccess {
        guard catalogueAllowed() else { return .blockedLocalOnly }
        var status = catalog.authorizationStatus
        if status == .notDetermined {
            guard canPromptForAccess() else { return .needsPhone }
            status = await catalog.requestAuthorization()
        }
        switch status {
        case .authorized: break
        case .notDetermined: return .needsPhone
        case .denied, .restricted: return .denied
        }
        switch await catalog.canPlayCatalogContent() {
        case true?: return .available
        case false?: return .noSubscription
        case nil: return .unavailable
        }
    }

    // MARK: - MusicProvider

    func nowPlaying(speaker: MusicSpeaker?) async -> NowPlayingSummary? {
        await library.nowPlaying().summary
    }

    func perform(_ command: MusicCommand, speaker: MusicSpeaker?) async -> MusicCommandResult {
        if Self.usesPlayer(command), !library.isAnswering { return .failed(MusicPhraser.notAnswering) }
        switch command {
        case .play:
            library.play()
            return .done(await playingLine())
        case .pause:
            library.pause()
            return .done("Music paused.")
        case .toggle:
            // Read through the bounded reader, never `playbackState` on the main thread: that
            // waits on the music service with no limit, as `nowPlayingItem` did (builds 802, 858).
            switch await library.nowPlaying() {
            case .notAnswering:
                return .failed(MusicPhraser.notAnswering)
            case .track(let summary) where summary.state == .playing:
                library.pause()
                return .done("Music paused.")
            case .track, .nothing:
                library.play()
                return .done(await playingLine())
            }
        case .next:
            return await skip("Skipped to", fallback: "Skipped.") { library.skipToNext() }
        case .previous:
            return await skip("Going back to", fallback: "Went back.") { library.skipToPrevious() }
        case .shuffle:
            library.shuffleAll()
            return .done("Shuffling your library.")
        case .volumeUp, .volumeDown, .volumeSet:
            return .unsupported("Avenkin can't change the phone's volume. Use the volume buttons, or name a speaker.")
        case .nowPlaying:
            return await whatIsPlaying()
        case .search(let query):
            return await search(query)
        case .playByName(let request):
            return await play(request)
        case .addToLibrary(let request):
            return await addToLibrary(request)
        case .devices:
            return .unsupported(MusicPhraser.speakersNeedHomeAssistant)
        }
    }

    /// Whether the command reaches the Music app's player, as opposed to the catalogue, the library's
    /// index or nothing at all.
    static func usesPlayer(_ command: MusicCommand) -> Bool {
        switch command {
        case .volumeUp, .volumeDown, .volumeSet, .devices, .search: return false
        case .addToLibrary(let request): return request == nil
        default: return true
        }
    }

    private func whatIsPlaying() async -> MusicCommandResult {
        switch await accessForBrowsing() {
        case .authorized: break
        case .notDetermined: return .failed(MusicPhraser.accessNeedsPhone)
        case .denied, .restricted: return .failed(MusicPhraser.accessDenied)
        }
        let reading = await library.nowPlaying()
        if reading == .notAnswering { return .failed(MusicPhraser.notAnswering) }
        return .done(MusicPhraser.nowPlaying(reading.summary))
    }

    // MARK: - Play by name

    private func play(_ request: MusicPlayRequest) async -> MusicCommandResult {
        guard !request.phrase.isEmpty else { return .failed("What should I play?") }
        let access = await catalogueAccess()
        var catalogueFailed = false
        if access == .available {
            do {
                let candidates = try await catalog.search(term: request.searchTerm,
                                                          kinds: Self.searchKinds(for: request.kind), limit: 10)
                if let best = MusicCatalogRanker.best(for: request, among: candidates) {
                    try await catalog.play(best, shuffle: request.shuffle || best.kind == .artist)
                    return .done(MusicPhraser.playing(best))
                }
            } catch {
                catalogueFailed = true
            }
        }

        if let match = library.play(request) {
            return .done(MusicPhraser.playingFromLibrary(match))
        }

        switch access {
        case .available:
            return .failed(catalogueFailed
                           ? MusicPhraser.notInLibrary(request) + " " + MusicPhraser.catalogueUnavailable
                           : MusicPhraser.notFound(request))
        case .noSubscription:
            return .failed(MusicPhraser.needsSubscription(request))
        case .blockedLocalOnly:
            return .failed(MusicPhraser.notInLibrary(request) + " " + MusicPhraser.catalogueBlockedLocalOnly)
        case .denied:
            return .failed(MusicPhraser.accessDenied)
        case .needsPhone:
            return .failed(MusicPhraser.accessNeedsPhone)
        case .unavailable:
            return .failed(MusicPhraser.notInLibrary(request) + " " + MusicPhraser.catalogueUnavailable)
        }
    }

    /// The catalogue types a search asks for.
    static func searchKinds(for kind: MusicItemKind) -> [MusicItemKind] {
        kind == .any ? [.song, .album, .artist, .playlist, .station] : [kind]
    }

    // MARK: - Search

    private func search(_ query: String) async -> MusicCommandResult {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .failed("What should I search for?") }
        // Search needs access but not a subscription: anyone can browse the catalogue.
        if catalogueAllowed(), await accessForBrowsing() == .authorized {
            do {
                let request = MusicRequestParser.request(from: trimmed)
                let candidates = try await catalog.search(term: request.searchTerm,
                                                          kinds: Self.searchKinds(for: request.kind), limit: 10)
                let top = MusicCatalogRanker.ranked(for: request, among: candidates).prefix(5).map(\.candidate)
                if !top.isEmpty { return .done(MusicPhraser.searchResults(Array(top))) }
            } catch {
                // Fall through to the library.
            }
        }
        return .done(MusicPhraser.librarySearchResults(library.search(trimmed, limit: 5), query: trimmed))
    }

    private func accessForBrowsing() async -> MusicAccessStatus {
        var status = catalog.authorizationStatus
        if status == .notDetermined, canPromptForAccess() {
            status = await catalog.requestAuthorization()
        }
        return status
    }

    // MARK: - Add to library

    private func addToLibrary(_ request: MusicPlayRequest?) async -> MusicCommandResult {
        switch await catalogueAccess() {
        case .available: break
        case .noSubscription: return .failed(MusicPhraser.addNeedsSubscription)
        case .blockedLocalOnly: return .failed(MedicalEgressRefusal.userMessage)
        case .denied: return .failed(MusicPhraser.accessDenied)
        case .needsPhone: return .failed(MusicPhraser.accessNeedsPhone)
        case .unavailable: return .failed("Apple Music isn't answering right now. Try again in a moment.")
        }

        let candidate: MusicCatalogCandidate
        do {
            if let request, !request.phrase.isEmpty {
                let found = try await catalog.search(term: request.searchTerm,
                                                     kinds: Self.addableKinds(for: request.kind), limit: 10)
                guard let best = MusicCatalogRanker.best(for: request, among: found) else {
                    return .failed(MusicPhraser.notFound(request))
                }
                candidate = best
            } else {
                let reading = await library.nowPlaying()
                if reading == .notAnswering { return .failed(MusicPhraser.notAnswering) }
                guard let playing = reading.summary, let title = playing.title else {
                    return .failed(MusicPhraser.nothingToAdd)
                }
                guard let song = try await catalogueSong(title: title, playing) else {
                    return .failed(MusicPhraser.cannotFindToAdd(title: title, artist: playing.artist))
                }
                candidate = song
            }
        } catch {
            return .failed("Apple Music isn't answering right now. Try again in a moment.")
        }

        do {
            try await catalog.addToLibrary(candidate)
            return .done(MusicPhraser.addedToLibrary(title: candidate.title, artist: candidate.artist))
        } catch MusicCatalogFailure.alreadyInLibrary {
            return .done(MusicPhraser.alreadyInLibrary(title: candidate.title))
        } catch MusicCatalogFailure.notSubscribed {
            return .failed(MusicPhraser.addNeedsSubscription)
        } catch MusicCatalogFailure.notAuthorized {
            return .failed(MusicPhraser.accessDenied)
        } catch {
            return .failed("I couldn't add that to your library just now.")
        }
    }

    /// The catalogue's copy of what is playing: by its id when that names the same song, otherwise by
    /// its title and artist. Nil rather than a song with another title or by
    /// somebody else.
    private func catalogueSong(title: String, _ playing: NowPlayingSummary) async throws -> MusicCatalogCandidate? {
        let wanted = MusicCatalogRanker.comparable(title)
        if let id = playing.catalogID, let song = try await catalog.song(catalogID: id),
           MusicCatalogRanker.comparable(song.title) == wanted {
            return song
        }
        let request = MusicPlayRequest(kind: .song,
                                       phrase: [title, playing.artist].compactMap { $0 }.joined(separator: " "),
                                       title: title, artist: playing.artist)
        let found = try await catalog.search(term: request.searchTerm, kinds: [.song], limit: 10)
            .filter { MusicCatalogRanker.comparable($0.title) == wanted && Self.sameArtist($0.artist, playing.artist) }
        return MusicCatalogRanker.best(for: request, among: found)
    }

    /// One credit may carry guests the other leaves out ("Queen" and "Queen & David Bowie"). Whole
    /// words only: "Me" is not in "Somebody".
    private static func sameArtist(_ found: String?, _ playing: String?) -> Bool {
        guard let playing, !playing.isEmpty else { return true }
        let a = MusicRequestParser.normalizedWords(found ?? ""), b = MusicRequestParser.normalizedWords(playing)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return " \(a) ".contains(" \(b) ") || " \(b) ".contains(" \(a) ")
    }

    /// Only songs, albums and playlists can be added to a library; artists and stations cannot.
    static func addableKinds(for kind: MusicItemKind) -> [MusicItemKind] {
        switch kind {
        case .song, .album, .playlist: return [kind]
        default: return [.song, .album, .playlist]
        }
    }

    // MARK: - Helpers

    /// After play: the track's name if the player gives it, and plainly "Playing." if it does not.
    private func playingLine() async -> String {
        Self.line("Playing", await library.nowPlaying().summary) ?? "Playing."
    }

    /// Skip, and name the track skipped to. The player reports the old track for a moment, so a name
    /// is spoken only once it has changed.
    private func skip(_ prefix: String, fallback: String, _ act: () -> Void) async -> MusicCommandResult {
        let before = await library.nowPlaying()
        if before == .notAnswering { return .failed(MusicPhraser.notAnswering) }
        act()
        guard let old = before.summary else { return .done(fallback) }
        for look in 0..<4 {
            if look > 0 { await settle() }
            let now = await library.nowPlaying()
            if now == .notAnswering { break }
            if let new = now.summary, (new.title, new.artist, new.album) != (old.title, old.artist, old.album),
               let line = Self.line(prefix, new) {
                return .done(line)
            }
        }
        return .done(fallback)
    }

    private static func line(_ prefix: String, _ summary: NowPlayingSummary?) -> String? {
        guard let summary, let title = summary.title else { return nil }
        if let artist = summary.artist, !artist.isEmpty { return "\(prefix) \(title) by \(artist)." }
        return "\(prefix) \(title)."
    }
}
