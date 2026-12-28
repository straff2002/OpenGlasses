import Combine
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import OpenGlasses

/// Plan OJ: the wearer's own character — moods, rotation, movement, pictures and storage.
final class CharacterMoodTests: XCTestCase {
    private func mood(_ change: (inout CharacterSignals) -> Void,
                      added: Set<CharacterMood> = Set(CharacterMood.extras)) -> CharacterMood {
        var now = CharacterSignals()
        change(&now)
        return CharacterMoodResolver.mood(now) { $0.isCore || added.contains($0) }
    }

    func testNothingHappeningIsReady() { XCTAssertEqual(mood { _ in }, .ready) }

    func testEachSignalHasItsMood() {
        XCTAssertEqual(mood { $0.needsOK = true }, .needsOK)
        XCTAssertEqual(mood { $0.speaking = true }, .speaking)
        XCTAssertEqual(mood { $0.thinking = true }, .thinking)
        XCTAssertEqual(mood { $0.listening = true }, .listening)
        XCTAssertEqual(mood { $0.problem = true }, .wentWrong)
        XCTAssertEqual(mood { $0.cannotAnswer = true }, .offline)
        XCTAssertEqual(mood { $0.muted = true }, .muted)
        XCTAssertEqual(mood { $0.resting = true }, .resting)
        XCTAssertEqual(mood { $0.walking = true }, .onTheWay)
        XCTAssertEqual(mood { $0.greeting = true }, .goodMorning)
    }

    func testWhatNeedsTheWearerComesFirstThenTheTurn() {
        var now = CharacterSignals(needsOK: true, speaking: true, thinking: true, listening: true, problem: true,
                                   cannotAnswer: true, muted: true, walking: true, resting: true, greeting: true)
        let every: (CharacterMood) -> Bool = { _ in true }
        XCTAssertEqual(CharacterMoodResolver.mood(now, isAdded: every), .needsOK)
        now.needsOK = false
        XCTAssertEqual(CharacterMoodResolver.mood(now, isAdded: every), .speaking)
        now.speaking = false
        XCTAssertEqual(CharacterMoodResolver.mood(now, isAdded: every), .thinking)
        now.thinking = false
        XCTAssertEqual(CharacterMoodResolver.mood(now, isAdded: every), .listening)
    }

    func testAnExtraNobodyAddedDoesNotHideOneTheyDid() {
        XCTAssertEqual(mood({ $0.muted = true; $0.walking = true }, added: [.onTheWay]), .onTheWay)
        XCTAssertEqual(mood({ $0.muted = true }, added: []), .ready)
    }

    func testMorningGreetingIsTheFirstTenMinutesBeforeNoon() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        func at(_ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
        }
        let opened = try at(21, 7, 0)
        XCTAssertEqual(CharacterGreeting.firstUse(noted: try at(20, 7, 0), now: opened, calendar: calendar), opened)
        XCTAssertEqual(CharacterGreeting.firstUse(noted: opened, now: try at(21, 9, 0), calendar: calendar), opened)
        XCTAssertEqual(CharacterGreeting.firstUse(noted: try at(21, 9, 0), now: opened, calendar: calendar), opened)
        XCTAssertTrue(CharacterGreeting.shows(firstUse: opened, now: try at(21, 7, 5), calendar: calendar))
        XCTAssertFalse(CharacterGreeting.shows(firstUse: opened, now: try at(21, 7, 10), calendar: calendar))
        XCTAssertFalse(CharacterGreeting.shows(firstUse: try at(21, 12, 0), now: try at(21, 12, 1), calendar: calendar))
        XCTAssertFalse(CharacterGreeting.shows(firstUse: nil, now: opened, calendar: calendar))
    }

    func testTheAppsOwnSymbolsStayAtWorkAndInMedicalCompliance() {
        func shows(on: Bool = true, sticker: Bool = true, field: Bool = false, job: Bool = false, medical: Bool = false) -> Bool {
            CharacterVisibility.shows(on: on, hasSticker: sticker, fieldAssistOn: field, jobOpen: job, medical: medical)
        }
        XCTAssertTrue(shows())
        XCTAssertFalse(shows(on: false))
        XCTAssertFalse(shows(sticker: false))
        XCTAssertFalse(shows(field: true))
        XCTAssertFalse(shows(job: true))
        XCTAssertFalse(shows(medical: true))
    }
}

final class CharacterRotationTests: XCTestCase {
    private func stickers(_ count: Int) -> [CharacterSticker] {
        (0..<count).map { _ in CharacterSticker(id: UUID(), seeThrough: true) }
    }

    func testNeverTheSameOneTwiceWhenThereIsAnother() {
        let all = stickers(3)
        for last in all {
            for pick in 0..<3 {
                XCTAssertNotEqual(CharacterRotation.next(of: all, after: last.id, pick: { _ in pick })?.id, last.id)
            }
        }
    }

    func testOneStickerRepeatsAndNoneIsNil() {
        let one = stickers(1)
        XCTAssertEqual(CharacterRotation.next(of: one, after: one[0].id), one[0])
        XCTAssertNil(CharacterRotation.next(of: [], after: nil))
    }

    func testAMoodWithoutItsOwnUsesReadys() {
        let ready = stickers(1), talking = stickers(2)
        var character = CharacterProfile()
        XCTAssertTrue(character.isEmpty)
        XCTAssertTrue(character.stickers(showing: .speaking).isEmpty)
        character.choices["ready"] = CharacterMoodChoice(stickers: ready)
        XCTAssertEqual(character.stickers(showing: .speaking), ready)
        character.choices["speaking"] = CharacterMoodChoice(stickers: talking)
        XCTAssertEqual(character.stickers(showing: .speaking), talking)
        XCTAssertFalse(character.isEmpty)
    }
}

final class CharacterMotionTests: XCTestCase {
    func testReduceMotionAndLowPowerAlwaysWin() {
        for mood in CharacterMood.allCases {
            for chosen in CharacterMovement.allCases.map(Optional.init) + [nil] {
                for strength in CharacterStrength.allCases {
                    XCTAssertEqual(CharacterMotion.movement(for: mood, chosen: chosen, strength: strength,
                                                            reduceMotion: true, lowPower: false), .still)
                    XCTAssertEqual(CharacterMotion.movement(for: mood, chosen: chosen, strength: strength,
                                                            reduceMotion: false, lowPower: true), .still)
                }
            }
        }
    }

    func testAMoodsOwnChoiceBeatsTheCharacters() {
        func movement(_ chosen: CharacterMovement?, _ strength: CharacterStrength) -> CharacterMovement {
            CharacterMotion.movement(for: .needsOK, chosen: chosen, strength: strength, reduceMotion: false, lowPower: false)
        }
        XCTAssertEqual(movement(nil, .still), .still)
        XCTAssertEqual(movement(.bob, .still), .bob)
        XCTAssertEqual(movement(nil, .gentle), .sway)
        XCTAssertEqual(movement(nil, .lively), .hop)
        XCTAssertEqual(movement(.still, .lively), .still)
    }

    func testEveryMovementStaysSmallWhateverComesIn() {
        let levels: [Double?] = [nil, 0, 1, -4, 9, .nan, .infinity]
        for movement in CharacterMovement.allCases {
            for strength in CharacterStrength.allCases {
                for level in levels {
                    for step in 0..<400 {
                        let frame = CharacterMotion.frame(movement, strength: strength, at: 800_000_000 + Double(step) / 30, level: level)
                        XCTAssertTrue((0.9...1.1).contains(frame.scaleX), "\(movement) \(frame)")
                        XCTAssertTrue((0.9...1.13).contains(frame.scaleY), "\(movement) \(frame)")
                        XCTAssertLessThanOrEqual(abs(frame.degrees), 12.01)
                        XCTAssertTrue((0...0.17).contains(frame.rise))
                    }
                }
            }
        }
        XCTAssertEqual(CharacterMotion.frame(.sway, strength: .lively, at: .nan), .rest)
        XCTAssertEqual(CharacterMotion.frame(.still, strength: .lively, at: 5), .rest)
    }

    func testEveryMovementButStillMoves() {
        for movement in CharacterMovement.allCases where movement != .still {
            let frames = (0..<90).map { CharacterMotion.frame(movement, strength: .gentle, at: Double($0) / 30) }
            XCTAssertTrue(frames.contains { $0 != frames[0] }, "\(movement) never moves")
        }
    }

    func testSpeakingFollowsTheVoice() {
        let quiet = CharacterMotion.frame(.bob, strength: .lively, at: 2, level: 0)
        let loud = CharacterMotion.frame(.bob, strength: .lively, at: 2, level: 1)
        XCTAssertEqual(quiet.scaleY, 1, accuracy: 0.0001)
        XCTAssertGreaterThan(loud.scaleY, quiet.scaleY)
    }
}

@MainActor
final class CharacterStoreTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Character-\(UUID().uuidString)")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    /// A picture `side` pixels square: a disc on nothing, or on a filled background.
    private static func picture(_ side: Int, opaque: Bool = false, type: UTType = .png) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            if opaque { UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: side, height: side)) }
            UIColor.red.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: side / 8, y: side / 8, width: side * 3 / 4, height: side * 3 / 4))
        }
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage),
                                   [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "a private note"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    func testAStickerIsKeptAcrossLaunches() async throws {
        let store = CharacterStore(directory: folder)
        let first = await store.add(try Self.picture(320), to: .ready)
        XCTAssertEqual(first, .added)
        store.setStrength(.lively)
        store.setMovement(.hop, for: .ready)

        let again = CharacterStore(directory: folder)
        XCTAssertEqual(again.character, store.character)
        let sticker = try XCTUnwrap(again.character.choice(for: .ready).stickers.first)
        XCTAssertTrue(sticker.seeThrough)
        XCTAssertNotNil(UIImage(contentsOfFile: again.pictureURL(sticker).path))
        XCTAssertNotNil(CharacterPictures.picture(sticker, in: again))
    }

    func testABadPictureChangesNothing() async throws {
        let store = CharacterStore(directory: folder)
        _ = await store.add(try Self.picture(64), to: .ready)
        let before = store.character, kept = files()
        for bad in [Data(), Data("not a picture".utf8), Data(try Self.picture(64).prefix(40))] {
            let result = await store.add(bad, to: .ready)
            XCTAssertEqual(result, .unreadable)
        }
        XCTAssertEqual(store.character, before)
        XCTAssertEqual(files(), kept)
    }

    func testAPictureIsShrunkAndLosesItsNotes() throws {
        let prepared = try XCTUnwrap(CharacterStickerImage.prepare(try Self.picture(2000, opaque: true, type: .jpeg)))
        XCTAssertFalse(prepared.seeThrough)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(prepared.png as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, CharacterStickerImage.longestSide)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifUserComment])
    }

    func testAMoodHoldsEight() async throws {
        let store = CharacterStore(directory: folder)
        let picture = try Self.picture(32)
        for _ in 0..<CharacterProfile.mostPerMood {
            let result = await store.add(picture, to: .listening)
            XCTAssertEqual(result, .added)
        }
        let ninth = await store.add(picture, to: .listening)
        XCTAssertEqual(ninth, .full)
        XCTAssertEqual(store.character.choice(for: .listening).stickers.count, CharacterProfile.mostPerMood)
    }

    func testRemovingAStickerOrAMoodRemovesItsFiles() async throws {
        let store = CharacterStore(directory: folder)
        let picture = try Self.picture(32)
        _ = await store.add(picture, to: .ready)
        store.addMood(.muted)
        _ = await store.add(picture, to: .muted)
        XCTAssertEqual(files().count, 3)
        store.removeMood(.muted)
        XCTAssertFalse(store.character.isAdded(.muted))
        XCTAssertEqual(files().count, 2)
        store.removeMood(.ready)
        XCTAssertEqual(store.character.choice(for: .ready).stickers.count, 1, "the six always stay")
        store.remove(try XCTUnwrap(store.character.choice(for: .ready).stickers.first), from: .ready)
        XCTAssertEqual(files(), ["character.json"])
    }

    /// The card watches the store, so the switch has to tell it; the stickers stay.
    func testTheSwitchTellsTheCardAndKeepsTheStickers() async throws {
        let saved = Config.ownCharacterEnabled
        ExperimentalFeaturePolicy.includedForTesting = true
        defer { Config.ownCharacterEnabled = saved; ExperimentalFeaturePolicy.includedForTesting = nil }
        let store = CharacterStore(directory: folder)
        _ = await store.add(try Self.picture(32), to: .ready)
        var told = 0
        let watching = store.objectWillChange.sink { told += 1 }
        defer { watching.cancel() }
        store.setOn(true)
        XCTAssertTrue(store.isOn)
        store.setOn(false)
        XCTAssertFalse(store.isOn)
        XCTAssertEqual(told, 2)
        XCTAssertFalse(store.character.isEmpty)
        store.setOn(true)
        ExperimentalFeaturePolicy.includedForTesting = false
        XCTAssertFalse(store.isOn, "a build without the experiments never shows it")
    }

    // MARK: - On the glasses display

    /// Every pixel of a lens still, as RGBA.
    private func pixels(_ image: UIImage) throws -> (at: (Int, Int) -> [UInt8], width: Int, height: Int) {
        let cg = try XCTUnwrap(image.cgImage)
        let width = cg.width, height = cg.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return ({ x, y in Array(bytes[(y * width + x) * 4..<(y * width + x) * 4 + 4]) }, width, height)
    }

    /// A black sticker is clear on the lens, so what the wearer sees is the light edge round it.
    func testTheLensStillGivesADarkStickerALightEdgeAndLeavesTheRestClear() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let dark = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 320), format: format).image { context in
            UIColor.black.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 320, height: 320))
        }
        let still = try pixels(try XCTUnwrap(CharacterLensStill.draw(dark, seeThrough: true)))
        XCTAssertEqual(CGSize(width: still.width, height: still.height), CharacterLensStill.canvas)
        let frame = try XCTUnwrap(CharacterLensStill.frame(for: dark.size, seeThrough: true))
        let middle = Int(frame.midY)
        XCTAssertLessThan(still.at(Int(frame.midX), middle)[0], 20, "the sticker itself is as dark as it was")
        XCTAssertGreaterThan(still.at(Int(frame.maxX) + 1, middle)[0], 200, "a light edge outside it")
        XCTAssertLessThan(still.at(still.width - 5, middle)[0], 5, "the rest of the strip is clear")
        XCTAssertLessThan(still.at(1, 1)[0], 5, "a see-through corner stays clear")
    }

    func testTheLensStillShowsAPhotoRoundAndRefusesAnEmptyPicture() throws {
        let photo = try XCTUnwrap(UIImage(data: try Self.picture(64, opaque: true)))
        let still = try pixels(try XCTUnwrap(CharacterLensStill.draw(photo, seeThrough: false)))
        let frame = try XCTUnwrap(CharacterLensStill.frame(for: photo.size, seeThrough: false))
        XCTAssertEqual(frame.width, frame.height)
        XCTAssertLessThan(still.at(Int(frame.minX) + 2, Int(frame.minY) + 2)[1], 5, "its corner is cut off")
        XCTAssertGreaterThan(still.at(Int(frame.midX), Int(frame.midY))[0], 100)
        XCTAssertNil(CharacterLensStill.draw(UIImage(), seeThrough: true))
    }

    func testAnyShapeOfStickerStaysInsideTheStrip() throws {
        for size in [CGSize(width: 320, height: 320), CGSize(width: 1024, height: 40), CGSize(width: 40, height: 1024)] {
            let frame = try XCTUnwrap(CharacterLensStill.frame(for: size, seeThrough: true))
            XCTAssertTrue(CGRect(origin: .zero, size: CharacterLensStill.canvas).contains(frame), "\(size)")
        }
    }

    func testTheLensShowsTheMoodsStickerAndHidesItAtWork() async throws {
        let saved = Config.ownCharacterEnabled
        ExperimentalFeaturePolicy.includedForTesting = true
        defer { Config.ownCharacterEnabled = saved; ExperimentalFeaturePolicy.includedForTesting = nil }
        let store = CharacterStore(directory: folder)
        let lens = CharacterOnLens(store: store, pick: { _ in 0 })
        store.setOn(true)
        XCTAssertNil(lens.still(for: .listening, fieldAssistOn: false, jobOpen: false, medical: false), "no sticker yet")

        _ = await store.add(try Self.picture(32), to: .ready)
        _ = await store.add(try Self.picture(32), to: .thinking)
        _ = await store.add(try Self.picture(32), to: .thinking)
        func key(_ mood: CharacterMood) -> String? {
            lens.still(for: mood, fieldAssistOn: false, jobOpen: false, medical: false)?.contentKey
        }
        let ready = try XCTUnwrap(store.character.choice(for: .ready).stickers.first)
        let thinking = store.character.choice(for: .thinking).stickers
        XCTAssertEqual(key(.listening), CharacterLensStill.contentKey(ready), "Ready's, with none of its own")
        XCTAssertEqual(key(.thinking), CharacterLensStill.contentKey(thinking[0]))
        XCTAssertEqual(key(.thinking), CharacterLensStill.contentKey(thinking[1]), "not the same one twice running")

        XCTAssertNil(lens.still(for: .listening, fieldAssistOn: true, jobOpen: false, medical: false))
        XCTAssertNil(lens.still(for: .listening, fieldAssistOn: false, jobOpen: true, medical: false))
        XCTAssertNil(lens.still(for: .listening, fieldAssistOn: false, jobOpen: false, medical: true))
        store.setOn(false)
        XCTAssertNil(key(.listening))
    }

    func testTheLensSwitchStartsOff() {
        let key = "characterOnLensEnabled"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(Config.characterOnLensEnabled)
    }

    func testRemovingTheCharacterLeavesNothing() async throws {
        let store = CharacterStore(directory: folder)
        _ = await store.add(try Self.picture(32), to: .ready)
        store.deleteAll()
        XCTAssertEqual(store.character, CharacterProfile())
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(CharacterStore(directory: folder).character.isEmpty)
    }

    func testAMoodFromANewerBuildIsKept() async throws {
        let store = CharacterStore(directory: folder)
        _ = await store.add(try Self.picture(32), to: .ready)
        var newer = store.character
        newer.choices["dancing"] = CharacterMoodChoice(movement: .hop)
        newer.added.append("dancing")
        try RecordJSONCodec.encoder().encode(newer).write(to: folder.appendingPathComponent("character.json"))
        let opened = CharacterStore(directory: folder)
        opened.setStrength(.still)
        XCTAssertEqual(opened.character.choices["dancing"]?.movement, .hop)
        XCTAssertEqual(opened.character.listed, CharacterMood.core)
    }

    /// What the sticker keyboard leaves in the field, read without a keyboard: an image attachment
    /// is taken, and typed words are not.
    func testTheFieldTakesAPictureAndNotWords() throws {
        let attachment = NSTextAttachment(data: try Self.picture(32), ofType: UTType.png.identifier)
        XCTAssertNotNil(StickerField.Coordinator.picture(in: NSAttributedString(attachment: attachment)))
        XCTAssertNil(StickerField.Coordinator.picture(in: NSAttributedString(string: "hello")))
    }
}
