import CoreGraphics
import Foundation
// For `Animation` only: the settle curve belongs with the metrics it settles, so the card and the
// panel cannot drift onto two different motions.
import SwiftUI

/// One shipped action on the Voice tab's home grid.
///
/// Actions are data, not view literals: the grid draws this catalog, the editor arranges it, and
/// every entry resolves through the normal turn pipeline. A `.prompt` is a user turn the user did
/// not have to type; a `.photoPrompt` is the same turn with a still attached. Nothing here calls a
/// tool — the model reaches `calendar` and `reminder` from these turns exactly as it does from
/// speech, so a tile can never do something the wearer could not have asked for.
struct HomeGridAction: Identifiable, Equatable, Codable {
    /// Two kinds, deliberately. Anything that needs a third is a speed-dial `QuickAction`, which
    /// the grid also carries — this type is only the canned-turn half of the catalog.
    enum Kind: String, Codable, Equatable {
        case prompt
        case photoPrompt
    }

    /// Stable across releases: it is what the arrangement persists.
    let id: String
    let label: String
    let icon: String
    let kind: Kind
    /// The user turn this action submits.
    let prompt: String
}

extension HomeGridAction {
    static let meetingsToday = HomeGridAction(
        id: "meetings-today",
        label: "Meetings",
        icon: "calendar",
        kind: .prompt,
        prompt: "What is left on my calendar today? Give me each meeting with its time and where "
              + "it is, one short line each, soonest first.")

    static let tasksToday = HomeGridAction(
        id: "tasks-today",
        label: "Tasks",
        icon: "checklist",
        kind: .prompt,
        prompt: "What reminders are due today? List them briefly, most urgent first, and say if "
              + "anything is already overdue.")

    static let photoToEvent = HomeGridAction(
        id: "photo-to-event",
        label: "Photo → Event",
        icon: "calendar.badge.plus",
        kind: .photoPrompt,
        prompt: "Read this image and create a calendar event from the date, time, place and title "
              + "you find in it. Ask me only if the date or time is genuinely ambiguous, then tell "
              + "me what you created.")

    static let photoToTask = HomeGridAction(
        id: "photo-to-task",
        label: "Photo → Task",
        icon: "text.badge.plus",
        kind: .photoPrompt,
        prompt: "Read this image and add the action items you find in it to my reminders, with due "
              + "dates where the image gives one. Tell me what you added.")

    // Phone-first: none of these needs glasses. A photo action uses the glasses camera when one is
    // connected and the phone's otherwise, and every prompt is a turn the wearer could have spoken.

    static let dailyBrief = HomeGridAction(
        id: "daily-brief",
        label: "Brief",
        icon: "sunrise",
        kind: .prompt,
        prompt: "Brief me on my day: what's coming up, what's due, the weather, and anything I "
              + "should leave early for. Keep it short.")

    static let weather = HomeGridAction(
        id: "weather",
        label: "Weather",
        icon: "cloud.sun",
        kind: .prompt,
        prompt: "What's the weather here today? Current conditions, the high and low, and whether "
              + "rain is coming in the next few hours.")

    static let quickNote = HomeGridAction(
        id: "quick-note",
        label: "Note",
        icon: "note.text",
        kind: .prompt,
        prompt: "I want to save a note. Ask me what to note, then save it and confirm in one line.")

    static let timer = HomeGridAction(
        id: "timer",
        label: "Timer",
        icon: "timer",
        kind: .prompt,
        prompt: "Set a timer for me. Ask how long it should be, then set it and confirm.")

    static let scanDocument = HomeGridAction(
        id: "scan-document",
        label: "Scan Doc",
        icon: "doc.viewfinder",
        kind: .photoPrompt,
        prompt: "This is a photo of a document. Transcribe its text faithfully, keeping the "
              + "headings and lists, then give me a two-line summary of what it is.")

    static let readText = HomeGridAction(
        id: "read-text",
        label: "Read Text",
        icon: "text.magnifyingglass",
        kind: .photoPrompt,
        prompt: "Read out the text in this image exactly as written, in reading order. Don't "
              + "summarise or add commentary.")

    /// The grid as it ships.
    static let builtIns: [HomeGridAction] = [
        meetingsToday, tasksToday, dailyBrief, weather, quickNote, timer,
        photoToEvent, photoToTask, scanDocument, readText,
    ]
}

// MARK: - Grid entries

/// A slot in the home grid — a shipped action, or one of the user's speed-dial actions, which
/// used to ride the dock's scrolling row and keeps its shipped behaviour here.
enum HomeGridEntry: Identifiable, Equatable {
    case builtIn(HomeGridAction)
    case quickAction(QuickAction)

    /// Namespaced, so a speed-dial action can never collide with a shipped one in the arrangement.
    var id: String {
        switch self {
        case .builtIn(let action): return "builtin:\(action.id)"
        case .quickAction(let action): return "quick:\(action.id)"
        }
    }

    /// The name the tile is stored under: English for a shipped one.
    var storedLabel: String {
        switch self {
        case .builtIn(let action): return action.label
        case .quickAction(let action): return action.label
        }
    }

    /// What the tile says, in the app's language.
    var label: String {
        switch self {
        case .builtIn(let action): return action.displayName
        case .quickAction(let action): return action.displayName
        }
    }

    var icon: String {
        switch self {
        case .builtIn(let action): return action.icon
        case .quickAction(let action): return action.icon
        }
    }

    /// Whether running this entry takes a picture first. The grid needs it to gate photo tiles on
    /// a model that cannot see, and VoiceOver needs it because a camera is the one thing a tile
    /// does that the wearer has to be ready for.
    var capturesPhoto: Bool {
        switch self {
        case .builtIn(let action): return action.kind == .photoPrompt
        case .quickAction(let action): return action.type == .photo || action.type == .photoThenPrompt
        }
    }

    /// What VoiceOver says a tile will do. The camera is the difference a hint has to carry; the
    /// drawn glyph is the only other place it exists.
    var spokenHint: String {
        if capturesPhoto { return String(localized: "Takes a photo, then asks about it.") }
        switch self {
        case .builtIn:
            return String(localized: "Double-tap to ask.")
        case .quickAction(let action):
            if action.id == QuickAction.myManuals.id { return String(localized: "Choose one or more manuals for this conversation.") }
            switch action.type {
            case .prompt: return String(localized: "Double-tap to ask.")
            case .homeAssistant: return String(localized: "Double-tap to run this home control.")
            case .siriShortcut: return String(localized: "Double-tap to run this shortcut.")
            case .openApp: return String(localized: "Double-tap to open the app.")
            case .toggleRecording: return String(localized: "Double-tap to start or stop recording.")
            case .photo, .photoThenPrompt: return String(localized: "Takes a photo, then asks about it.")
            }
        }
    }
}

// MARK: - Arrangement

/// The user's arrangement of the home grid, persisted as one small versioned record.
///
/// Removal is a *hide*: the action behind a removed tile is untouched, so a speed-dial action
/// taken off the grid is still in Settings, still on the widget and the watch, and still
/// reachable by voice. Nothing in this type can delete a user's data.
struct HomeGridArrangement: Codable, Equatable {
    static let currentVersion = 1

    var version: Int = currentVersion
    /// Entry ids in the order the grid draws them. Ids this build has no entry for are dropped on
    /// decode; anything available but unmentioned appends, so new built-ins and newly added
    /// speed-dial actions reach an existing arrangement.
    var order: [String] = []
    /// Entries the user took off the grid.
    var hidden: [String] = []

    /// The shipped arrangement: no explicit order, nothing hidden — the catalog's own order.
    static let `default` = HomeGridArrangement()
}

/// Pure composition and order arithmetic for the home grid, so the migration and the salvage rules
/// are provable without a screen — the shape `DockLayout` gives the dock.
///
/// There is no visible ceiling. The grid wraps into rows of three and scrolls vertically inside the
/// dock panel once it outgrows its bounded height, so an entry is never silently cut off; what the
/// grid holds is the editor's business, not the layout's.
enum HomeGridCatalog {
    /// Everything the editor can offer: the shipped actions, then the user's speed dial.
    ///
    /// Each id once, the first of it kept. The stored speed dial does not stop two actions sharing
    /// an id, and every grid and editor list is keyed on the id: two entries with one id would be
    /// two rows under one id. The stored actions are left as they are; only the rows are deduped.
    static func available(quickActions: [QuickAction]) -> [HomeGridEntry] {
        let entries: [HomeGridEntry] = HomeGridAction.builtIns.map(HomeGridEntry.builtIn)
            + quickActions.map(HomeGridEntry.quickAction)
        return RowIdentity.firstOfEach(entries, id: { (entry: HomeGridEntry) in entry.id })
    }

    /// One entry by the id the grid, the arrangement, and now the voice surfaces all use.
    ///
    /// Resolution is against the *catalog*, not the arrangement: a tile the wearer took off the
    /// grid is still their action, and a hardware button or a spoken phrase bound to it must keep
    /// working. Hiding a tile is a layout choice, never a revocation.
    static func entry(id: String, quickActions: [QuickAction]) -> HomeGridEntry? {
        available(quickActions: quickActions).first { $0.id == id }
    }

    /// The grid an arrangement resolves to, against what this build actually has: the stored order
    /// wins, unknown and duplicate ids vanish, hidden entries stay off, and anything available the
    /// order never mentioned appends in catalog order.
    static func entries(arrangement: HomeGridArrangement,
                        quickActions: [QuickAction]) -> [HomeGridEntry] {
        let catalog = available(quickActions: quickActions)
        let byId = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hidden = Set(arrangement.hidden)

        var placed = Set<String>()
        var result: [HomeGridEntry] = []
        for id in arrangement.order {
            guard let entry = byId[id], !placed.contains(id), !hidden.contains(id) else { continue }
            placed.insert(id)
            result.append(entry)
        }
        for entry in catalog where !placed.contains(entry.id) && !hidden.contains(entry.id) {
            result.append(entry)
        }
        return result
    }

}

// MARK: - The dock's one grid

/// The dock grid's metrics, in one place because two views have to agree on them exactly.
///
/// The panel sizes itself to a whole number of rows. It used to take a single scaled constant as its
/// maximum height, which landed mid-tile — on device that read as one and three-quarter rows, with
/// the fourth row's tiles sliced across the panel's edge. A partial tile is not a smaller control,
/// it is an unreachable one, so the height is always `n` complete rows and everything past them is
/// a scroll rather than a crop. That only stays true while the row height the panel snaps to is the
/// tile height the tile actually draws, which is why the floor and the spacing live here rather than
/// as literals inside `BarButton`.
///
/// **One frame, and the page is not an input to it.** The panel is as tall as the screen affords it
/// at all times, on every page. That started as a grid rule — whole rows, nothing sliced — and it is
/// now also what makes the conversation page readable, because the transcript simply inherits the
/// tall frame rather than negotiating for one. A height that depended on the page would grow and
/// shrink under every swipe, which is the round-4 invariant this restores rather than revises: the
/// pager moves between pages; the frame does not move at all.
///
/// **Everything here is measured.** The row is the tile a tile actually drew, and what the panel
/// subtracts from the screen is the height the surface above it actually took. Nothing in this
/// file estimates a layout any more except the one frame before the first measurement arrives —
/// which is what the `default…WithoutMeasurement` names mark.
enum DockGridMetrics {
    /// Columns at every non-accessibility text size. Three, not four: each tile is its own glass
    /// key now rather than a glyph printed on the panel, and a key needs the width to read as one —
    /// four across left ~70 pt cells, which is a caption with a border rather than a button. Three
    /// also gives a caption that fits at Large the room to still fit at xxxLarge, which is what the
    /// old 4→3 step at `.large` existed for.
    static let columns = 3

    /// `BarButton`'s height floor — comfortably past the fingertip minimum, before Dynamic Type
    /// grows the content past it.
    static let tileMinHeight: CGFloat = 80
    static let tileMinWidth: CGFloat = 72
    /// The tile's glyph box and its one caption line, at the default text size. Both are scaled by
    /// the views that draw and measure them; what has to be shared is the base.
    ///
    /// The caption base is a point or two *above* the real line height of `.footnote`,
    /// deliberately. The two failures are not symmetric: an estimate that runs high leaves a
    /// hairline of empty glass under the last row, and one that runs low clips the last row's
    /// tiles — which is the bug this whole type exists to prevent.
    static let tileGlyphBox: CGFloat = 36
    static let tileCaptionLine: CGFloat = 20
    /// Padding above and below a tile's content, inside its glass. Part of the row height, so it
    /// lives here with the parts the panel composes its first-frame estimate from.
    static let tileVerticalPadding: CGFloat = 12
    /// The least padding a tile keeps above and below its content when a page compresses its tiles
    /// to fit another row (`HomeGridPaging.minimumTileHeight`). Six points is the most that can go
    /// before the glyph and caption read as touching the key's edge; the content itself — glyph box
    /// and caption line at the current text size — is never squeezed.
    static let tileMinVerticalPadding: CGFloat = 6
    /// How far past its natural height a tile may stretch to fill a page
    /// (`HomeGridPaging.fit`). Enough to absorb most of a row's worth of leftover across a few
    /// rows; not so much that a one-row page draws keys half again as tall as their content needs.
    static let tileStretchCap: CGFloat = 1.25
    /// The tile's glass corner. Concentric with the panel's 28 pt corner across its 14 pt inset,
    /// rounded up so a key reads as a key rather than as a card.
    static let tileCornerRadius: CGFloat = 20

    /// The square a bundled provider mark is drawn into.
    ///
    /// A tile's SF symbol is drawn at `.title2` — about 22 pt of ink, held up by the stroke
    /// weights and optical corrections every symbol in the family shares. A brand mark has none of
    /// that: it is flat artwork with its own margin baked into its viewBox, so at the symbol's size
    /// it reads visibly lighter and, on device, simply too small to recognise. It takes most of the
    /// tile's glyph box instead — roughly 1.25× the symbol beside it, which is what makes the two
    /// read at one weight in the same row, and still inside the box so the badge overlay clears it.
    ///
    /// **The artwork has to keep its side of this** (Plan HC): a mark's ink fills its own viewBox,
    /// with no clear space baked in, and its path parses on iOS. The OpenAI/ChatGPT marks carried
    /// the brand's clear space inside the box (half the square was margin, so they drew at about
    /// 14 pt) and seven marks wrote their arc flags run together, which the system renderer cannot
    /// read (Gemini drew as a sliver). Both are fixed in the files; `ProviderMarkArtworkTests`
    /// renders every bundled mark and measures its ink, so a new one cannot regress either.
    static let markGlyphBox: CGFloat = 28

    /// Room the page control needs under the pages it indexes, so no tile or transcript line sits
    /// beneath the dots.
    ///
    /// Measured against the dots as drawn, not guessed: SwiftUI centres its page index view inside
    /// the bottom of the tab view's bounds rather than sitting it below them, so reserving only the
    /// capsule's own height still left it overlapping the last row's captions by a few points.
    static let pageIndicatorHeight: CGFloat = 40
    /// Gap between the glyph and the caption inside a tile.
    static let tileStackSpacing: CGFloat = 4
    /// Gap between tiles, in both axes. Wide enough that each key's glass reads as its own shape
    /// rather than the container merging neighbours into one blob.
    static let rowSpacing: CGFloat = 10

    /// Rows to assume before anything has been measured — the first frame, and the only frame
    /// where the panel guesses.
    static let defaultRowsWithoutMeasurement = 3

    /// **The one vertical rhythm.** Every gap between two stacked modules on the Voice tab is this,
    /// and there is no second number: status card ↕ My Day ↕ conversation. A surface whose gaps
    /// are 16, 16 and then whatever the arithmetic happened to leave over does not read as a
    /// rhythm, it reads as a mistake — which is exactly what the sub-row remainder looked like when
    /// it rendered *between* the card and the panel rather than inside the glass.
    static let moduleGap: CGFloat = 16
    /// Below the dock's control row, where the next thing is the tab bar rather than another
    /// module. Not a module gap, so deliberately not `moduleGap`: the mic belongs nearest the thumb.
    static let dockBottomPadding: CGFloat = 8

    /// **The one curve every height change on this surface settles on.**
    ///
    /// Shared so that a card growing and the panel giving way are the *same* motion rather than two
    /// that merely resemble each other. The card and the panel always sum to the screen, so when
    /// only one of them animates and the other simply tracks the measurement, the exchange is exact
    /// and frame-perfect. Two independent animations on the same pair of surfaces is what reads as
    /// jumping, and it is what this constant exists to prevent.
    static let heightSettle: Animation = .easeInOut(duration: 0.25)
    /// The panel's own inset, inside its glass.
    static let panelInset: CGFloat = 14

    /// The mic's diameter at the default text size — the dock's primary control, so the biggest
    /// target on the row by a clear margin.
    static let micButtonSize: CGFloat = 64
    /// The buttons button and the cog beside the mic.
    static let secondaryButtonSize: CGFloat = 52
    /// The mic's drawn circle inside the tab view's bottom accessory, whose height the system
    /// sets. Smaller than the strip, so the activity ring drawn outside it (a turning arc while it
    /// thinks, a pulse while it listens) stays inside the strip's pill instead of being cut off by
    /// its edge. The tap target stays at the 44 pt floor around it.
    static let accessoryMicSize: CGFloat = 34
    /// The buttons button inside the accessory: past the 44 pt floor through its tap target.
    static let accessoryButtonSize: CGFloat = 44
    /// How far the dock's round buttons grow with Dynamic Type. Half again their size, and no more:
    /// four of them share one row, and uncapped at AX5 they would not fit across the screen.
    static let dockButtonMaxScale: CGFloat = 1.5
    /// The grid's page body — the room above its dots — when it fills an area of `areaHeight` in
    /// the conversation's place: the area less the panel's inset above and below and the dots,
    /// and never under one minimum row, so a short area still has its controls and simply pages
    /// further.
    static func gridPageBodyHeight(areaHeight: CGFloat, minimumTileHeight: CGFloat) -> CGFloat {
        guard areaHeight.isFinite else { return minimumTileHeight }
        return max(minimumTileHeight, areaHeight - panelInset * 2 - pageIndicatorHeight)
    }

    /// The panel's pages: everything the screen has left, and nothing else in the expression.
    ///
    /// `reservedHeight` is the real, rendered height of the rest of the tab — the status card, My
    /// Day in whatever state the wearer left it, the captions and notices below them, the zone's
    /// own padding, and the dock's own rhythm with the capsule under it. `nil` until the first
    /// layout has reported it.
    ///
    /// **Measured, not apportioned.** This used to be a share of the screen — 0.24 with My Day
    /// open, 0.52 collapsed — margined so that the tallest plausible card was never clipped. The
    /// margin is the bug: whenever the real card came in shorter than the reservation implied, the
    /// slack rendered as dead glass between the card's bottom and the panel's top, which is what a
    /// phone reported (a 6.6" screen, My Day open and short, ~190 pt of nothing).
    ///
    /// **And the remainder belongs inside the glass, not between the modules.** Measuring the
    /// surface fixed the size of the reservation but not the *place* the leftover landed: snapping
    /// the frame to whole rows left up to a row of it sitting between the card and the panel, next
    /// to gaps that are all 16 pt. So the frame no longer snaps at all — it is pure subtraction,
    /// the glass absorbs every remaining point, and the sub-row remainder now shows as calm empty
    /// space under the last row of tiles where nobody reads it as a broken gap. The whole-row rule
    /// did not go away; it moved to `viewportRows`, which is where it actually bites.
    ///
    /// **Not a function of the page, and not a function of how many tiles there are.** Both were
    /// tried and both were wrong in the same way. Sizing per page made the frame grow and shrink
    /// under every swipe; sizing to the content meant a wearer with a short grid got a short panel
    /// — and the conversation page, which shares that frame, became a two-line window onto a
    /// conversation. One height, held for every page, is what makes the transcript readable and
    /// the pager honest at the same time. Pure subtraction makes that stronger, not weaker: there
    /// is now no term in the expression a page or a slot count could reach.
    static func panelPagesHeight(availableHeight: CGFloat, reservedHeight: CGFloat?,
                                 rowHeight: CGFloat) -> CGFloat {
        let floorHeight = minimumPagesHeight(rowHeight: rowHeight)
        guard availableHeight > 0, let reservedHeight else {
            // The one frame before anything has been measured, in the units the frame now takes.
            return gridHeight(rows: defaultRowsWithoutMeasurement, tileHeight: rowHeight)
                + pageIndicatorHeight
        }
        return max(floorHeight, availableHeight - reservedHeight)
    }

    /// One row and the dots. A panel shorter than this is a panel with no controls, so the zone
    /// above scrolls instead — the same floor the row arithmetic used to hold, in the new units.
    static func minimumPagesHeight(rowHeight: CGFloat) -> CGFloat {
        max(rowHeight, tileMinHeight) + pageIndicatorHeight
    }

    /// Whole rows the grid's **scroll viewport** shows, inside a glass that is no longer snapped.
    ///
    /// This is where P8's rule now lives, and it is where it always bit: a partial tile is not a
    /// smaller control, it is an unreachable one, and the edge a tile can be sliced at is the edge
    /// its scroll view clips against. Snapping the *frame* also satisfied that, but at the cost of
    /// pushing the leftover out between the modules — so the viewport snaps and the glass keeps
    /// the remainder as empty space below it.
    ///
    /// Whole rows by construction: the truncation *is* the snap.
    static func viewportRows(availableHeight: CGFloat, rowHeight: CGFloat) -> Int {
        guard rowHeight > 0, availableHeight > 0 else { return defaultRowsWithoutMeasurement }
        // Every row past the first also costs the gap above it. Dividing by the row alone is how
        // the last row ends up overrunning by exactly the `n - 1` gaps nobody subtracted.
        return max(1, Int((availableHeight + rowSpacing) / (rowHeight + rowSpacing)))
    }

    static func rowsNeeded(slotCount: Int, columns: Int) -> Int {
        guard slotCount > 0, columns > 0 else { return 0 }
        return (slotCount + columns - 1) / columns
    }

    /// The panel's viewport for `rows` complete rows: `n` tiles and the `n - 1` gaps between them,
    /// and never the trailing gap, which is what would let a sliver of the next row show.
    static func gridHeight(rows: Int, tileHeight: CGFloat) -> CGFloat {
        guard rows > 0 else { return 0 }
        return CGFloat(rows) * tileHeight + CGFloat(rows - 1) * rowSpacing
    }
}

/// One slot in the dock panel's wrapped grid.
///
/// The dock used to be controls and the home surface used to carry a second grid of content
/// actions; two grids of identical tiles, one above the other, read as one thing split in half.
/// They are one grid now, and this is what it holds: a control the dock always carries, or a
/// content action that yields with the rest of the home surface.
enum DockSlot: Identifiable, Equatable {
    case control(DockItem)
    case action(HomeGridEntry)

    /// Namespaced against the action ids, which already namespace built-ins against speed dial.
    var id: String {
        switch self {
        case .control(let item): return "control:\(item.rawValue)"
        case .action(let entry): return entry.id
        }
    }

    /// Controls are the dock's job and cannot be taken off it — an arrangement that hides one is
    /// an arrangement that strips the user of the only way to disconnect or switch models.
    var isHideable: Bool {
        if case .control = self { return false }
        return true
    }

    /// Whether a slot the stored order never mentions goes to the *top* of the grid rather than
    /// the bottom. My Manuals and Field Assist's tiles: they arrive with the entitlement, usually long after
    /// the wearer arranged their grid, and the job tiles a technician came for should not land
    /// under the fold behind everything else. Once the wearer places one, the stored order holds
    /// it like any other slot.
    var leadsWhenUnplaced: Bool {
        guard case .action(.quickAction(let action)) = self else { return false }
        return action.id == QuickAction.myManuals.id || QuickAction.fieldAssistManagedActions.contains { $0.id == action.id }
    }

    var editorLabel: String {
        switch self {
        case .control(let item): return item.displayName
        case .action(let entry): return entry.label
        }
    }

    var editorIcon: String {
        switch self {
        case .control(let item): return item.icon
        case .action(let entry): return entry.icon
        }
    }
}

/// Pure composition for the dock's single grid: controls in the order the user arranged them,
/// then content actions, all resolved against one stored arrangement.
enum DockGridCatalog {
    /// Every slot this build can draw. `controlOrder` is the user's existing bar arrangement, so a
    /// dock order stored before the two grids merged still leads without a migration step.
    ///
    /// Each id once, the first of it kept, for the reason `HomeGridCatalog.available` gives: the
    /// dock, its edit page and the Bar Layout editor all draw rows keyed on these ids.
    static func available(controlOrder: [DockItem],
                          quickActions: [QuickAction]) -> [DockSlot] {
        let slots: [DockSlot] = controlOrder.map(DockSlot.control)
            + HomeGridCatalog.available(quickActions: quickActions).map(DockSlot.action)
        return RowIdentity.firstOfEach(slots, id: { (slot: DockSlot) in slot.id })
    }

    /// What the dock draws: the stored order wins, unknown and duplicate ids vanish, hidden actions
    /// stay off, hidden *controls* are ignored, and anything available the order never mentioned
    /// appends in catalog order — except a slot that `leadsWhenUnplaced`, which goes in front.
    ///
    /// `showsActions` is the home surface's yielding rule reaching the dock — while the assistant
    /// thinks or speaks, while captions are live, and while the mic is open, the content tiles give
    /// their rows back and the controls close up behind them.
    static func slots(arrangement: HomeGridArrangement,
                      controlOrder: [DockItem],
                      quickActions: [QuickAction],
                      showsActions: Bool) -> [DockSlot] {
        let catalog = available(controlOrder: controlOrder, quickActions: quickActions)
        let byId = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hidden = Set(arrangement.hidden)

        func keeps(_ slot: DockSlot) -> Bool {
            switch slot {
            case .control: return true
            case .action: return showsActions && !hidden.contains(slot.id)
            }
        }

        var placed = Set<String>()
        var result: [DockSlot] = []
        for id in arrangement.order {
            guard let slot = byId[id], !placed.contains(id) else { continue }
            placed.insert(id)
            if keeps(slot) { result.append(slot) }
        }
        let unplaced = catalog.filter { !placed.contains($0.id) && keeps($0) }
        return unplaced.filter(\.leadsWhenUnplaced) + result
            + unplaced.filter { !$0.leadsWhenUnplaced }
    }

    /// The grid as the wearer stored it, from the two strings the dock persists: what the dock
    /// draws, and what the watch draws its first rows from, so the two cannot disagree.
    static func storedSlots(dockOrder: String,
                            storedArrangement: String,
                            quickActions: [QuickAction],
                            showsActions: Bool,
                            restricted: Bool) -> [DockSlot] {
        let controlOrder = DockLayout.decode(dockOrder)
        let available = available(controlOrder: controlOrder, quickActions: quickActions).map(\.id)
        let arrangement = HomeGridStore.decode(storedArrangement, available: available).arrangement
        return slots(arrangement: arrangement,
                     controlOrder: controlOrder,
                     quickActions: quickActions,
                     showsActions: showsActions)
            .filter { !EditionPresentation.hidesDockSlot($0, restricted: restricted) }
    }
}

// MARK: - Persistence

/// Round-trip helpers for the `@AppStorage` string the grid and its editor share, with the
/// element-wise salvage the app's JSON stores keep: a record this build cannot fully honour is
/// repaired rather than discarded, and what it repaired is named in the log.
enum HomeGridStore {
    struct Decoded: Equatable {
        var arrangement: HomeGridArrangement
        /// Ids the stored record named that this build has no entry for. Reported, not swallowed.
        var droppedIds: [String]
    }

    static func encode(_ arrangement: HomeGridArrangement) -> String {
        guard let data = try? JSONEncoder().encode(arrangement),
              let json = String(data: data, encoding: .utf8) else { return "" }
        return json
    }

    static func decode(_ encoded: String, available: [String]) -> Decoded {
        guard !encoded.isEmpty, let data = encoded.data(using: .utf8) else {
            return Decoded(arrangement: .default, droppedIds: [])
        }
        guard let stored = try? JSONDecoder().decode(HomeGridArrangement.self, from: data) else {
            PrivacyLog.store(.homeGrid, .blobUndecodable)
            return Decoded(arrangement: .default, droppedIds: [])
        }

        let known = Set(available)
        let dropped = (stored.order + stored.hidden).filter { !known.contains($0) }
        if !dropped.isEmpty {
            // The ids themselves come out of a stored blob rather than this build's catalogue, so
            // they are decoded data rather than a vocabulary this file controls; the count is
            // what says "an arrangement from a newer build was salvaged".
            PrivacyLog.store(.homeGrid, .salvaged, count: dropped.count,
                             total: stored.order.count + stored.hidden.count)
        }

        // A record from a version this build doesn't know is still just two lists of ids, so it is
        // salvaged field-wise and re-stamped rather than thrown away.
        var salvaged = HomeGridArrangement()
        salvaged.order = dedupe(stored.order.filter { known.contains($0) })
        salvaged.hidden = dedupe(stored.hidden.filter { known.contains($0) })
        return Decoded(arrangement: salvaged, droppedIds: dropped)
    }

    private static func dedupe(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

// MARK: - Running an entry

/// Whether the active model can take a photo turn in Direct mode. The grid's tiles use this and so
/// do the scenarios (Plan KH P1), so a photo card can never be offered where a photo tile is dimmed.
enum HomeGridPhotoPolicy {
    static func blocksPhoto(activeModel: ModelConfig?) -> Bool {
        guard let activeModel, activeModel.llmProvider == .local else { return false }
        return !activeModel.visionEnabled
    }
}

/// What the home grid needs from the session to run a tile.
///
/// `AppState` is the shipped conformance and every method is an existing seam — the grid adds no
/// entry point of its own. Tests inject a fake, because what has to be provable here is *which*
/// seam an entry reaches, not what the seam then does.
@MainActor
protocol HomeGridSession: AnyObject {
    /// The call `ChatInputBar` makes. A canned tile is a typed turn the user did not type.
    func submitHomePrompt(_ text: String) async
    /// Capture through the glasses camera (phone fallback included), attach the still, submit.
    func submitHomePhotoPrompt(_ text: String) async
    /// Speed-dial actions keep the behaviour they had in the dock, whichever kind they are.
    func runHomeQuickAction(_ action: QuickAction) async
}

/// The one place a grid tile turns into a turn.
enum HomeGridDispatcher {
    static func run(_ entry: HomeGridEntry, on session: HomeGridSession) async {
        switch entry {
        case .builtIn(let action):
            switch action.kind {
            case .prompt:
                await session.submitHomePrompt(action.prompt)
            case .photoPrompt:
                await session.submitHomePhotoPrompt(action.prompt)
            }
        case .quickAction(let action):
            await session.runHomeQuickAction(action)
        }
    }
}
