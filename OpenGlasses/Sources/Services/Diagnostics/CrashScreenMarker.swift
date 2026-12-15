import CrashScreenMark
import Foundation

/// The screens open now, oldest first.
///
/// A sheet or a pushed page does not always make the screen under it disappear, and a list under a
/// sheet can be the one that crashes, so this keeps every open screen and not only the top one. The
/// names are `diagnosticScreen`'s call-site file names: fixed code vocabulary, never a title.
struct OpenScreens: Equatable {

    /// Screens kept. An appearance whose disappearance never comes cannot grow this without limit.
    static let capacity = 16
    /// Screens spelled, newest first.
    static let spelled = 4
    /// Characters of each name spelled. The longest screen name today is 26.
    static let nameLength = 28

    private(set) var names: [String] = []

    mutating func record(_ file: String, appeared: Bool) {
        if appeared {
            names.append(file)
            if names.count > Self.capacity { names.removeFirst(names.count - Self.capacity) }
        } else if let index = names.lastIndex(of: file) {
            names.remove(at: index)
        }
    }

    /// The text to spell: up to four different names, newest first, joined by `/`, without
    /// `.swift`. `none` when no tracked screen is open, so the thread always says something.
    var markerText: String {
        var chosen: [String] = []
        for file in names.reversed() where chosen.count < Self.spelled {
            let name = String((file.hasSuffix(".swift") ? String(file.dropLast(6)) : file)
                .prefix(Self.nameLength))
            if !chosen.contains(name) { chosen.append(name) }
        }
        return chosen.isEmpty ? "none" : chosen.joined(separator: "/")
    }
}

/// Makes Apple's crash logs name the open screens (Plan MB P4).
///
/// A crash inside a SwiftUI `List` update has none of our frames on the crashed thread, and Apple's
/// log carries nothing from the app except code. But the log prints every thread's stack and names
/// our functions in it. So one thread calls a function per letter of the open screens' names
/// (`screen_C`, `screen_h`, `screen_a`, `screen_t`) and waits there, without using the processor.
/// When the open screens change, it returns and spells the new names.
///
/// Nothing is stored or sent by the app: the names leave the phone only inside a crash log that
/// Apple collects under the person's own TestFlight or Share with App Developers settings.
/// The thread catches up a moment after a change, so a crash in that moment can name the screens
/// from just before it. `Scripts/crash-log-screens.py` reads the names back.
final class CrashScreenMarker: @unchecked Sendable {

    static let shared = CrashScreenMarker()

    private let condition = NSCondition()
    // All guarded by `condition`.
    private var screens = OpenScreens()
    private var wanted = OpenScreens().markerText
    private var generation = 0
    private var parkedText: String?
    private var started = false

    /// A screen appeared or went away. Called on the main thread: a short lock and a signal.
    func record(_ file: String, appeared: Bool) {
        condition.lock()
        defer { condition.unlock() }
        screens.record(file, appeared: appeared)
        let text = screens.markerText
        if text != wanted {
            wanted = text
            generation += 1
            condition.broadcast()
        }
        guard !started else { return }
        started = true
        let thread = Thread { [self] in run() }
        thread.name = "Open screens, for crash logs"
        thread.qualityOfService = .utility
        // About 120 small frames at most, plus the wait.
        thread.stackSize = 256 * 1024
        thread.start()
    }

    /// Waits until the thread is parked with `text` on its stack. For tests.
    func waitUntilSpelled(_ text: String, timeout: TimeInterval) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        condition.lock()
        defer { condition.unlock() }
        while parkedText != text {
            if !condition.wait(until: deadline) { return parkedText == text }
        }
        return true
    }

    /// Puts `text` on this thread's stack, one function per character, and calls `body` there.
    static func spell(_ text: String, whileSpelled body: () -> Void) {
        withoutActuallyEscaping(body) { body in
            var body: () -> Void = body
            withUnsafeMutablePointer(to: &body) { pointer in
                text.withCString { characters in
                    crash_screens_newest_first(characters, strlen(characters), { context in
                        context?.assumingMemoryBound(to: (() -> Void).self).pointee()
                    }, pointer)
                }
            }
        }
    }

    private func run() {
        while true {
            autoreleasepool {
                condition.lock()
                let text = wanted
                let shown = generation
                condition.unlock()
                Self.spell(text) { park(text, until: shown) }
            }
        }
    }

    private func park(_ text: String, until shown: Int) {
        condition.lock()
        parkedText = text
        condition.broadcast()
        while generation == shown { condition.wait() }
        parkedText = nil
        condition.unlock()
    }
}
