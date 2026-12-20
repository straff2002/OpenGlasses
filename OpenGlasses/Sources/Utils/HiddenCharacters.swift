import Foundation

/// Takes out of outside text the characters that draw nothing: an agent's message, a tool's output,
/// a chat line. They can turn a sentence round on screen, split a word so a check misses it, or
/// carry a whole sentence the wearer never sees and a model still reads.
///
/// **Dropped:** direction overrides, embeddings and isolates (U+202A–202E, U+2066–2069), zero-width
/// spaces and word joiners, soft hyphens, Unicode tag characters, annotation marks, blank Hangul
/// fillers, anything else Unicode calls default-ignorable, and control characters.
///
/// **Kept, because writing needs them, and only where it does:**
/// - Line breaks and tabs. A caller that speaks or shows one line handles those itself.
/// - The two joiners (U+200C, U+200D), one at a time after a character outside ASCII: Persian and
///   Indic spelling, and joined emoji. After a Latin letter they only hide.
/// - A variation selector, one at a time: after a character outside ASCII ("❤️") or a keycap's digit
///   ("1️⃣"). The supplementary ones pick an ideograph's form, so they are kept only after one.
/// - The direction marks U+200E, U+200F and U+061C, one at a time. Arabic and Hebrew messages carry
///   them to place punctuation, and unlike an override they can't turn a word round.
/// - The tag characters of the three emoji flags Unicode recommends: England, Scotland and Wales.
///   Any other run of tags goes, after a black flag too, since a run can spell out hidden text.
///
/// Pure. Compiled by the device qualification app as well (`Scripts/local-model-qualification`).
enum HiddenCharacters {

    static func removed(from text: String) -> String {
        guard text.unicodeScalars.contains(where: { classify($0) != .ordinary }) else { return text }

        let scalars = Array(text.unicodeScalars)
        var kept = String.UnicodeScalarView()
        var showsSomething = false
        /// The last scalar kept, and what it was.
        var previous: (scalar: Unicode.Scalar, kind: Kind)?

        func keep(_ scalar: Unicode.Scalar, _ kind: Kind) {
            kept.append(scalar)
            previous = (scalar, kind)
            if kind == .ordinary, !scalar.properties.isWhitespace { showsSomething = true }
        }

        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let kind = classify(scalar)
            switch kind {
            case .ordinary:
                keep(scalar, .ordinary)
                if scalar == blackFlag, let tags = flagTags(in: scalars, after: index) {
                    tags.forEach { keep($0, .ordinary) }
                    index += tags.count
                }
            case .hidden:
                break
            case .joiner:
                if let previous, previous.kind == .ordinary || previous.kind == .selector,
                   !previous.scalar.isASCII, !previous.scalar.properties.isWhitespace {
                    keep(scalar, kind)
                }
            case .selector:
                if let previous, previous.kind == .ordinary, takesSelector(previous.scalar, scalar) {
                    keep(scalar, kind)
                }
            case .directionMark:
                if previous?.kind != .directionMark { keep(scalar, kind) }
            }
            index += 1
        }

        // Direction marks round nothing are nothing: a message of them alone is an empty one.
        if !showsSomething { kept.removeAll { classify($0) == .directionMark } }
        return String(kept)
    }

    // MARK: - Kinds

    private enum Kind { case ordinary, hidden, joiner, selector, directionMark }

    private static func classify(_ scalar: Unicode.Scalar) -> Kind {
        switch scalar.value {
        case 0x20...0x7E, 0x09...0x0D, 0x85:
            return .ordinary
        case 0x200C, 0x200D, 0x180E:            // the joiners, and Mongolian's vowel separator
            return .joiner
        case 0x200E, 0x200F, 0x061C:
            return .directionMark
        case 0xFFF9...0xFFFB:                   // interlinear annotation: hides its own text
            return .hidden
        default:
            let properties = scalar.properties
            if properties.isVariationSelector { return .selector }
            // Not every format character is hidden: Arabic's number and end-of-verse signs are drawn.
            return properties.generalCategory == .control || properties.isDefaultIgnorableCodePoint
                ? .hidden : .ordinary
        }
    }

    private static func takesSelector(_ base: Unicode.Scalar, _ selector: Unicode.Scalar) -> Bool {
        if selector.value >= 0xE0100 { return base.properties.isIdeographic }
        if base.isASCII { return ("0"..."9").contains(base) || base == "#" || base == "*" }
        return !base.properties.isWhitespace
    }

    // MARK: - Flags

    private static let blackFlag: Unicode.Scalar = "\u{1F3F4}"

    /// "gbeng", "gbsct" and "gbwls" in tag characters, each with the cancel tag that ends it.
    private static let flags: [[Unicode.Scalar]] = ["gbeng", "gbsct", "gbwls"].map { region in
        region.unicodeScalars.compactMap { Unicode.Scalar(0xE0000 + $0.value) } + ["\u{E007F}"]
    }

    private static func flagTags(in scalars: [Unicode.Scalar], after index: Int) -> [Unicode.Scalar]? {
        flags.first { scalars[(index + 1)...].starts(with: $0) }
    }
}
