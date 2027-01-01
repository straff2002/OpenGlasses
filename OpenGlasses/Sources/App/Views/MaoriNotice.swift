import SwiftUI

/// What works in te reo Māori and what doesn't, said when someone chooses it.
///
/// The app's own text and commands are in Māori like any other language's. Hearing and speaking it
/// are up to the speech vendors, and few offer Māori, so the notice names them: otherwise a wake
/// word that isn't heard looks like the app's Māori is broken.
enum MaoriNotice {

    static var title: String { String(localized: "Using Māori") }

    static var message: String {
        String(localized: """
        Avenkin's own text and commands come in Māori. Hearing and speaking it is up to the speech services, and few offer Māori.

        To hear you: ElevenLabs, with your own key. Choose it as the Recognizer.
        To speak to you: ElevenLabs or OpenAI. Other voices may mispronounce Māori.
        In live conversations: Gemini or OpenAI.

        Apple offers no Māori, so the wake word, captions and stopping a reply by voice use your phone's other language. No service here hears or speaks Māori offline.
        """, comment: "Alert shown when the wearer chooses te reo Māori. Recognizer is the setting's name.")
    }

    /// The app is in Māori, setup is over and nothing covers the screen, and it hasn't been read.
    static func isDue(appLanguage: String, screenIsClear: Bool, alreadyRead: Bool) -> Bool {
        appLanguage == MaoriText.languageCode && screenIsClear && !alreadyRead
    }
}

extension View {
    func maoriNotice(isPresented: Binding<Bool>, onRead: @escaping () -> Void = {}) -> some View {
        alert(MaoriNotice.title, isPresented: isPresented) {
            Button("OK", action: onRead)
        } message: {
            Text(MaoriNotice.message)
        }
    }

    /// Once, the first time the app opens in Māori. The phone's own Settings choose the app's
    /// language, so opening in it is the first the app knows of the choice.
    func maoriNoticeOnFirstOpening(screenIsClear: Bool) -> some View {
        modifier(MaoriNoticeOnFirstOpening(screenIsClear: screenIsClear))
    }
}

private struct MaoriNoticeOnFirstOpening: ViewModifier {
    let screenIsClear: Bool
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .onChange(of: screenIsClear, initial: true) { _, clear in
                isPresented = MaoriNotice.isDue(appLanguage: Config.preferredLanguageCode, screenIsClear: clear,
                                                alreadyRead: Config.maoriNoticeRead)
            }
            // Marked read on OK, not on showing: one a sheet kept off the screen comes back next time.
            .maoriNotice(isPresented: $isPresented) { Config.maoriNoticeRead = true }
    }
}
