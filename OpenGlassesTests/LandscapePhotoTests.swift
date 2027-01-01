import CoreGraphics
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import OpenGlasses

/// Plan PI: which photos are landscape, and what is cut from them.
final class PhotoShapePolicyTests: XCTestCase {

    private func shape(wearers: Bool = true, glasses: Bool = true, asked: PhotoShape? = nil,
                       setting: PhotoShape = .portrait) -> PhotoShape {
        PhotoShapePolicy.shape(isWearersPhoto: wearers, isFromGlasses: glasses, asked: asked, setting: setting)
    }

    func testTheSettingIsForTheWearersGlassesPhotos() {
        XCTAssertEqual(shape(), .portrait)
        XCTAssertEqual(shape(setting: .landscape), .landscape)
        XCTAssertEqual(shape(glasses: false, setting: .landscape), .portrait, "a phone can be turned")
    }

    func testAskingWinsOverTheSetting() {
        XCTAssertEqual(shape(asked: .landscape), .landscape)
        XCTAssertEqual(shape(glasses: false, asked: .landscape), .landscape)
        XCTAssertEqual(shape(asked: .portrait, setting: .landscape), .portrait)
    }

    func testAPhotoForAnAnswerIsNeverCut() {
        XCTAssertEqual(shape(wearers: false, setting: .landscape), .portrait)
        XCTAssertEqual(shape(wearers: false, asked: .landscape), .portrait)
    }

    func testTheCropKeepsTheFullWidthFromTheMiddle() {
        XCTAssertEqual(PhotoShapePolicy.landscapeCrop(width: 3024, height: 4032),
                       CGRect(x: 0, y: 882, width: 3024, height: 2268))
        XCTAssertEqual(PhotoShapePolicy.landscapeCrop(width: 720, height: 1280),
                       CGRect(x: 0, y: 370, width: 720, height: 540))
    }

    func testAPhotoThatIsWideAlreadyIsLeftAlone() {
        XCTAssertNil(PhotoShapePolicy.landscapeCrop(width: 4032, height: 3024))
        XCTAssertNil(PhotoShapePolicy.landscapeCrop(width: 1920, height: 1080))
        XCTAssertNil(PhotoShapePolicy.landscapeCrop(width: 0, height: 0))
    }

    func testTheModelIsToldOnlyAboutAPhotoThatWasCut() {
        XCTAssertEqual(PhotoShapePolicy.prompt("take a photo", savedAsLandscape: false), "take a photo")
        let told = PhotoShapePolicy.prompt("take a landscape photo", savedAsLandscape: true)
        XCTAssertTrue(told.hasPrefix("take a landscape photo\n"))
        XCTAssertTrue(told.contains("whole photo"))
    }
}

final class LandscapePhotoCutterTests: XCTestCase {

    private static let taken = "2026:12:29 10:29:00"

    /// A picture of three bands, red, green and blue, along the axis that is up and down once the file
    /// is shown the right way up. For 60 × 80 the landscape cut is rows 17 to 62: exactly the green.
    private func banded(orientation: CGImagePropertyOrientation) throws -> Data {
        let onItsSide = orientation == .right
        let size = onItsSide ? CGSize(width: 80, height: 60) : CGSize(width: 60, height: 80)
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let bands: [(red: CGFloat, green: CGFloat, blue: CGFloat, from: Int, to: Int)] =
            [(1, 0, 0, 0, 17), (0, 1, 0, 17, 62), (0, 0, 1, 62, 80)]
        for band in bands {
            context.setFillColor(red: band.red, green: band.green, blue: band.blue, alpha: 1)
            // Core Graphics counts rows from the bottom.
            context.fill(onItsSide ? CGRect(x: band.from, y: 0, width: band.to - band.from, height: 60)
                                   : CGRect(x: 0, y: 80 - band.to, width: 60, height: band.to - band.from))
        }
        let file = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(file, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [
            kCGImagePropertyOrientation: orientation.rawValue,
            kCGImageDestinationLossyCompressionQuality: 1.0,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: Self.taken],
        ] as [CFString: Any] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return file as Data
    }

    /// Red, green and blue of one pixel of a file as it is stored.
    private func pixel(_ data: Data, x: Int, y: Int) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        }
        return Array(bytes.prefix(3))
    }

    private func assertIsTheGreenBand(_ photo: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let cut = try XCTUnwrap(LandscapePhotoCutter.landscape(of: photo), file: file, line: line)
        let facts = try XCTUnwrap(PhotoFileFacts(cut), file: file, line: line)
        XCTAssertEqual([facts.width, facts.height], [60, 45], file: file, line: line)
        XCTAssertEqual(facts.fileExtension, "jpg", file: file, line: line)
        // Two rows in from each edge, clear of what a JPEG smears across a hard line.
        for (x, y) in [(2, 3), (57, 3), (30, 22), (2, 41), (57, 41)] {
            let color = try pixel(cut, x: x, y: y)
            XCTAssertTrue(color[1] > 180 && color[0] < 90 && color[2] < 90, "\(x), \(y): \(color)", file: file, line: line)
        }
    }

    func testTheMiddleOfAnUprightPhotoIsKept() throws {
        try assertIsTheGreenBand(banded(orientation: .up))
    }

    /// Stored on its side with a note saying so, as many cameras do. The cut is still across what is
    /// seen, not along it.
    func testAPhotoStoredOnItsSideIsCutTheWayItIsSeen() throws {
        try assertIsTheGreenBand(banded(orientation: .right))
    }

    func testTheCutKeepsWhatTheFileSaysAndIsStoredUpright() throws {
        let cut = try XCTUnwrap(LandscapePhotoCutter.landscape(of: banded(orientation: .right)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(cut as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, Self.taken)
        XCTAssertEqual(exif[kCGImagePropertyExifPixelXDimension] as? Int, 60)
        XCTAssertEqual(exif[kCGImagePropertyExifPixelYDimension] as? Int, 45)
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }

    func testBytesThatAreNotAPictureHaveNoLandscapeVersion() async {
        XCTAssertNil(LandscapePhotoCutter.landscape(of: Data([0x01, 0x02])))
        let shaped = await LandscapePhotoCutter.shaped(Data([0x01, 0x02]), as: .landscape)
        XCTAssertEqual(shaped, ShapedPhoto(original: Data([0x01, 0x02])))
        XCTAssertEqual(shaped.chosen, Data([0x01, 0x02]))
    }

    func testAPortraitPhotoIsNotTouched() async throws {
        let photo = try banded(orientation: .up)
        let shaped = await LandscapePhotoCutter.shaped(photo, as: .portrait)
        XCTAssertEqual(shaped, ShapedPhoto(original: photo))
    }
}

/// `CameraService`'s half: which captures get a landscape version, and what is saved.
@MainActor
final class LandscapePhotoRoutingTests: XCTestCase {

    private var savedSetting: Any?

    override func setUp() async throws {
        savedSetting = UserDefaults.standard.object(forKey: "photoShape")
        UserDefaults.standard.removeObject(forKey: "photoShape")
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedSetting, forKey: "photoShape")
    }

    private final class Filed { var photos: [ShapedPhoto] = [] }

    private func upright() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 60, height: 80), format: format)
            .jpegData(withCompressionQuality: 0.9) { context in
                UIColor.gray.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
            }
    }

    private func make(_ photo: Data) -> (CameraService, Filed) {
        let backend = MockCameraBackend(isReady: true)
        backend.captureResult = .success(photo)
        let service = CameraService(backend: backend, phoneCamera: MockPhoneCamera())
        let filed = Filed()
        service.captureLibrarySink = { filed.photos.append($0) }
        return (service, filed)
    }

    func testTheSettingStartsAsTheGlassesTakeThem() {
        XCTAssertEqual(Config.photoShape, .portrait)
        Config.setPhotoShape(.landscape)
        XCTAssertEqual(Config.photoShape, .landscape)
        UserDefaults.standard.set("sideways", forKey: "photoShape")
        XCTAssertEqual(Config.photoShape, .portrait)
    }

    func testWithTheSettingOnTheWearersPhotoIsSavedBothWays() async throws {
        let photo = upright()
        let (service, filed) = make(photo)
        Config.setPhotoShape(.landscape)
        let taken = try await CaptureLibraryScope.$explicitPhoto.withValue(true) { try await service.captureShapedPhoto() }
        XCTAssertEqual(taken.original, photo, "the file the camera made, untouched")
        let facts = try XCTUnwrap(PhotoFileFacts(taken.chosen))
        XCTAssertEqual([facts.width, facts.height], [60, 45])
        XCTAssertEqual(filed.photos, [taken])
    }

    func testAskingForOneLeavesTheNextAsItWas() async throws {
        let (service, filed) = make(upright())
        _ = try await WearersPhotoScope.$isActive.withValue(true) {
            try await PhotoShapeScope.$asked.withValue(.landscape) { try await service.captureShapedPhoto() }
        }
        _ = try await WearersPhotoScope.$isActive.withValue(true) { try await service.captureShapedPhoto() }
        XCTAssertEqual(filed.photos.map { $0.landscape != nil }, [true, false])
    }

    /// The answer may be in the part that would be cut off.
    func testAPhotoTakenToAnswerAQuestionIsWhole() async throws {
        let photo = upright()
        let (service, filed) = make(photo)
        Config.setPhotoShape(.landscape)
        let taken = try await service.capturePhoto()
        XCTAssertEqual(taken, photo)
        XCTAssertEqual(filed.photos, [ShapedPhoto(original: photo)])
    }

    /// Avenkin describes the whole photo, whatever shape the wearer keeps.
    func testThePhotoAvenkinLooksAtIsWhole() async throws {
        let photo = upright()
        let (service, filed) = make(photo)
        Config.setPhotoShape(.landscape)
        let seen = try await WearersPhotoScope.$isActive.withValue(true) { try await service.capturePhoto() }
        XCTAssertEqual(seen, photo)
        XCTAssertNotNil(filed.photos.first?.landscape)
    }

    /// PhotoKit cannot run here, so this holds the calls in place: one photo, the camera's own file,
    /// with the landscape version as its edit.
    func testTheLandscapeVersionIsAnEditOfTheOriginal() throws {
        let album = try XCTUnwrap(SourceTree.appSource("Services/GlassesPhotoAlbum.swift")).text
        for call in ["let request = photoRequest(original)", "PHContentEditingOutput(placeholderForCreatedAsset: placeholder)",
                     "request.contentEditingOutput = edit"] {
            XCTAssertTrue(album.contains(call), call)
        }
    }
}

/// "Take a landscape photo", in every language there are phrases for.
final class LandscapePhotoPhraseTests: XCTestCase {

    func testEnglish() {
        let parser = VoiceCommandParser(language: "en-NZ")
        for text in ["take a landscape photo", "Take a landscape picture of the harbour.", "take a photo in landscape",
                     "can you take a picture in landscape mode", "snap a landscape photo"] {
            XCTAssertTrue(parser.isPhoto(text), text)
            XCTAssertTrue(parser.isLandscapePhoto(text), text)
        }
        for text in ["take a photo", "take a photo of the landscape", "take a picture of this landscape"] {
            XCTAssertTrue(parser.isPhoto(text), text)
            XCTAssertFalse(parser.isLandscapePhoto(text), text)
        }
        for text in ["how do i take a landscape photo", "what is landscape mode", "i like landscape photos"] {
            XCTAssertFalse(parser.isLandscapePhoto(text), text)
        }
    }

    /// Each says "take a landscape photo", then takes a photo of the scenery or just a photo.
    private let said: [(language: String, landscape: [String], ordinary: [String])] = [
        ("es-ES", ["haz una foto horizontal", "toma una foto en horizontal"], ["haz una foto del paisaje"]),
        ("fr-CA", ["prends une photo en paysage", "prends une photo en mode paysage"], ["prends une photo du paysage"]),
        ("it-IT", ["fai una foto in orizzontale", "scatta una foto orizzontale"], ["fai una foto del paesaggio"]),
        ("pt-BR", ["tira uma foto na horizontal", "tire uma foto em modo paisagem"], ["tira uma foto da paisagem"]),
        ("pt-PT", ["tira uma fotografia na horizontal"], ["tira uma fotografia da paisagem"]),
        ("nl-NL", ["maak een liggende foto", "maak een foto in liggend formaat"], ["maak een foto van het landschap"]),
        ("de-DE", ["mach ein Foto im Querformat", "Kannst du ein Foto im Querformat machen?"],
         ["mach ein Foto von der Landschaft"]),
        ("pl-PL", ["zrób poziome zdjęcie", "zrób zdjęcie w poziomie"], ["zrób zdjęcie krajobrazu"]),
        ("mi-NZ", ["tangohia he whakaahua whakapae", "tango whakaahua whakapae"],
         ["tangohia he whakaahua o te horanuku"]),
        ("cs-CZ", ["vyfoť to na šířku", "udělej fotku na šířku"], ["udělej fotku krajiny"]),
        ("hu-HU", ["készíts egy fekvő képet", "készíts egy képet fekvő módban"], ["készíts egy képet a tájról"]),
        ("ru-RU", ["сделай горизонтальное фото", "сделай фото горизонтально"], ["сделай фото пейзажа"]),
        ("uk-UA", ["зроби горизонтальне фото", "зроби фото горизонтально"], ["зроби фото краєвиду"]),
        ("sv-SE", ["ta en liggande bild", "ta en bild i liggande format"],
         ["ta en bild på landskapet"]),
        ("da-DK", ["tag et billede på tværs", "tag et liggende billede"],
         ["tag et billede af landskabet"]),
        ("nb-NO", ["ta et liggende bilde", "ta et bilde i liggende format"],
         ["ta et bilde av landskapet"]),
        ("fi-FI", ["ota vaakakuva", "ota kuva vaakasuunnassa"],
         ["ota kuva maisemasta"]),
        ("th-TH", ["ถ่ายรูปแนวนอนให้หน่อย", "ช่วยถ่ายภาพแนวนอน"],
         ["ช่วยถ่ายรูปวิวตรงหน้า"]),
        ("id-ID", ["ambil foto lanskap", "ambil foto dalam mode lanskap"],
         ["ambil foto pemandangan"]),
        ("ms-MY", ["ambil gambar landskap", "ambil gambar secara melintang"],
         ["ambil gambar pemandangan itu"]),
        ("ar-SA", ["التقط صورة أفقية", "خذ صورة بالعرض"], ["التقط صورة للمنظر"]),
        ("ur-PK", ["لینڈ اسکیپ تصویر لو", "لینڈ اسکیپ موڈ میں تصویر لو"], ["لینڈ اسکیپ کی تصویر لو"]),
        ("hi-IN", ["लैंडस्केप फ़ोटो लो", "लैंडस्केप में फोटो खींचो"], ["घर की एक फ़ोटो लो"]),
        ("he-IL", ["צלם תמונה לרוחב", "צלם תמונת רוחב"], ["צלם תמונה של הנוף"]),
        ("ko-KR", ["가로로 사진 찍어 줘", "사진 가로로 찍어줘"], ["풍경 사진 찍어 줘"]),
        ("ja-JP", ["横向きで写真を撮って", "写真を横向きで撮って"], ["風景の写真を撮って"]),
        ("zh-CN", ["横着拍张照", "拍张横版照片"], ["拍张照"]),
        ("zh-TW", ["橫著拍張照", "拍張橫版照片"], ["拍張照"]),
        ("zh-HK", ["打橫影張相", "影張橫相"], ["影張相"]),
    ]

    func testEveryOtherLanguage() {
        for (language, landscape, ordinary) in said {
            let parser = VoiceCommandParser(language: language)
            for text in landscape + ["take a landscape photo"] {
                XCTAssertTrue(parser.isLandscapePhoto(text), "\(language): \(text)")
            }
            for text in ordinary {
                XCTAssertTrue(parser.isPhoto(text), "\(language): \(text)")
                XCTAssertFalse(parser.isLandscapePhoto(text), "\(language): \(text)")
            }
        }
        let rows = Set(said.map { CommandPhrases.writesCantonese($0.language) ? CommandPhrases.cantoneseRow
                                                                               : CommandPhrases.languageCode($0.language) })
        XCTAssertEqual(rows.union(["en"]), Set(CommandPhrases.shipped.rows.keys))
    }
}
