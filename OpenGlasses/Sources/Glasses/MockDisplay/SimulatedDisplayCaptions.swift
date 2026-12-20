#if DAT_MOCK_DISPLAY
import Foundation
import UIKit
import WebKit

/// Captions on the simulated Display (Plan OH), development only, on the iOS Simulator.
///
/// The Simulator can't recognise speech, so this starts captions with the Captions button's own
/// action and hands the caption service the lines a recogniser and translator would: the text as it
/// grows, then the finished line. From there it is the app's path: the caption service, the caption
/// builder, the HUD and `MetaDisplayBackend`. What the lens drew after each step is saved in
/// Documents/captions-on-lens/ beside captions.log, which also says how long a line took to show.
/// Only invented text.
@MainActor
struct SimulatedDisplayCaptions {
    let appState: AppState
    let lab: SimulatedDisplayLab

    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("captions-on-lens", isDirectory: true)
    }

    private final class State {
        var lines: [String] = []
        var step = 0
    }
    private let state = State()

    func run() async {
        let files = FileManager.default
        try? files.removeItem(at: Self.folder)
        try? files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        lab.previewVisible = true
        let connected = await wait(20) {
            appState.glassesPhase == .connected && appState.glassesDisplay.deviceSupportsDisplay()
        }
        write("connected=\(connected) phase=\(appState.glassesPhase)")

        write("button: \(await appState.captionsController.toggle()), running=\(appState.ambientCaptions.isActive)")
        await say("Hello dear passengers, the train to Hue departs at 9:00 a.m. Please line up at gate number 3.",
                  original: "Kính chào quý khách, tàu đi Huế khởi hành lúc 9 giờ sáng. Xin xếp hàng ở cửa số 3.",
                  language: "vi", name: "vietnamese")
        await say("The next train departs at 9 o'clock. Please wait at platform 3.",
                  original: "次の電車は9時に出発します。3番ホームでお待ちください。", language: "ja", name: "japanese")
        await say("This temple was built in 1601 beside the river. It has seven storeys, and each one was added by a "
                  + "different family. Please take off your shoes before you go in, keep your voice low, and don't "
                  + "photograph the altar. The garden behind it is open until five, and the tea house until six.",
                  original: nil, language: "vi", name: "long")
        write("button: \(await appState.captionsController.toggle()), running=\(appState.ambientCaptions.isActive)")
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        await capture("after-stop")
        write("done")
    }

    /// One line the way it arrives: a few words more each time, then finished.
    private func say(_ text: String, original: String?, language: String, name: String) async {
        let words = text.split(separator: " ")
        for end in stride(from: 3, to: words.count, by: 3) {
            appState.ambientCaptions.handleTranslationSegment(
                .init(text: words.prefix(end).joined(separator: " "), isFinal: false, language: language))
            try? await Task.sleep(nanoseconds: 300_000_000)
            if end == 6 { await capture("\(name)-live") }
        }
        let sent = Date()
        appState.ambientCaptions.handleTranslationSegment(
            .init(text: text, isFinal: true, language: language, original: original))
        let last = String(words.last ?? "")
        let shown = await wait(10) { await lensText().contains(last) }
        write("\(name): finished line on the lens=\(shown) after \(String(format: "%.1f", Date().timeIntervalSince(sent))) s")
        await capture("\(name)-final")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }

    private func capture(_ name: String) async {
        state.step += 1
        try? await Task.sleep(nanoseconds: 500_000_000)
        let file = String(format: "%02d-%@.png", state.step, name)
        try? lab.snapshot()?.pngData()?.write(to: Self.folder.appendingPathComponent(file))
        write("\(file) | \(await lensText())")
    }

    private func lensText() async -> String {
        guard let web = lab.previewPanel.webView as? WKWebView,
              let text = try? await web.evaluateJavaScript("document.body.innerText") as? String else { return "" }
        return text.replacingOccurrences(of: "\n", with: " / ")
    }

    private func write(_ line: String) {
        state.lines.append(line)
        try? Data((state.lines.joined(separator: "\n") + "\n").utf8)
            .write(to: Self.folder.appendingPathComponent("captions.log"))
    }

    private func wait(_ seconds: Double, until condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return await condition()
    }
}
#endif
