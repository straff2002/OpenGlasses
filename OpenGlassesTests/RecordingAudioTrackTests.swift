import AVFoundation
import CoreMedia
import XCTest
@testable import OpenGlasses

/// Build 846: a voice-started recording lost. The writer refused the first audio buffer (−11800,
/// −16122 underneath), stopped taking frames, the stall watchdog ended the recording 15 s later
/// blaming the glasses, and `finished` still logged success. These cover each link: the sample
/// buffer the writer is handed, the encoder settings, the watchdog, what the wearer hears, the
/// `finished` line and the chosen-folder copy that failed with 513.
final class RecordingAudioTrackTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AudioTrack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - PCMSampleBuffer

    private func pcm(rate: Double, channels: AVAudioChannelCount = 1, frames: AVAudioFrameCount,
                     common: AVAudioCommonFormat = .pcmFormatFloat32, interleaved: Bool = false) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: common, sampleRate: rate,
                                                 channels: channels, interleaved: interleaved))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        return buffer
    }

    func testASampleBufferCarriesItsAudioAndOneSamplesDuration() throws {
        let buffer = try pcm(rate: 16_000, frames: 1_600)
        let sample = try XCTUnwrap(PCMSampleBuffer.make(from: buffer, presentationTime: CMTime(value: 1, timescale: 2)))
        XCTAssertTrue(CMSampleBufferDataIsReady(sample))
        XCTAssertEqual(CMSampleBufferGetNumSamples(sample), 1_600)
        XCTAssertEqual(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(CMTimeGetSeconds(CMSampleBufferGetDuration(sample)), 0.1, accuracy: 1e-6)
        XCTAssertEqual(CMTimeGetSeconds(PCMSampleBuffer.duration(of: buffer)), 0.1, accuracy: 1e-9)
    }

    func testIntegerInterleavedStereoIsWrappedToo() throws {
        let buffer = try pcm(rate: 48_000, channels: 2, frames: 480, common: .pcmFormatInt16, interleaved: true)
        let sample = try XCTUnwrap(PCMSampleBuffer.make(from: buffer, presentationTime: .zero))
        XCTAssertTrue(CMSampleBufferDataIsReady(sample))
        XCTAssertEqual(CMSampleBufferGetNumSamples(sample), 480)
    }

    func testAnEmptyBufferIsNotWrapped() throws {
        let buffer = try pcm(rate: 16_000, frames: 0)
        XCTAssertNil(PCMSampleBuffer.make(from: buffer, presentationTime: .zero))
        let filled = try pcm(rate: 16_000, frames: 160)
        XCTAssertNil(PCMSampleBuffer.make(from: filled, presentationTime: .invalid))
    }

    /// The mechanism, kept as evidence: a timing entry carrying the whole buffer's duration — how
    /// all three recorders built it — leaves the sample buffer without its audio, and that empty
    /// sample buffer is what the writer refused with −11800 / −16122.
    func testTheOldWholeBufferTimingLeftTheAudioOut() throws {
        let buffer = try pcm(rate: 16_000, frames: 1_600)
        let description = try XCTUnwrap(PCMSampleBuffer.formatDescription(for: buffer.format))
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1_600, timescale: 16_000),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
                             makeDataReadyCallback: nil, refcon: nil, formatDescription: description,
                             sampleCount: 1_600, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                             sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        let built = try XCTUnwrap(sample)
        let status = CMSampleBufferSetDataBufferFromAudioBufferList(
            built, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0, bufferList: buffer.audioBufferList)
        XCTAssertNotEqual(status, noErr)
        XCTAssertFalse(CMSampleBufferDataIsReady(built))
    }

    // MARK: - The writer takes the recorder's audio

    /// The recorder's own encoder settings, fed through `PCMSampleBuffer` at every rate a route
    /// can deliver (8 kHz narrowband HFP, 16 kHz wideband HFP, 24 kHz, 48 kHz phone mic): every
    /// buffer is accepted and the file finishes. Before the fix the first buffer failed the writer
    /// at every rate; with the old 64 kbps it would still have failed (−11861) once that was fixed.
    func testTheWriterAcceptsTheRecordersAudioAtEveryRouteRate() async throws {
        for rate in [8_000.0, 16_000, 24_000, 48_000] {
            let url = root.appendingPathComponent("audio-\(Int(rate)).mp4")
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: VideoRecordingService.audioOutputSettings)
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            XCTAssertTrue(writer.startWriting(), "start at \(Int(rate)) Hz")
            writer.startSession(atSourceTime: .zero)

            var time = CMTime.zero
            for index in 0..<30 {
                let buffer = try pcm(rate: rate, frames: AVAudioFrameCount(rate / 50))
                let sample = try XCTUnwrap(PCMSampleBuffer.make(from: buffer, presentationTime: time))
                var waited = 0
                while !input.isReadyForMoreMediaData && waited < 2_000 {
                    try await Task.sleep(nanoseconds: 1_000_000)
                    waited += 1
                }
                XCTAssertTrue(input.append(sample),
                              "buffer \(index) at \(Int(rate)) Hz: \(String(describing: writer.error))")
                time = CMTimeAdd(time, PCMSampleBuffer.duration(of: buffer))
            }
            input.markAsFinished()
            await writer.finishWriting()
            XCTAssertEqual(writer.status, .completed, "\(Int(rate)) Hz: \(String(describing: writer.error))")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testAudioSettingsStayWithinWhatTheEncoderTakesAt16kMono() {
        XCTAssertEqual(VideoRecordingService.audioSampleRate, 16_000)
        XCTAssertLessThanOrEqual(VideoRecordingService.audioBitRate, 48_000)
    }

    // MARK: - Watchdog

    func testAFailedWriterStopsAtOnceAndIsNotBlamedOnTheGlasses() {
        let now = Date()
        XCTAssertEqual(VideoRecordingService.autoStopReason(isRecording: true, writerFailed: true,
                                                            lastFrameAt: now, now: now), .writerFailed)
        XCTAssertEqual(VideoRecordingService.autoStopReason(isRecording: true, writerFailed: true,
                                                            lastFrameAt: nil, now: now), .writerFailed)
        XCTAssertEqual(VideoRecordingService.autoStopReason(isRecording: true, writerFailed: true,
                                                            lastFrameAt: now.addingTimeInterval(-20), now: now),
                       .writerFailed)
    }

    func testAStalledStreamStillStopsAndAHealthyOneDoesNot() {
        let now = Date()
        XCTAssertEqual(VideoRecordingService.autoStopReason(isRecording: true, writerFailed: false,
                                                            lastFrameAt: now.addingTimeInterval(-15), now: now),
                       .streamStalled)
        XCTAssertNil(VideoRecordingService.autoStopReason(isRecording: true, writerFailed: false,
                                                          lastFrameAt: now.addingTimeInterval(-14), now: now))
        XCTAssertNil(VideoRecordingService.autoStopReason(isRecording: true, writerFailed: false,
                                                          lastFrameAt: nil, now: now))
        XCTAssertNil(VideoRecordingService.autoStopReason(isRecording: false, writerFailed: true,
                                                          lastFrameAt: nil, now: now))
    }

    /// A long recording is never stopped for its length: an hour of healthy frames is left alone.
    func testThereIsNoTimeLimit() {
        let now = Date()
        XCTAssertNil(VideoRecordingService.autoStopReason(isRecording: true, writerFailed: false,
                                                          lastFrameAt: now.addingTimeInterval(-0.1), now: now))
    }

    // MARK: - What the wearer hears

    func testAWriterFailureNeverBlamesTheGlassesOrClaimsASave() {
        let spoken = VideoRecordingService.autoStopAnnouncement(
            reason: .writerFailed, duration: "00:15", filed: true, encodeFailed: true,
            filingNote: "The recording couldn't be finished properly and may not play.")
        XCTAssertFalse(spoken.contains("glasses"))
        XCTAssertFalse(spoken.contains("saved the"))
        XCTAssertTrue(spoken.contains("could not be written"))
        XCTAssertTrue(spoken.hasSuffix("may not play."))
    }

    func testAStallSaysSavedOnlyForAFinishedFile() {
        let clean = VideoRecordingService.autoStopAnnouncement(
            reason: .streamStalled, duration: "00:15", filed: true, encodeFailed: false, filingNote: nil)
        XCTAssertTrue(clean.contains("saved the 00:15"))

        let broken = VideoRecordingService.autoStopAnnouncement(
            reason: .streamStalled, duration: "00:15", filed: true, encodeFailed: true, filingNote: "Kept.")
        XCTAssertFalse(broken.contains("saved"))
        XCTAssertTrue(broken.hasSuffix("Kept."))

        let lost = VideoRecordingService.autoStopAnnouncement(
            reason: .streamStalled, duration: "00:15", filed: false, encodeFailed: false, filingNote: nil)
        XCTAssertTrue(lost.contains("could not be saved"))
    }

    // MARK: - The finished line

    func testFinishedReportsTheWritersResultNotJustAFileName() {
        let url = URL(fileURLWithPath: "/tmp/x.mp4")
        XCTAssertTrue(VideoRecordingService.finishedCleanly(outputURL: url, writerFailure: nil))
        XCTAssertFalse(VideoRecordingService.finishedCleanly(outputURL: url, writerFailure: "-11800"))
        XCTAssertFalse(VideoRecordingService.finishedCleanly(outputURL: nil, writerFailure: nil))
    }

    // MARK: - Chosen folder (513)

    private struct DeniedCopy: RecordingFileOperating {
        let error: Error
        private let real = RecordingFileManagerOperations()
        func fileExists(at url: URL) -> Bool { real.fileExists(at: url) }
        func createDirectory(at url: URL) throws { try real.createDirectory(at: url) }
        func moveItem(at source: URL, to destination: URL) throws { try real.moveItem(at: source, to: destination) }
        func copyItem(at source: URL, to destination: URL) throws { throw error }
    }

    private func filed(copyError: Error) throws -> RecordingFiler.Outcome {
        let source = root.appendingPathComponent("tmp.mp4")
        try Data("footage".utf8).write(to: source)
        let filer = RecordingFiler(recordingsDirectory: root.appendingPathComponent("Recordings"),
                                   folderURL: root.appendingPathComponent("Chosen"),
                                   ops: DeniedCopy(error: copyError))
        return filer.file(source, date: Date(), saveToPhotos: false)
    }

    func testALostFolderPermissionTellsTheWearerToChooseItAgain() throws {
        let outcome = try filed(copyError: CocoaError(.fileWriteNoPermission))
        XCTAssertTrue(outcome.savedToLibrary)
        XCTAssertTrue(outcome.folderAccessDenied)
        XCTAssertTrue(outcome.message?.contains("choose it again in Settings") ?? false)
    }

    func testAnyOtherCopyFailureKeepsTheGeneralNote() throws {
        let outcome = try filed(copyError: CocoaError(.fileWriteOutOfSpace))
        XCTAssertFalse(outcome.folderAccessDenied)
        XCTAssertTrue(outcome.message?.hasPrefix("Couldn't copy the recording to your chosen folder") ?? false)
    }

    func testAccessDeniedIsReadFromCocoaPosixAndUnderlyingErrors() {
        XCTAssertTrue(RecordingFiler.isAccessDenied(NSError(domain: NSCocoaErrorDomain, code: 513)))
        XCTAssertTrue(RecordingFiler.isAccessDenied(NSError(domain: NSCocoaErrorDomain, code: 257)))
        XCTAssertTrue(RecordingFiler.isAccessDenied(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
        XCTAssertTrue(RecordingFiler.isAccessDenied(NSError(
            domain: NSCocoaErrorDomain, code: 512,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])))
        XCTAssertFalse(RecordingFiler.isAccessDenied(NSError(domain: NSCocoaErrorDomain, code: 640)))
    }

    // MARK: - No recorder builds audio sample buffers by hand again

    func testOnlyPCMSampleBufferAttachesAudioToASampleBuffer() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard url.lastPathComponent != "PCMSampleBuffer.swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("CMSampleBufferSetDataBufferFromAudioBufferList(") { offenders.append(url.lastPathComponent) }
        }
        XCTAssertEqual(offenders, [], "build audio sample buffers with PCMSampleBuffer.make")
    }
}
