import Foundation

/// A fact in words (Plan MV P0): what is said, what is shown, and where it is printed. Made by
/// template from the fact alone, so no model rewords a number.
///
/// It says what is printed and no more: never whether a reading is right, and never what to do
/// about one. The conditions and the models are always in it, so a technician hears which row it is
/// from. A heading that couldn't be read is said as printed. There is no answer for a value that
/// isn't clear.
struct FactAnswer: Equatable {
    /// "Low fire, natural gas, on the 090XV60C: manifold pressure 0.30 to 0.85 inches of water
    /// column. Table 39, service manual page 67."
    let spoken: String
    /// "Low fire · natural gas · 090XV60C: manifold pressure 0.30 – 0.85 in. w.c."
    let display: String
    /// "Table 39, SM p.67; Table 35, II p.64"
    let citation: String

    init?(_ fact: ManualFact, vocabulary: FactVocabulary) {
        guard !fact.hasUnclearHeadings,
              let value = fact.value.spoken(unit: fact.unit, vocabulary: vocabulary) else { return nil }
        let name = fact.quantityBasis == .known ? fact.quantity : nil
        let printedHeadings = Self.printedHeadings(of: fact)

        var sentences: [String] = []
        if let key = fact.key {
            let about = Self.spokenScope(fact.scope) + printedHeadings
            sentences.append(FactText.sentence(([key] + about).joined(separator: ", ") + ": " + value))
        } else {
            let about = fact.conditions.map(\.value) + Self.spokenScope(fact.scope) + printedHeadings
            let said = [name, value].compactMap { $0 }.joined(separator: " ")
            sentences.append(FactText.sentence(
                FactText.capitalised(about.isEmpty ? said : about.joined(separator: ", ") + ": " + said)))
        }
        sentences += fact.notes.map { FactText.sentence("Note: " + $0) }
        if fact.hasMissingNote { sentences.append("It is marked with a note that isn't with the table.") }
        if let picture = fact.pictureNote {
            sentences.append(FactText.sentence("It was " + picture))
            if fact.notes.isEmpty { sentences.append("Any note printed with it wasn't read.") }
        }
        sentences.append(FactText.sentence(fact.citation.spoken(vocabulary)))
        spoken = sentences.joined(separator: " ")

        let shown = Self.shownValue(of: fact)
        if let key = fact.key {
            let about = [key] + Self.shownScope(fact.scope) + printedHeadings
            display = about.joined(separator: " \u{00B7} ") + ": " + shown
        } else {
            let about = fact.conditions.map(\.value) + Self.shownScope(fact.scope) + printedHeadings
            let said = [name, shown].compactMap { $0 }.joined(separator: " ")
            display = FactText.capitalised(about.isEmpty ? said : about.joined(separator: " \u{00B7} ") + ": " + said)
        }
        citation = fact.citation.display
    }

    /// The headings that couldn't be read, as printed: `under "LP conversion"`,
    /// `row "Power on, idle"`, `column "Expected VAC"`.
    static func printedHeadings(of fact: ManualFact) -> [String] {
        var out = fact.unreadTitles.map { "under \"\(CoreCitation.read($0).title)\"" }
        if fact.unreadRow {
            // A key is already said, so only what else its row says is left.
            let row = fact.row.filter { $0 != fact.key }.joined(separator: ", ")
            if !row.isEmpty { out.append("row \"\(row)\"") }
        }
        if fact.unreadColumn, !fact.column.isEmpty { out.append("column \"\(fact.column.joined(separator: ", "))\"") }
        return out
    }

    private static func spokenScope(_ scope: FactScope) -> [String] {
        unique(scope.parts.compactMap { part -> String? in
            switch part.reading {
            case .unstated, .unread: return nil
            case .all: return "all models"
            case .only(let names): return "on the " + FactText.list(names)
            case .allExcept(let names): return "all models except the " + FactText.list(names)
            }
        })
    }

    private static func shownScope(_ scope: FactScope) -> [String] {
        unique(scope.parts.compactMap { part -> String? in
            switch part.reading {
            case .unstated, .unread: return nil
            case .all: return "all models"
            case .only(let names): return names.joined(separator: ", ")
            case .allExcept(let names): return "all models except " + names.joined(separator: ", ")
            }
        })
    }

    private static func shownValue(of fact: ManualFact) -> String {
        if case .entries(let entries) = fact.value {
            return entries.map { $0.label.isEmpty ? $0.text : "\($0.label): \($0.text)" }.joined(separator: " \u{00B7} ")
        }
        guard let unit = fact.unit, !fact.unitIsInCell else { return fact.printed }
        return fact.printed + " " + unit
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }
}
