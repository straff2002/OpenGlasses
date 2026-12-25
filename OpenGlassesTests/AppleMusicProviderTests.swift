import XCTest
@testable import OpenGlasses

/// Plan GS — Apple Music: catalogue when subscribed, library otherwise, never a dead end.
/// Both seams are fakes; nothing reaches MediaPlayer or MusicKit.
@MainActor
final class AppleMusicProviderTests: XCTestCase {

    private var library: FakeMusicLibrary!
    private var catalog: FakeMusicCatalog!
    private var localOnly = false
    private var foreground = true

    override func setUp() async throws {
        library = FakeMusicLibrary()
        catalog = FakeMusicCatalog()
        localOnly = false
        foreground = true
    }

    private func provider() -> AppleMusicProvider {
        AppleMusicProvider(library: library, catalog: catalog,
                           catalogueAllowed: { [unowned self] in !self.localOnly },
                           canPromptForAccess: { [unowned self] in self.foreground },
                           settle: {})
    }

    private func play(_ phrase: String, kind: MusicItemKind = .any) async -> MusicCommandResult {
        await provider().perform(.playByName(MusicRequestParser.request(from: phrase, kind: kind)), speaker: nil)
    }

    func testSubscriberPlaysTheBestCatalogueMatch() async {
        catalog.results = [MusicFixtures.song("Hallelujah", by: "Pentatonix", rank: 0),
                           MusicFixtures.song("Hallelujah", by: "Jeff Buckley", rank: 1)]
        let result = await play("Hallelujah by Jeff Buckley")
        XCTAssertEqual(result, .done("Playing Hallelujah by Jeff Buckley."))
        XCTAssertEqual(catalog.played.first?.0.artist, "Jeff Buckley")
        XCTAssertTrue(library.playedRequests.isEmpty, "the library is not touched when the catalogue plays")
    }

    func testExplicitKindNarrowsTheCatalogueSearch() async {
        catalog.results = [MusicFixtures.item(.album, "Rumours", artist: "Fleetwood Mac")]
        _ = await play("Rumours", kind: .album)
        XCTAssertEqual(catalog.searches.first?.kinds, [.album])
        XCTAssertEqual(catalog.played.first?.0.kind, .album)
    }

    func testArtistPlaysShuffled() async {
        catalog.results = [MusicFixtures.item(.artist, "Radiohead")]
        _ = await play("Radiohead", kind: .artist)
        XCTAssertEqual(catalog.played.first?.1, true)
    }

    func testNoSubscriptionPlaysFromTheLibrary() async {
        catalog.subscription = false
        library.playResult = MusicLibraryMatch(kind: .song, title: "Rumours", artist: "Fleetwood Mac", trackCount: 1)
        let result = await play("Rumours")
        XCTAssertEqual(result.outcome, .done)
        XCTAssertTrue(catalog.searches.isEmpty, "no catalogue search without a subscription")
        XCTAssertEqual(library.playedRequests.count, 1)
    }

    func testNoSubscriptionAndNoLibraryMatchSaysWhyInOneSentence() async {
        catalog.subscription = false
        let result = await play("Rumours")
        XCTAssertEqual(result.outcome, .failed)
        XCTAssertTrue(result.spoken.contains("needs an Apple Music subscription"), result.spoken)
        XCTAssertEqual(result.spoken.filter { $0 == "." }.count, 1, result.spoken)
    }

    func testCatalogueMissFallsThroughToTheLibrary() async {
        catalog.results = [MusicFixtures.song("Something Else", by: "Nobody")]
        library.playResult = MusicLibraryMatch(kind: .song, title: "Home Demo", artist: nil, trackCount: 1)
        let result = await play("Home Demo")
        XCTAssertEqual(result, .done("Playing Home Demo from your library."))
    }

    func testCatalogueErrorFallsThroughToTheLibrary() async {
        catalog.searchError = .unavailable
        library.playResult = MusicLibraryMatch(kind: .artist, title: "Queen", artist: nil, trackCount: 40)
        let result = await play("Queen", kind: .artist)
        XCTAssertEqual(result, .done("Shuffling 40 songs by Queen from your library."))
    }

    func testMedicalLocalOnlyKeepsSearchTermsOnThePhone() async {
        localOnly = true
        catalog.results = [MusicFixtures.song("Rumours", by: "Fleetwood Mac")]
        let result = await play("Rumours")
        XCTAssertTrue(catalog.searches.isEmpty)
        XCTAssertTrue(result.spoken.contains("Medical Local Only"), result.spoken)
    }

    func testAccessIsAskedForOnlyInTheForeground() async {
        catalog.authorizationStatus = .notDetermined
        foreground = false
        let background = await play("Rumours")
        XCTAssertEqual(catalog.requestedAuthorization, 0)
        XCTAssertEqual(background.spoken, MusicPhraser.accessNeedsPhone)

        foreground = true
        catalog.results = [MusicFixtures.song("Rumours", by: "Fleetwood Mac")]
        let foregroundResult = await play("Rumours")
        XCTAssertEqual(catalog.requestedAuthorization, 1)
        XCTAssertEqual(foregroundResult.outcome, .done)
    }

    func testDeniedAccessPointsToSettings() async {
        catalog.authorizationStatus = .denied
        let result = await play("Rumours")
        XCTAssertEqual(result.spoken, MusicPhraser.accessDenied)
    }

    func testAddWhatIsPlayingToTheLibrary() async {
        library.current = NowPlayingSummary(title: "Blinding Lights", artist: "The Weeknd", state: .playing,
                                            provider: .appleMusic, catalogID: "1488408568")
        catalog.songsByID["1488408568"] = MusicFixtures.song("Blinding Lights", by: "The Weeknd", id: "1488408568")
        let result = await provider().perform(.addToLibrary(nil), speaker: nil)
        XCTAssertEqual(result, .done("Added Blinding Lights by The Weeknd to your library."))
        XCTAssertEqual(catalog.added.map(\.id), ["1488408568"])
    }

    func testAddingSomethingAlreadyThereSaysSo() async {
        catalog.results = [MusicFixtures.song("Rumours", by: "Fleetwood Mac")]
        catalog.addError = .alreadyInLibrary
        let result = await provider().perform(.addToLibrary(MusicRequestParser.request(from: "Rumours")), speaker: nil)
        XCTAssertEqual(result, .done("Rumours is already in your library."))
    }

    func testAddingNeedsASubscription() async {
        catalog.subscription = false
        let result = await provider().perform(.addToLibrary(nil), speaker: nil)
        XCTAssertEqual(result.spoken, MusicPhraser.addNeedsSubscription)
    }

    private func track(_ title: String, by artist: String, id: String? = nil) -> NowPlayingSummary {
        NowPlayingSummary(title: title, artist: artist, state: .playing, provider: .appleMusic, catalogID: id)
    }

    func testTheIdOfAnotherSongIsNotAddedAndTheTitleIsSearchedInstead() async {
        library.current = track("Dreams", by: "Fleetwood Mac", id: "42")
        catalog.songsByID["42"] = MusicFixtures.song("Somebody Else's Song", by: "Nobody", id: "42")
        catalog.results = [MusicFixtures.song("Dreams", by: "The Cranberries", rank: 0),
                           MusicFixtures.song("Dreams", by: "Fleetwood Mac", rank: 1)]
        let result = await provider().perform(.addToLibrary(nil), speaker: nil)
        XCTAssertEqual(result, .done("Added Dreams by Fleetwood Mac to your library."))
        XCTAssertEqual(catalog.added.map(\.artist), ["Fleetwood Mac"])
    }

    func testASongTheCatalogueDoesNotHaveIsNotSwappedForAnother() async {
        library.current = track("Home Demo", by: "Me")
        catalog.results = [MusicFixtures.song("Home", by: "Somebody"), MusicFixtures.song("Home Demo", by: "Somebody")]
        let result = await provider().perform(.addToLibrary(nil), speaker: nil)
        XCTAssertEqual(result, .failed(MusicPhraser.cannotFindToAdd(title: "Home Demo", artist: "Me")))
        XCTAssertTrue(catalog.added.isEmpty)
    }

    func testAnArtistCreditedWithGuestsIsTheSameArtist() async {
        library.current = track("Under Pressure", by: "Queen")
        catalog.results = [MusicFixtures.song("Under Pressure", by: "Queen & David Bowie")]
        let result = await provider().perform(.addToLibrary(nil), speaker: nil)
        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(catalog.added.map(\.artist), ["Queen & David Bowie"])
    }

    func testTransportUsesTheLibraryPlayer() async {
        library.current = track("Karma Police", by: "Radiohead")
        library.afterSkip = track("Creep", by: "Radiohead")
        let apple = provider()
        let skipped = await apple.perform(.next, speaker: nil)
        XCTAssertEqual(skipped, .done("Skipped to Creep by Radiohead."))
        let paused = await apple.perform(.pause, speaker: nil)
        XCTAssertEqual(paused, .done("Music paused."))
        let toggled = await apple.perform(.toggle, speaker: nil)
        XCTAssertEqual(toggled, .done("Playing Creep by Radiohead."))
        _ = await apple.perform(.shuffle, speaker: nil)
        XCTAssertEqual(library.calls, ["next", "pause", "play", "shuffleAll"])
        let volume = await apple.perform(.volumeUp, speaker: nil)
        XCTAssertEqual(volume.outcome, .unsupported)
    }

    func testASkipWaitsForTheNewTrackAndNeverNamesTheOldOne() async {
        library.current = track("Karma Police", by: "Radiohead")
        library.afterSkip = track("Creep", by: "Radiohead")
        library.staleReadsAfterSkip = 2
        let slow = await provider().perform(.next, speaker: nil)
        XCTAssertEqual(slow, .done("Skipped to Creep by Radiohead."))

        library.afterSkip = nil
        let unchanged = await provider().perform(.previous, speaker: nil)
        XCTAssertEqual(unchanged, .done("Went back."))
    }

    // MARK: - The Music app does not answer (builds 802 and 858)

    func testPlayStillAnswersWhenTheTrackCannotBeRead() async {
        library.readsHang = true
        let result = await provider().perform(.play, speaker: nil)
        XCTAssertEqual(result, .done("Playing."))
        XCTAssertEqual(library.calls, ["play"])
    }

    func testAStuckPlayerIsLeftAloneAndSaidPlainly() async {
        library.isAnswering = false
        let commands: [MusicCommand] = [.play, .pause, .toggle, .next, .previous, .shuffle, .nowPlaying, .addToLibrary(nil),
                                        .playByName(MusicRequestParser.request(from: "Dreams"))]
        for command in commands {
            let result = await provider().perform(command, speaker: nil)
            XCTAssertEqual(result, .failed(MusicPhraser.notAnswering), "\(command)")
        }
        XCTAssertEqual(library.calls, [])
        XCTAssertEqual(library.reads, 0)
        XCTAssertTrue(library.playedRequests.isEmpty)
        XCTAssertTrue(catalog.played.isEmpty)
        let volume = await provider().perform(.volumeUp, speaker: nil)
        XCTAssertEqual(volume.outcome, .unsupported, "needs no player, so its own answer stands")
    }

    func testASkipThatCannotReadThePlayerFirstDoesNotTouchIt() async {
        library.readsHang = true
        let result = await provider().perform(.next, speaker: nil)
        XCTAssertEqual(result, .failed(MusicPhraser.notAnswering))
        XCTAssertEqual(library.calls, [])
    }

    /// Play/pause decides from the bounded reader's state, never from `playbackState` on the main
    /// thread, which waits on the music service with no limit.
    func testToggleReadsThePlayerFirstAndPausesWhatIsPlaying() async {
        library.current = track("Karma Police", by: "Radiohead")
        let result = await provider().perform(.toggle, speaker: nil)
        XCTAssertEqual(result, .done("Music paused."))
        XCTAssertEqual(library.calls, ["pause"])
        XCTAssertGreaterThan(library.reads, 0)
    }

    func testToggleStartsWhatIsPausedOrNothingAtAll() async {
        var paused = track("Karma Police", by: "Radiohead")
        paused.state = .paused
        library.current = paused
        let resumed = await provider().perform(.toggle, speaker: nil)
        XCTAssertEqual(resumed, .done("Playing Karma Police by Radiohead."))

        library.current = nil
        library.calls = []
        let started = await provider().perform(.toggle, speaker: nil)
        XCTAssertEqual(started, .done("Playing."))
        XCTAssertEqual(library.calls, ["play"])
    }

    func testToggleThatCannotReadThePlayerDoesNotTouchIt() async {
        library.readsHang = true
        let result = await provider().perform(.toggle, speaker: nil)
        XCTAssertEqual(result, .failed(MusicPhraser.notAnswering))
        XCTAssertEqual(library.calls, [])
    }

    func testWhatIsPlayingSaysNoAnswerNoAccessAndNothingApart() async {
        let nothing = await provider().perform(.nowPlaying, speaker: nil)
        XCTAssertEqual(nothing, .done(MusicPhraser.nothingPlaying))
        catalog.authorizationStatus = .denied
        let denied = await provider().perform(.nowPlaying, speaker: nil)
        XCTAssertEqual(denied, .failed(MusicPhraser.accessDenied))
        catalog.authorizationStatus = .notDetermined
        foreground = false
        let locked = await provider().perform(.nowPlaying, speaker: nil)
        XCTAssertEqual(locked, .failed(MusicPhraser.accessNeedsPhone))
        catalog.authorizationStatus = .authorized
        library.readsHang = true
        let stuck = await provider().perform(.nowPlaying, speaker: nil)
        XCTAssertEqual(stuck, .failed(MusicPhraser.notAnswering))
    }
}
