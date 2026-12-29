import Foundation

/// A press on a lens button, stamped with the frame the button was drawn in (Plan NC §2).
///
/// Item ids repeat across screens (`back`, `close`, `lc.approval.approve`), so an id alone cannot
/// say which screen the wearer was looking at when they pressed.
struct LensPressToken: Equatable, Sendable {
    /// `HUDScreen.pressRevision` of the screen the button belongs to.
    let revision: UInt64
    let itemID: String
}

/// Which stamped presses belong to the screen that is held now (Plan NC §2). Pure: the display
/// service tells it what was enqueued and what reached the lens.
///
/// A press is current when the button it came from was drawn for the held screen. Two things make
/// that more than an equality check, because the render queue does not send a screen that is already
/// on the lens:
/// - the same screen enqueued several times running is one screen (`runStart`);
/// - a screen skipped as already on the lens leaves the earlier frame's buttons there, and those
///   buttons now stand for it (`onLens`, `standsFor`).
struct LensPressLedger: Equatable {
    private var heldRevision: UInt64 = 0
    private var heldKey: String?
    /// The first revision of the unbroken run in which the held screen has been enqueued.
    private var runStart: UInt64 = 0
    /// The stamp on the buttons last drawn, and the enqueued revision they stand for now.
    private var onLens: UInt64 = 0
    private var standsFor: UInt64 = 0
    /// False once anything else has been enqueued since the held screen.
    private var runUnbroken = false

    mutating func enqueuedScreen(key: String, revision: UInt64) {
        if !runUnbroken || key != heldKey { runStart = revision }
        heldKey = key
        heldRevision = revision
        runUnbroken = true
    }

    /// A line, a caption, a clear or a clip was enqueued.
    mutating func enqueuedOther() { runUnbroken = false }

    /// A screen was sent, so its own buttons are on the lens.
    mutating func drew(revision: UInt64) {
        onLens = revision
        standsFor = revision
    }

    /// A screen was not sent because the same one is already on the lens.
    mutating func skippedAsDrawn(revision: UInt64) { standsFor = revision }

    /// Whether a press stamped `revision` was made on the screen held now, whose key is `key`.
    func accepts(revision: UInt64, heldKey key: String) -> Bool {
        guard key == heldKey else { return false }
        let resolved = revision == onLens ? standsFor : revision
        return resolved >= runStart && resolved <= heldRevision
    }
}
