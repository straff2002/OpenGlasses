import AVFoundation
import XCTest
@testable import OpenGlasses

/// Plan OO: which sound a moment plays.
final class ConversationSoundResolverTests: XCTestCase {

    private func own(band: Double = 0.9) -> OwnSound { OwnSound(id: UUID(), seconds: 0.4, bandShare: band) }

    private func pick(_ moment: ConversationSound, _ profile: SoundProfile, thinking: Bool = true,
                      callLink: Bool = false, readable: Bool = true) -> ConversationSoundResolver.Pick {
        ConversationSoundResolver.pick(for: moment, profile: profile, thinkingSoundOn: thinking,
                                       callLink: callLink, readable: { _ in readable })
    }

    func testNothingChosenPlaysTheStandardSoundsAndASilentAnswer() {
        XCTAssertTrue(SoundProfile().isStandard)
        for callLink in [false, true] {
            for moment in ConversationSound.allCases {
                XCTAssertEqual(pick(moment, SoundProfile(), callLink: callLink),
                               moment == .answer ? .silent : .builtIn(.standard), moment.rawValue)
            }
        }
    }

    func testASetChangesEveryMomentButTheAnswer() {
        for set in SoundSet.allCases {
            let profile = SoundProfile(set: set.rawValue)
            for moment in ConversationSound.allCases {
                XCTAssertEqual(pick(moment, profile), moment == .answer ? .silent : .builtIn(set))
            }
        }
    }

    func testAMomentCanTakeAnotherSetOrNone() {
        var profile = SoundProfile(set: "soft")
        profile.choices = ["heard": "wood", "ended": "off", "answer": "bright"]
        XCTAssertEqual(pick(.heard, profile), .builtIn(.wood))
        XCTAssertEqual(pick(.ended, profile), .silent)
        XCTAssertEqual(pick(.answer, profile), .builtIn(.bright))
        XCTAssertEqual(pick(.listening, profile), .builtIn(.soft))
    }

    func testTheThinkingSoundSwitchSilencesOnlyTheWorkingSound() {
        var profile = SoundProfile()
        let sound = own()
        profile.own = ["working": sound]
        profile.choices = ["working": "own"]
        XCTAssertEqual(pick(.working, profile), .own(sound))
        XCTAssertEqual(pick(.working, profile, thinking: false), .silent)
        XCTAssertEqual(pick(.working, SoundProfile(), thinking: false), .silent)
        XCTAssertEqual(pick(.heard, SoundProfile(), thinking: false), .builtIn(.standard))
    }

    func testTheWearersSoundPlaysUnlessItCannotBeHeardOrOpened() {
        for moment in ConversationSound.allCases {
            let low = own(band: 0.05), clear = own()
            var profile = SoundProfile(set: "wood")
            profile.choices[moment.rawValue] = "own"
            profile.own[moment.rawValue] = low
            XCTAssertEqual(pick(moment, profile), .own(low), "a full-quality route carries low notes")
            XCTAssertEqual(pick(moment, profile, callLink: true), .builtIn(.wood), "a cue is never lost")
            XCTAssertEqual(pick(moment, profile, readable: false), .builtIn(.wood), "a missing file")
            profile.own[moment.rawValue] = clear
            XCTAssertEqual(pick(moment, profile, callLink: true), .own(clear))
            profile.own[moment.rawValue] = nil
            XCTAssertEqual(pick(moment, profile), .builtIn(.wood), "nothing saved")
        }
    }

    func testUnknownWordsFromANewerBuildFallBack() throws {
        let json = #"{"set":"velvet","choices":{"listening":"sparkle","sneeze":"off"},"own":{}}"#
        let profile = try JSONDecoder().decode(SoundProfile.self, from: Data(json.utf8))
        XCTAssertEqual(pick(.listening, profile), .builtIn(.standard))
        XCTAssertEqual(profile.choices["sneeze"], "off", "kept for the build that knows it")
    }

    func testEveryLengthLimit() {
        let limits = Dictionary(uniqueKeysWithValues: ConversationSound.allCases.map { ($0.rawValue, $0.longest) })
        XCTAssertEqual(limits, ["listening": 0.6, "heard": 1, "working": 8, "answer": 1, "ended": 3, "asleep": 3])
    }

    // MARK: - The answer sound

    func testTheAnswerSoundComesOnceBeforeAReplyAndNothingElse() {
        var gate = AnswerSoundGate()
        XCTAssertFalse(gate.take(before: .reply), "nothing was asked")
        gate.requestBegan()
        gate.requestBegan()
        for other in SpeechSource.allCases where other != .reply && other != .phoneAnswer {
            XCTAssertFalse(gate.take(before: other), other.rawValue)
        }
        XCTAssertTrue(gate.take(before: .reply), "a notice before the reply doesn't use it up")
        XCTAssertFalse(gate.take(before: .reply), "once")
        gate.requestBegan()
        XCTAssertTrue(gate.take(before: .phoneAnswer))
        gate.requestBegan()
        gate.close()
        XCTAssertFalse(gate.take(before: .reply), "the done tone took the reply's place")
    }

    // MARK: - Timing

    /// The numbers the app already used, for the sounds it already had.
    func testStandardSoundsKeepTodaysTiming() {
        XCTAssertEqual(ConversationSoundTiming.workingPeriod(seconds: ThinkingSoundVoicing.duration), 2)
        XCTAssertEqual(ConversationSoundTiming.endedSettle(seconds: 0.24, standard: 0.3), 0.3, accuracy: 1e-9)
        XCTAssertEqual(ConversationSoundTiming.endedHold(seconds: 0.24), 0)
        XCTAssertEqual(ConversationSoundTiming.workingDelay(
            heardSeconds: ListeningCuePolicy.seconds(ListeningCuePolicy.end), sinceHeard: 0), 0)
    }

    func testLongerSoundsAreGivenRoom() {
        XCTAssertGreaterThan(ConversationSoundTiming.workingPeriod(seconds: 8), 8)
        XCTAssertGreaterThan(ConversationSoundTiming.endedSettle(seconds: 3, standard: 0.3), 3)
        XCTAssertGreaterThan(ConversationSoundTiming.endedHold(seconds: 3), 3)
        XCTAssertEqual(ConversationSoundTiming.workingDelay(heardSeconds: 1, sinceHeard: 0.25), 0.75, accuracy: 1e-9)
        XCTAssertEqual(ConversationSoundTiming.workingDelay(heardSeconds: 1, sinceHeard: 5), 0)
        XCTAssertEqual(ConversationSoundTiming.workingDelay(heardSeconds: 1, sinceHeard: -5), 0, "the clock was changed")
    }
}

/// Plan OO: the built-in sets.
final class SoundSetTests: XCTestCase {

    /// Every sound the app makes that the wearer can't change, by its pitches.
    private var fixed: [String: [Double]] {
        var all: [String: [Double]] = [
            "photo and agent message": ListeningCuePolicy.start.map(\.frequency),
            "link lost": GlassesLinkCuePolicy.lostEarcon.map(\.frequency),
            "done": QuietDoneCue.frequencies,
            "connect": [660, 990],
            "session lost": [440, 330],
            "recovery": [523, 659, 784],
            "silent photo": [1200],
            "failure": [311, 311],
            "metronome": [1000],
        ]
        for earcon in TempleEarcon.allCases where !earcon.tones.isEmpty {
            all["temple \(earcon)"] = earcon.tones.map(\.frequency)
        }
        return all
    }

    /// Every set's sounds, and the standard set's one new sound.
    private var made: [(name: String, moment: ConversationSound, set: SoundSet, notes: [GlassesLinkCuePolicy.Note])] {
        SoundSet.allCases.flatMap { set in
            ConversationSound.allCases.compactMap { moment in
                SoundSetCatalog.notes(moment, in: set).map { ("\(set.rawValue) \(moment.rawValue)", moment, set, $0) }
            }
        }
    }

    func testOnlyTheStandardSetLeavesItsSoundsToTheCodeThatAlwaysPlayedThem() {
        for set in SoundSet.allCases {
            for moment in ConversationSound.allCases {
                XCTAssertEqual(SoundSetCatalog.samples(moment, in: set) == nil, set == .standard && moment != .answer)
            }
        }
    }

    func testEverySoundIsInsideItsLimitAndTheCallBand() throws {
        for sound in made {
            let samples = try XCTUnwrap(SoundSetCatalog.samples(sound.moment, in: sound.set))
            let seconds = Double(samples.count) / SoundSetCatalog.sampleRate
            XCTAssertLessThanOrEqual(seconds, sound.moment.longest, sound.name)
            XCTAssertGreaterThan(seconds, 0.05, sound.name)
            XCTAssertTrue(sound.notes.allSatisfy { (300...3400).contains($0.frequency) }, sound.name)
            XCTAssertGreaterThan(SoundBand.share(samples, sampleRate: SoundSetCatalog.sampleRate), 0.9, sound.name)
            let peak = samples.map(abs).max() ?? 0
            XCTAssertGreaterThan(peak, 0.01, sound.name)
            XCTAssertLessThanOrEqual(peak, sound.moment == .working ? 0.02 : 0.8001, sound.name)
            XCTAssertEqual(samples[0], 0, accuracy: 0.001, "\(sound.name) starts with a click")
            XCTAssertEqual(samples[samples.count - 1], 0, accuracy: 0.02, "\(sound.name) ends with a click")
        }
    }

    func testListeningRisesAndHeardFallsInEverySet() {
        for sound in made {
            let contour = QuietDoneCue.contour(sound.notes.map(\.frequency))
            switch sound.moment {
            case .listening: XCTAssertEqual(contour, .rising, sound.name)
            case .heard, .ended, .asleep: XCTAssertEqual(contour, .falling, sound.name)
            case .answer: XCTAssertEqual(contour, .mixed, sound.name)
            case .working: break
            }
        }
    }

    func testNoSoundCouldBeTakenForAFixedOne() {
        for sound in made where sound.moment != .working {
            for (name, pitches) in fixed {
                XCTAssertTrue(QuietDoneCue.isDistinct(sound.notes.map(\.frequency), from: pitches),
                              "\(sound.name) could be taken for \(name)")
            }
        }
    }

    /// Within a set the moments have to be told apart by ear as well.
    func testASetsOwnSoundsDiffer() {
        for set in SoundSet.allCases {
            let own = made.filter { $0.set == set && $0.moment != .working }
            for (i, a) in own.enumerated() {
                for b in own[(i + 1)...] {
                    XCTAssertTrue(QuietDoneCue.isDistinct(a.notes.map(\.frequency), from: b.notes.map(\.frequency)),
                                  "\(a.name) and \(b.name)")
                }
            }
        }
    }
}

/// Plan OO: making a wearer's sound fit its moment.
final class SoundPreparationTests: XCTestCase {

    private let rate = SoundPreparation.sampleRate

    private func tone(_ frequency: Double, seconds: Double, peak: Double = 0.5, rate: Double? = nil) -> [Float] {
        let rate = rate ?? self.rate
        return (0..<Int(seconds * rate)).map { Float(peak * sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    private func samples(_ prepared: SoundPreparation.Prepared) -> [Float] {
        SoundPreparation.samples(ofSaved: prepared.wav)
    }

    func testALongSoundIsCutToItsMomentFromWhereTheWearerChose() throws {
        // A low tone for a second, then a higher one: the part kept says where the cut fell.
        let sound = tone(400, seconds: 1) + tone(1000, seconds: 20)
        for moment in ConversationSound.allCases {
            let kept = try SoundPreparation.prepare(sound, from: 1, for: moment)
            XCTAssertEqual(kept.seconds, moment.longest, accuracy: 0.001, moment.rawValue)
            XCTAssertEqual(samples(kept).count, Int((moment.longest * rate).rounded()))
            // 1000 Hz crosses zero twice a cycle.
            let crossings = zip(samples(kept), samples(kept).dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            XCTAssertEqual(Double(crossings) / kept.seconds, 2000, accuracy: 20)
        }
        let short = try SoundPreparation.prepare(tone(600, seconds: 0.3), from: 0, for: .ended)
        XCTAssertEqual(short.seconds, 0.3, accuracy: 0.001, "a short sound is not stretched")
    }

    func testSilenceAndClicksAreRefused() {
        XCTAssertThrowsError(try SoundPreparation.prepare([Float](repeating: 0, count: 44_100), from: 0, for: .heard)) {
            XCTAssertEqual($0 as? SoundPreparation.Refusal, .silent)
        }
        XCTAssertThrowsError(try SoundPreparation.prepare(tone(600, seconds: 0.01), from: 0, for: .heard)) {
            XCTAssertEqual($0 as? SoundPreparation.Refusal, .tooShort)
        }
        XCTAssertThrowsError(try SoundPreparation.prepare(tone(600, seconds: 1), from: 5, for: .heard), "past the end")
        XCTAssertThrowsError(try SoundPreparation.prepare([], from: 0, for: .heard))
    }

    func testLoudAndQuietFilesEndAtTheBuiltInLevel() throws {
        for moment in ConversationSound.allCases {
            for peak in [0.01, 0.2, 1.0] {
                let kept = try SoundPreparation.prepare(tone(700, seconds: 1, peak: peak), from: 0, for: moment)
                XCTAssertEqual(SoundPreparation.level(samples(kept)), SoundPreparation.targetLevel(for: moment),
                               accuracy: 0.03, "\(moment.rawValue) at \(peak)")
            }
        }
        // Heard through the player, a wearer's working sound is as loud as the pad it replaces.
        let pad = SoundPreparation.level(ThinkingSoundVoicing.wideband.samples()) * ThinkingSoundVoicing.playerVolume
        XCTAssertEqual(SoundPreparation.targetLevel(for: .working) * SoundPreparation.playerVolume(for: .working), pad, accuracy: 1e-5)
    }

    func testASoundWithSharpPeaksNeverClips() throws {
        var sound = tone(700, seconds: 0.5, peak: 0.05)
        sound[10_000] = 1
        let kept = samples(try SoundPreparation.prepare(sound, from: 0, for: .heard))
        XCTAssertLessThanOrEqual(kept.map(abs).max() ?? 0, 0.98)
    }

    func testBothEndsFade() throws {
        let kept = samples(try SoundPreparation.prepare([Float](repeating: 0.5, count: 40_000), from: 0, for: .heard))
        XCTAssertEqual(kept.first ?? 1, 0, accuracy: 0.001)
        XCTAssertEqual(kept.last ?? 1, 0, accuracy: 0.001)
        XCTAssertGreaterThan(kept[kept.count / 2], 0.3)
    }

    func testChannelsAreMixedEqually() {
        XCTAssertEqual(SoundPreparation.mono([[1, 0, 1], [0, 1, 1]]), [0.5, 0.5, 1])
        XCTAssertEqual(SoundPreparation.mono([[0.25, 0.5]]), [0.25, 0.5])
        XCTAssertEqual(SoundPreparation.mono([]), [])
    }

    func testTheShareInsideTheCallBand() {
        func share(_ samples: [Float]) -> Double { SoundBand.share(samples, sampleRate: rate) }
        XCTAssertGreaterThan(share(tone(1000, seconds: 0.5)), 0.98)
        XCTAssertLessThan(share(tone(100, seconds: 0.5)), 0.02)
        XCTAssertLessThan(share(tone(6000, seconds: 0.5)), 0.02)
        XCTAssertEqual(share(zip(tone(100, seconds: 1), tone(1000, seconds: 1)).map { $0 + $1 }), 0.5, accuracy: 0.03)
        XCTAssertEqual(share([]), 0)
        XCTAssertEqual(share([Float](repeating: 0, count: 5_000)), 0)
        XCTAssertGreaterThan(share(tone(1000, seconds: 0.06)), 0.95, "shorter than one frame")
        // The pad's two voicings are the reason for the rule: one gets through, the other doesn't.
        XCTAssertLessThan(share(ThinkingSoundVoicing.wideband.samples()), SoundBand.leastShare)
        XCTAssertGreaterThan(share(ThinkingSoundVoicing.callLink.samples()), 0.95)
    }

    func testTheCutStartsWhereTheSoundDoes() {
        let sound = [Float](repeating: 0.0001, count: 44_100) + tone(600, seconds: 2)
        XCTAssertEqual(SoundPreparation.suggestedStart(sound, longest: 1), 0.99, accuracy: 0.01)
        XCTAssertEqual(SoundPreparation.suggestedStart(sound, longest: 2.5), 0.5, accuracy: 0.01, "as much as there is")
        XCTAssertEqual(SoundPreparation.suggestedStart(sound, longest: 8), 0)
        XCTAssertEqual(SoundPreparation.suggestedStart([], longest: 1), 0)
    }

    func testTheSameFileCutToTwoLengthsIsAlike() throws {
        let sound = (0..<88_200).map { i in Float(sin(Double(i * i) / 900_000)) }
        let listening = samples(try SoundPreparation.prepare(sound, from: 0, for: .listening))
        let heard = samples(try SoundPreparation.prepare(sound, from: 0, for: .heard))
        XCTAssertTrue(SoundPreparation.alike(listening, heard))
        XCTAssertFalse(SoundPreparation.alike(listening, samples(try SoundPreparation.prepare(sound, from: 1, for: .heard))))
        XCTAssertFalse(SoundPreparation.alike(listening, []))
    }

    func testBarsFollowTheSound() {
        let bars = SoundPreparation.bars([Float](repeating: 0, count: 500) + [Float](repeating: -0.4, count: 500), count: 10)
        XCTAssertEqual(bars, [0, 0, 0, 0, 0, 1, 1, 1, 1, 1])
        XCTAssertEqual(SoundPreparation.bars([1], count: 3).count, 3)
        XCTAssertEqual(SoundPreparation.bars([], count: 3), [])
    }

    // MARK: - Files

    private func file(rate: Double, channels: AVAudioChannelCount, seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oo-\(UUID().uuidString).wav")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                       AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16]
        let writer = try AVAudioFile(forWriting: url, settings: settings)
        let wave = tone(1000, seconds: seconds, rate: rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(wave.count)))
        buffer.frameLength = AVAudioFrameCount(wave.count)
        for channel in 0..<Int(channels) {
            for (i, sample) in wave.enumerated() { buffer.floatChannelData![channel][i] = sample }
        }
        try writer.write(from: buffer)
        return url
    }

    func testFilesOfEveryKindBecomeTheSameSound() throws {
        for (rate, channels) in [(8_000.0, 1), (44_100, 2), (48_000, 1), (48_000, 2)] as [(Double, AVAudioChannelCount)] {
            let decoded = try SoundDecoder.decode(file(rate: rate, channels: channels, seconds: 1.5))
            XCTAssertEqual(decoded.seconds, 1.5, accuracy: 0.02, "\(rate) × \(channels)")
            XCTAssertFalse(decoded.truncated)
            XCTAssertGreaterThan(SoundBand.share(decoded.samples, sampleRate: self.rate), 0.95)
            XCTAssertEqual(decoded.samples.map(abs).max() ?? 0, 0.5, accuracy: 0.05)
            XCTAssertEqual(try SoundPreparation.prepare(decoded.samples, from: 0, for: .heard).seconds, 1, accuracy: 0.001)
        }
    }

    func testAVeryLongFileIsReadOnlyInPart() throws {
        let decoded = try SoundDecoder.decode(file(rate: 8_000, channels: 1, seconds: SoundDecoder.longest + 20))
        XCTAssertTrue(decoded.truncated)
        XCTAssertEqual(decoded.seconds, SoundDecoder.longest, accuracy: 0.05)
    }

    func testAFileThatIsNotASoundSaysSo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oo-\(UUID().uuidString).wav")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try Data("not a sound".utf8).write(to: url)
        XCTAssertThrowsError(try SoundDecoder.decode(url))
    }
}

/// Plan OO: what is kept on the phone, and what is played from it.
@MainActor
final class SoundStoreTests: XCTestCase {

    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("oo-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func store() -> SoundStore { SoundStore(directory: folder) }

    private func sound(_ frequency: Double, for moment: ConversationSound, seconds: Double = 0.4) throws -> SoundPreparation.Prepared {
        let samples = (0..<Int(seconds * 44_100)).map { Float(0.5 * sin(2 * .pi * frequency * Double($0) / 44_100)) }
        return try SoundPreparation.prepare(samples, from: 0, for: moment)
    }

    private var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".wav") }
    }

    func testNothingIsWrittenUntilSomethingIsChosen() {
        let store = store()
        XCTAssertTrue(store.profile.isStandard)
        XCTAssertTrue(store.use(.standard))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testChoicesAndSoundsSurviveARelaunch() throws {
        let first = store()
        XCTAssertTrue(first.use(.soft))
        XCTAssertTrue(first.choose(.off, for: .ended))
        let prepared = try sound(800, for: .listening)
        XCTAssertTrue(first.add(prepared, for: .listening))

        let second = store()
        XCTAssertEqual(second.profile, first.profile)
        XCTAssertEqual(second.profile.choice(for: .listening), .own)
        let own = try XCTUnwrap(second.profile.ownSound(for: .listening))
        XCTAssertEqual(second.data(for: own), prepared.wav)
        XCTAssertGreaterThan(own.bandShare, 0.9)
    }

    func testReplacingAndRemovingLeaveNoFileBehind() throws {
        let store = store()
        XCTAssertTrue(store.add(try sound(800, for: .heard), for: .heard))
        XCTAssertTrue(store.add(try sound(900, for: .heard), for: .heard))
        XCTAssertEqual(files.count, 1)
        // Another choice keeps the sound for later; removing it deletes it.
        XCTAssertTrue(store.choose(.wood, for: .heard))
        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(store.choose(.own, for: .heard))
        XCTAssertTrue(store.removeOwn(for: .heard))
        XCTAssertEqual(files, [])
        XCTAssertTrue(store.profile.isStandard)
        XCTAssertFalse(store.choose(.own, for: .heard), "there is no sound to use")
    }

    func testDeletingEverythingRemovesEveryCopy() throws {
        let store = store()
        for moment in ConversationSound.allCases { XCTAssertTrue(store.add(try sound(700, for: moment), for: moment)) }
        store.deleteAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(store.profile.isStandard)
        XCTAssertTrue(self.store().profile.isStandard)
    }

    func testASetKeepsWhatTheWearerBroughtAndWhatIsOff() throws {
        let store = store()
        XCTAssertTrue(store.add(try sound(700, for: .listening), for: .listening))
        XCTAssertTrue(store.choose(.off, for: .heard))
        XCTAssertTrue(store.choose(.bright, for: .ended))
        XCTAssertTrue(store.choose(.standard, for: .answer))
        XCTAssertTrue(store.use(.wood))
        XCTAssertEqual(store.profile.choice(for: .listening), .own)
        XCTAssertEqual(store.profile.choice(for: .heard), .off)
        XCTAssertNil(store.profile.choice(for: .ended), "it follows the new set")
        XCTAssertEqual(store.profile.choice(for: .answer), .wood)
    }

    func testTheSameSoundForListeningAndHeardIsNoticed() throws {
        let store = store()
        XCTAssertFalse(store.listeningSoundsLikeHeard())
        XCTAssertTrue(store.add(try sound(800, for: .listening), for: .listening))
        XCTAssertFalse(store.listeningSoundsLikeHeard())
        XCTAssertTrue(store.add(try sound(800, for: .heard, seconds: 0.9), for: .heard))
        XCTAssertTrue(store.listeningSoundsLikeHeard())
        XCTAssertTrue(store.choose(nil, for: .heard))
        XCTAssertFalse(store.listeningSoundsLikeHeard(), "the set's sound is used now")
        XCTAssertTrue(store.add(try sound(500, for: .heard), for: .heard))
        XCTAssertFalse(store.listeningSoundsLikeHeard())
    }

    func testADamagedIndexOpensAsStandard() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: folder.appendingPathComponent("sounds.json"))
        XCTAssertTrue(store().profile.isStandard)
    }

    // MARK: - What the player is handed

    private func player(_ store: SoundStore, callLink: Bool = false, thinking: Bool = true) -> ConversationSoundPlayer {
        ConversationSoundPlayer(store: store, callLink: { callLink }, thinkingSoundOn: { thinking })
    }

    func testByDefaultEveryMomentIsLeftToTheCodeThatAlwaysPlayedIt() {
        for callLink in [false, true] {
            let player = player(store(), callLink: callLink)
            for moment in ConversationSound.allCases {
                XCTAssertEqual(player.playback(for: moment), moment == .answer ? .silent : .standard)
            }
        }
        XCTAssertEqual(player(store(), thinking: false).playback(for: .working), .silent)
    }

    func testTheWearersSoundIsHandedOverUntilItsFileGoes() throws {
        let store = store()
        XCTAssertTrue(store.use(.wood))
        let prepared = try sound(800, for: .heard)
        XCTAssertTrue(store.add(prepared, for: .heard))
        XCTAssertEqual(player(store).playback(for: .heard),
                       .clip(SoundClip(data: prepared.wav, volume: 0.7, seconds: prepared.seconds)))

        let own = try XCTUnwrap(store.profile.ownSound(for: .heard))
        let set = player(store).playback(of: .wood, for: .heard)
        try Data("damaged".utf8).write(to: store.fileURL(own))
        XCTAssertEqual(player(store).playback(for: .heard), set)
        try FileManager.default.removeItem(at: store.fileURL(own))
        XCTAssertEqual(player(store).playback(for: .heard), set)
    }

    func testALowSoundGivesWayOnlyOnACallLink() throws {
        let store = store()
        let low = try sound(110, for: .ended)
        XCTAssertTrue(store.add(low, for: .ended))
        XCTAssertEqual(player(store).playback(for: .ended), .clip(ConversationSoundPlayer.clip(of: low, for: .ended)))
        XCTAssertEqual(player(store, callLink: true).playback(for: .ended), .standard)
    }

    func testAReplacedSoundIsNotPlayedFromMemory() throws {
        let store = store()
        let player = player(store)
        XCTAssertTrue(store.add(try sound(800, for: .heard), for: .heard))
        let first = player.playback(for: .heard)
        XCTAssertTrue(store.add(try sound(1200, for: .heard), for: .heard))
        XCTAssertNotEqual(player.playback(for: .heard), first)
        store.deleteAll()
        XCTAssertEqual(player.playback(for: .heard), .standard)
    }
}

/// Plan OO P2: recording a sound.
@MainActor
final class SoundRecorderTests: XCTestCase {

    private func buffer(_ peak: Float, seconds: Double = 0.1, rate: Double = 16_000) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let count = Int(seconds * rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = AVAudioFrameCount(count)
        for i in 0..<count { buffer.floatChannelData![0][i] = peak * Float(sin(Double(i) * 0.3)) }
        return buffer
    }

    func testWhyARecordingCannotStart() {
        XCTAssertNil(SoundRecorder.refusal(permitted: true, muted: false, busy: false))
        XCTAssertEqual(SoundRecorder.refusal(permitted: false, muted: true, busy: true), .microphoneOff)
        XCTAssertEqual(SoundRecorder.refusal(permitted: true, muted: true, busy: true), .muted)
        XCTAssertEqual(SoundRecorder.refusal(permitted: true, muted: false, busy: true), .busy)
    }

    func testASinkKeepsWhatFitsAtTheAppsRate() throws {
        let sink = SoundSink(longest: 1)
        XCTAssertEqual(sink.seconds, 0)
        XCTAssertNil(sink.sound())
        for _ in 0..<15 { sink.take(try buffer(0.4)) }
        sink.take(try buffer(0.4, rate: 48_000))
        XCTAssertEqual(sink.seconds, 1, accuracy: 0.001)
        let sound = try XCTUnwrap(sink.sound())
        XCTAssertEqual(sound.seconds, 1, accuracy: 0.02)
        XCTAssertEqual(sound.samples.map(abs).max() ?? 0, 0.4, accuracy: 0.05)
    }

    func testARecordingOfSilenceIsNothing() throws {
        let sink = SoundSink(longest: 1)
        sink.take(try buffer(0))
        XCTAssertGreaterThan(sink.seconds, 0)
        XCTAssertNil(sink.sound())
    }
}
