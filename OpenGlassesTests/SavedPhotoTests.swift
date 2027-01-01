import Photos
import UIKit
import XCTest
@testable import OpenGlasses

/// "Take a photo and save it": the photo is saved and nothing is described.
final class PhotoToSaveCommandTests: XCTestCase {

    private func saves(_ text: String, _ language: String = "en-US") -> Bool {
        VoiceCommandParser(language: language).isPhotoToSave(text)
    }

    func testAPhotoAndNothingElseIsOnlySaved() {
        for text in ["Take a photo using my glasses and save it locally",
                     "take a photo and save it",
                     "Okay, take a picture and save it to my phone, please.",
                     "Can you take a photo of this and save it to my camera roll?",
                     "take a landscape photo and save it",
                     "take a photo in landscape and just save it"] {
            XCTAssertTrue(saves(text), text)
        }
    }

    /// Anything the save phrases don't account for may be something to answer.
    func testAPhotoWithAnythingElseInItIsStillDescribed() {
        for text in ["take a photo",
                     "take a photo, tell me what it says and save it",
                     "take a photo of the sunset and save it",
                     "take a photo and save it to the job",
                     "take a photo but don't save it",
                     "take a photo and save it as a note",
                     "how do i take a photo and save it",
                     "save it",
                     "save the photo"] {
            XCTAssertFalse(saves(text), text)
        }
    }

    func testEveryLanguageCanAskForAPhotoToBeSaved() {
        let said = [
            "es-ES": "haz una foto con mis gafas y guárdala en el móvil",
            "fr-CA": "prends une photo avec mes lunettes et enregistre-la sur mon téléphone",
            "it-IT": "fai una foto e salvala sul telefono",
            "pt-BR": "tira uma foto com meus óculos e salva no celular",
            "pt-PT": "tira uma foto com os meus óculos e guarda no telemóvel",
            "nl-NL": "maak een foto met mijn bril en sla hem op",
            "de-DE": "mach ein foto mit meiner brille und speicher es lokal ab",
            "pl-PL": "zrób zdjęcie okularami i zapisz je w telefonie",
            "mi-NZ": "tangohia he whakaahua ā tiakina ki taku waea",
            "cs-CZ": "udělej fotku a ulož ji do telefonu",
            "hu-HU": "készíts egy fotót és mentsd el a telefonomra",
            "ru-RU": "сделай фото и сохрани его на телефон",
            "uk-UA": "зроби фото і збережи його на телефон",
            "sv-SE": "ta en bild med mina glasögon och spara den",
            "da-DK": "tag et billede med mine briller og gem det",
            "nb-NO": "ta et bilde med brillene mine og lagre det",
            "fi-FI": "ota kuva laseilla ja tallenna se",
            "th-TH": "ถ่ายรูปด้วยแว่นแล้วบันทึกไว้",
            "id-ID": "ambil foto dengan kacamata saya lalu simpan",
            "ms-MY": "ambil gambar dengan cermin mata saya dan simpan",
            "ar-SA": "التقط صورة بنظارتي واحفظها على هاتفي",
            "ur-PK": "تصویر لو اور فون میں محفوظ کر لو",
            "hi-IN": "फ़ोटो लो और फ़ोन में सेव कर लो",
            "he-IL": "צלם תמונה ושמור אותה בטלפון",
            "ko-KR": "안경으로 사진 찍어서 저장해 줘",
            "ja-JP": "メガネで写真を撮って保存してください",
            "zh-CN": "用眼镜拍张照片并保存到手机里",
            "zh-TW": "拍照並儲存",
            "zh-HK": "用眼鏡影張相save低佢",
        ]
        for (language, text) in said {
            XCTAssertTrue(saves(text, language), "\(language): \(text)")
            // English is heard beside every language.
            XCTAssertTrue(saves("take a photo and save it", language), language)
            XCTAssertFalse(saves("take a photo, read it to me and save it", language), language)
        }
    }

    /// Spanish "guarda" saves a photo, and "guarda silencio" is a stop command.
    func testAStopThatOpensWithASaveWordStillStops() {
        XCTAssertTrue(VoiceCommandParser(language: "es-ES").isStop("guarda silencio"))
        for text in ["guarda silencio", "guarda", "haz una foto y guarda silencio"] {
            XCTAssertFalse(saves(text, "es-ES"), text)
        }
        XCTAssertTrue(saves("haz una foto y guarda", "es-ES"))
    }

    func testAPhotoWithAQuestionInItIsDescribedInOtherLanguagesToo() {
        for (language, text) in [
            "es-ES": "haz una foto, dime qué pone y guárdala",
            "de-DE": "mach ein foto, sag mir was da steht und speicher es",
            "fr-FR": "prends une photo mais ne l'enregistre pas",
            "ja-JP": "写真を撮って何が書いてあるか教えて保存して",
            "zh-CN": "拍张照告诉我写了什么然后保存",
        ] {
            XCTAssertFalse(saves(text, language), "\(language): \(text)")
        }
    }
}

/// What the wearer is told about it: never "saved" for a photo that Photos does not have.
final class SavedPhotoReplyTests: XCTestCase {

    func testOnlyASavedPhotoIsSaidToBeSaved() {
        XCTAssertEqual(SavedPhotoReply.line(for: .saved), "Photo saved.")
        for save: PhotoLibrarySaveResult in [.notPermitted(.notDetermined), .notPermitted(.denied),
                                             .notPermitted(.restricted), .failed] {
            let line = SavedPhotoReply.line(for: save)
            XCTAssertTrue(line.hasPrefix("I took the photo"), line)
            XCTAssertFalse(line.contains("Photo saved"), line)
        }
    }

    func testAnOpenJobsLineFollows() {
        XCTAssertEqual(SavedPhotoReply.reply(for: .saved, jobLine: "The photo is on the job."),
                       "Photo saved. The photo is on the job.")
        XCTAssertEqual(SavedPhotoReply.reply(for: .saved, jobLine: nil), "Photo saved.")
    }
}

/// The camera's half: the photo goes to Photos once, and how it went comes back.
@MainActor
final class SavePhotoReportingTests: XCTestCase {

    private final class Library { var photos: [ShapedPhoto] = [] }

    override func setUp() {
        super.setUp()
        PrivateConversationGate.setActive(false)
    }

    override func tearDown() {
        PrivateConversationGate.setActive(false)
        super.tearDown()
    }

    private func make(status: PHAuthorizationStatus = .authorized,
                      result: PhotoLibrarySaveResult = .saved) -> (CameraService, Library) {
        let service = CameraService(backend: MockCameraBackend(isReady: true), phoneCamera: MockPhoneCamera())
        let library = Library()
        service.photoLibraryStatus = { status }
        service.photoLibraryWriter = { photo in
            library.photos.append(photo)
            return result
        }
        return (service, library)
    }

    func testThePhotoIsSavedOnceAndSaidSo() async throws {
        let (service, library) = make()
        let taken = try await service.captureAndSavePhoto()
        XCTAssertEqual(taken.save, .saved)
        XCTAssertEqual(library.photos, [taken.photo])
    }

    func testAPhotoAskedForIsSavedInAPrivateConversationToo() async throws {
        let (service, library) = make()
        PrivateConversationGate.setActive(true)
        let taken = try await service.captureAndSavePhoto()
        XCTAssertEqual(taken.save, .saved)
        XCTAssertEqual(library.photos.count, 1)
    }

    func testARefusalComesBackAsOne() async throws {
        let (service, _) = make(status: .denied, result: .notPermitted(.denied))
        let taken = try await service.captureAndSavePhoto()
        XCTAssertEqual(taken.save, .notPermitted(.denied))
    }

    /// The system's question may be on a phone in a pocket: the turn answers without waiting for it.
    func testTheFirstQuestionOfAllDoesNotHoldTheTurn() async {
        let (service, _) = make(status: .notDetermined)
        service.photoLibraryWriter = { _ in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            return .saved
        }
        let save = await service.savePhotoReporting(ShapedPhoto(original: Data([1])))
        XCTAssertEqual(save, .notPermitted(.notDetermined))
        let saved = await service.lastPhotoIsSaved()
        XCTAssertFalse(saved)
    }

    func testAPhotoTurnKnowsWhetherItsPhotoWasKept() async throws {
        let (service, library) = make()
        _ = try await service.capturePhoto()
        var saved = await service.lastPhotoIsSaved()
        XCTAssertTrue(saved)
        XCTAssertEqual(library.photos.count, 1)

        PrivateConversationGate.setActive(true)
        _ = try await service.capturePhoto()
        saved = await service.lastPhotoIsSaved()
        XCTAssertFalse(saved, "the earlier photo's save says nothing about this one")
        XCTAssertEqual(library.photos.count, 1)
    }

    func testAFailedSaveIsNotSaidToBeSaved() async throws {
        let (service, _) = make(result: .failed)
        _ = try await service.capturePhoto()
        let saved = await service.lastPhotoIsSaved()
        XCTAssertFalse(saved)
    }
}

/// The photo command itself, read from the source: it is one closure inside `AppState`.
final class SavedPhotoHandlerTests: XCTestCase {

    func testASavedPhotoIsAnsweredBeforeAnyModelIsAsked() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift")
        let code = try String(contentsOf: path, encoding: .utf8)
        let start = try XCTUnwrap(code.range(of: "VoiceCommandHandler(label: \"photo\")"))
        let handler = code[start.upperBound...]
        let answered = try XCTUnwrap(handler.range(of: "if let savedReply { return savedReply }"))
        let asked = try XCTUnwrap(handler.range(of: "sendMessageCascading("))
        XCTAssertLessThan(answered.lowerBound, asked.lowerBound)
        XCTAssertTrue(handler[..<answered.lowerBound].contains("if !saveOnly { self.announceConversationCueIfDue() }"),
                      "nothing says an AI is about to answer when none is")
    }
}

/// A photo that nothing here can look at is not a key that doesn't work.
@MainActor
final class NoPictureModelTests: XCTestCase {

    func testTheWearerIsToldTheRealReason() throws {
        for narrate in [true, false] {
            let saved = try XCTUnwrap(SpokenErrorPolicy.photoFailureLine(
                for: LLMError.noVisionModel, photoCaptured: true, narrateModelFailures: narrate, photoSaved: true))
            XCTAssertTrue(saved.hasPrefix("The photo is saved, but none of your AI models can look at pictures."), saved)
            let unsaved = try XCTUnwrap(SpokenErrorPolicy.photoFailureLine(
                for: LLMError.noVisionModel, photoCaptured: true, narrateModelFailures: narrate))
            XCTAssertTrue(unsaved.hasPrefix("I took the photo, but none of your AI models can look at pictures."), unsaved)
            for line in [saved, unsaved] { XCTAssertFalse(line.lowercased().contains("credential"), line) }
        }
    }

    func testItIsNoCredentialAndTheReportNamesIt() {
        XCTAssertNil(CredentialGap.kind(of: LLMError.noVisionModel))
        XCTAssertEqual(ModelFallbackChain.classify(LLMError.noVisionModel), .visionUnavailable)
        XCTAssertEqual(SafeErrorSummary(LLMError.noVisionModel).description, "noVisionModel")
    }

    func testAPhotoTurnWithNoModelThatSeesSaysSoAndOneWithNoModelsDoesNot() async {
        let text = ModelFallbackChain.Candidate(id: "a", isLocalMLX: false, supportsVision: false, contextTokens: 4_096)
        for candidates in [[text], []] {
            do {
                _ = try await ModelCascade.run(candidates: candidates,
                                               needs: .init(requiresVision: true, isBackgrounded: false),
                                               maxAttempts: 4) { _ in "never asked" }
                XCTFail("nothing here can see")
            } catch LLMError.noVisionModel {
                XCTAssertFalse(candidates.isEmpty)
            } catch LLMError.missingAPIKey {
                XCTAssertTrue(candidates.isEmpty)
            } catch { XCTFail("unexpected \(error)") }
        }
    }
}

/// Apple's on-device model and pictures: it answers for itself, and comes after the cloud models.
@MainActor
final class ApplePictureSupportTests: XCTestCase {

    private func model(_ id: String, _ provider: LLMProvider, vision: Bool? = nil) -> ModelConfig {
        ModelConfig(id: id, name: id, provider: provider.rawValue, apiKey: "", model: id, baseURL: "",
                    supportsVision: vision)
    }

    override func tearDown() {
        ApplePictureSupport.setForTesting(nil)
        super.tearDown()
    }

    func testItSeesWhenItsModelSaysSoWhateverWasSaved() {
        for sees in [true, false] {
            ApplePictureSupport.setForTesting(sees)
            for stored in [nil, true, false] {
                let apple = model("apple", .appleOnDevice, vision: stored)
                XCTAssertEqual(apple.visionEnabled, sees)
                XCTAssertEqual(ModelFallbackChain.candidate(from: apple).supportsVision, sees)
            }
        }
    }

    func testAsAFallbackItComesAfterTheCloudAndBeforeADownload() {
        ApplePictureSupport.setForTesting(true)
        let saved = [model("lead", .groq, vision: false), model("local", .local, vision: true),
                     model("apple", .appleOnDevice), model("claude", .anthropic)]
        func order(active: String) -> [String] {
            ModelFallbackChain.candidates(activeId: active, saved: saved, fallbackOrder: [], requiresVision: true).map(\.id)
        }
        XCTAssertEqual(order(active: "lead"), ["lead", "claude", "apple", "local"])
        XCTAssertEqual(order(active: "apple").first, "apple", "the wearer's own choice still leads")
    }

    func testThePictureIsUprightAndNoLargerThanItNeeds() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        }
        let onItsSide = UIImage(cgImage: try XCTUnwrap(image.cgImage), scale: 1, orientation: .right)
        let photo = try XCTUnwrap(onItsSide.jpegData(compressionQuality: 0.9))
        let picture = try XCTUnwrap(ApplePictureSupport.picture(from: photo, maxLongEdge: 100))
        XCTAssertEqual([picture.width, picture.height], [50, 100])
        XCTAssertNil(ApplePictureSupport.picture(from: Data([1, 2, 3])))
    }
}
