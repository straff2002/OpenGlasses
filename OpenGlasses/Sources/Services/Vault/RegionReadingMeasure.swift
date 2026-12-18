import Foundation

/// How a recognised page's regions read (Plan MA §3, *Regions*): of its regions — title,
/// paragraphs, list items, tables — how many came back empty, and how many came back under the
/// low-confidence floor. One unreadable paragraph in twenty is a fair page; a page-wide mean
/// confidence hides it.
///
/// The floor is `ScanRenderPolicy.lowConfidenceFloor`, the one the import already counts pages
/// against. An empty region is counted as empty only, never also under the floor, so the two
/// counts add.
///
/// Pure, and not yet wired: the reading grade (P3) is what will read it. Nothing here is persisted
/// or shown.
struct RegionReadingMeasure: Equatable, Sendable {
    /// Regions on the page.
    let regions: Int
    /// Regions that came back with no text.
    let empty: Int
    /// Regions with text whose mean word confidence is under the floor.
    let underFloor: Int

    init(regions: Int, empty: Int, underFloor: Int) {
        self.regions = regions
        self.empty = empty
        self.underFloor = underFloor
    }

    init(layout: RecognisedLayout, policy: ScanRenderPolicy = ScanRenderPolicy()) {
        regions = layout.blocks.count
        empty = layout.blocks.filter(\.isEmpty).count
        underFloor = layout.blocks.filter { !$0.isEmpty && $0.confidence < policy.lowConfidenceFloor }.count
    }

    /// Regions that read badly, empty or under the floor.
    var readBadly: Int { empty + underFloor }

    /// The share of the page's regions that read badly, 0–1; zero for a page with no regions.
    var shareReadBadly: Double {
        regions == 0 ? 0 : Double(readBadly) / Double(regions)
    }
}
