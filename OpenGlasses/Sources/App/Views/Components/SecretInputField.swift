import SwiftUI

/// A secret-entry field for API keys and tokens (Plan BH hardening). Plain `SecureField`s fight
/// iOS paste for long random strings; this pairs one with an explicit paste button and a
/// reveal toggle so users can paste a key and verify it landed intact.
struct SecretInputField: View {
    let placeholder: String
    @Binding var text: String
    /// What VoiceOver calls the field, for a placeholder that shows a key's shape rather than
    /// naming it ("sk-..."). Nil keeps the placeholder as the name.
    var accessibilityName: String? = nil
    /// Lets the screen put VoiceOver back on the field.
    var accessibilityFocus: AccessibilityFocusState<Bool>.Binding? = nil
    @State private var revealed = false
    @FocusState private var secureFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if revealed {
                    TextField(placeholder, text: $text)
                        .focused($secureFocused)
                        .accessibilityLabel(accessibilityName ?? placeholder)
                        .modifier(OptionalAccessibilityFocus(focus: accessibilityFocus))
                } else {
                    // A SecureField handed an existing long key has been seen drawing nothing on iOS 26
                    // (no dots, no placeholder), so a saved key read as missing. While it isn't
                    // being edited, a stored key shows as a masked summary instead; tapping it
                    // focuses the real field underneath.
                    ZStack(alignment: .leading) {
                        SecureField(placeholder, text: $text)
                            .focused($secureFocused)
                            .opacity(showsSavedSummary ? 0 : 1)
                            .accessibilityLabel(accessibilityName ?? placeholder)
                            .modifier(OptionalAccessibilityFocus(focus: accessibilityFocus))
                            .accessibilityHidden(showsSavedSummary)
                        if showsSavedSummary {
                            Text(Self.maskedSummary(of: text))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                                .onTapGesture { secureFocused = true }
                                .accessibilityLabel(summaryLabel)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint("Double-tap to replace it")
                                .modifier(OptionalAccessibilityFocus(focus: accessibilityFocus))
                        }
                    }
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            // Monospaced only once there is a key to check character by character. The field's
            // font is also the placeholder's, and the wide monospaced face cut translated
            // placeholders short ("Chave de API do ElevenL…", pt-BR build 846).
            .font(text.isEmpty ? .body : .body.monospaced())

            Button {
                let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let pasted {
                    text = pasted
                    keyEntered()
                }
                SessionAnnouncer.say(SetupSpeech.pasted(characters: pasted?.count ?? 0))
            } label: {
                // Drawn as a bare glyph, which measured about 26×17 — under the 44pt floor on a
                // field a user has to operate to get the app working at all. The target grows;
                // the glyph stays exactly where it was drawn.
                Image(systemName: "doc.on.clipboard")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Paste")

            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(revealed ? "Hide" : "Reveal")
        }
        .onChange(of: secureFocused) { _, focused in
            if !focused { keyEntered() }
        }
        .onSubmit(keyEntered)
        .onDisappear(perform: keyEntered)
    }

    /// Keys save on every keystroke, so a key is finished when the person leaves the field. The
    /// review only asks about services that are set up, so a key for anything else asks nothing,
    /// and neither does one still sitting unsaved in a model form.
    private func keyEntered() {
        guard !text.isEmpty else { return }
        CloudSharingReview.shared.run()
    }

    /// A named field belongs to a page that checks the key first, so it can't say "saved" yet.
    private var summaryLabel: String {
        guard let accessibilityName else { return String(localized: "Key saved") }
        return String(localized: "\(accessibilityName), entered")
    }

    private var showsSavedSummary: Bool { !secureFocused && !text.isEmpty }

    /// Bullets plus the last four characters, the way provider consoles list a key — enough to
    /// tell which key is stored without putting the secret on screen.
    static func maskedSummary(of key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 8 else { return "••••••••" }
        return "••••••••" + String(trimmed.suffix(4))
    }
}

private struct OptionalAccessibilityFocus: ViewModifier {
    let focus: AccessibilityFocusState<Bool>.Binding?

    func body(content: Content) -> some View {
        if let focus {
            content.accessibilityFocused(focus)
        } else {
            content
        }
    }
}
