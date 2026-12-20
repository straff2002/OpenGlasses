import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A field that takes one sticker from the keyboard and nothing else (Plan OJ). iOS hands a Memoji,
/// Genmoji or cut-out over as an `NSAdaptiveImageGlyph`; a pasted picture arrives on the pasteboard.
/// Typed text is cleared: there is nothing here to write.
struct StickerField: UIViewRepresentable {
    let onPicture: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPicture: onPicture) }

    func makeUIView(context: Context) -> StickerTextView {
        let view = StickerTextView()
        view.supportsAdaptiveImageGlyph = true
        view.allowsEditingTextAttributes = true
        view.font = .preferredFont(forTextStyle: .largeTitle)
        view.adjustsFontForContentSizeCategory = true
        view.textAlignment = .center
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.delegate = context.coordinator
        view.accessibilityLabel = String(localized: "Sticker")
        view.accessibilityHint = String(localized: "Opens the emoji keyboard. Choose a sticker to add it.")
        view.onPaste = { [weak coordinator = context.coordinator] data in coordinator?.onPicture(data) }
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: StickerTextView, context: Context) { context.coordinator.onPicture = onPicture }

    final class Coordinator: NSObject, UITextViewDelegate {
        var onPicture: (Data) -> Void
        init(onPicture: @escaping (Data) -> Void) { self.onPicture = onPicture }

        func textViewDidChange(_ textView: UITextView) {
            // A keyboard still composing a word has marked text; clearing it would fight the input.
            guard textView.markedTextRange == nil, textView.textStorage.length > 0 else { return }
            let picture = Self.picture(in: textView.attributedText)
            textView.text = ""
            if let picture { onPicture(picture) }
        }

        static func picture(in text: NSAttributedString) -> Data? {
            var found: Data?
            let all = NSRange(location: 0, length: text.length)
            text.enumerateAttribute(.adaptiveImageGlyph, in: all) { value, _, stop in
                guard let glyph = value as? NSAdaptiveImageGlyph else { return }
                found = glyph.imageContent
                stop.pointee = true
            }
            if let found { return found }
            text.enumerateAttribute(.attachment, in: all) { value, _, stop in
                guard let attachment = value as? NSTextAttachment,
                      let data = attachment.contents ?? attachment.fileWrapper?.regularFileContents
                        ?? attachment.image?.pngData() else { return }
                found = data
                stop.pointee = true
            }
            return found
        }
    }
}

final class StickerTextView: UITextView {
    var onPaste: ((Data) -> Void)?

    /// Opens on the emoji keyboard, where the stickers are, when the wearer has it.
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
    }

    /// Needed for iOS to ask `textInputMode` again each time the field opens.
    override var textInputContextIdentifier: String? { "character-sticker" }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) { return UIPasteboard.general.hasImages }
        return false
    }

    override func paste(_ sender: Any?) {
        guard let provider = UIPasteboard.general.itemProviders.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }) else { return }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
            guard let data else { return }
            Task { @MainActor in self?.onPaste?(data) }
        }
    }
}
