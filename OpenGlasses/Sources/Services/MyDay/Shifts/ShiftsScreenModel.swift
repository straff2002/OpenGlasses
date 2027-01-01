import Combine
import Foundation

/// One day on the Shifts screen.
struct ShiftDayRow: Identifiable, Equatable {
    let date: ShiftDate
    let title: String
    let detail: String
    let isChanged: Bool
    var id: ShiftDate { date }

    static let days = 14

    static func rows(_ plan: ShiftPlan, words: ShiftWords) -> [ShiftDayRow] {
        let today = ShiftDate(words.now, in: words.calendar.timeZone)
        return (0..<days).map(today.adding).map { date in
            let detail: String
            switch plan.day(on: date) {
            case .shift(let times)?: detail = words.shift(times)
            case .off?: detail = String(localized: "Off", comment: "Shifts: a day without work.")
            case nil: detail = String(localized: "Not started", comment: "Shifts: a day before the pattern's first one.")
            }
            return ShiftDayRow(date: date, title: words.row(date), detail: detail, isChanged: plan.isChanged(date))
        }
    }
}

/// What one day is set to in its editor.
enum ShiftDayChoice: Hashable {
    case off
    /// One of `ShiftPattern.shifts`, by its place.
    case pattern(Int)
    case other

    init(_ day: ShiftDay, in plan: ShiftPlan?) {
        guard let times = day.times else { self = .off; return }
        self = plan?.pattern.shifts.firstIndex(of: times).map(ShiftDayChoice.pattern) ?? .other
    }

    func day(in plan: ShiftPlan?, start: Int, end: Int) -> ShiftDay {
        switch self {
        case .off: return .off
        case .pattern(let index):
            let shifts = plan?.pattern.shifts ?? []
            return shifts.indices.contains(index) ? .shift(shifts[index]) : .off
        case .other: return .shift(ShiftTimes(startMinute: start, endMinute: end))
        }
    }
}

/// The Shifts screen, kept in step with what is said while it is open.
@MainActor
final class ShiftsScreenModel: ObservableObject {
    @Published private(set) var plan: ShiftPlan?
    @Published private(set) var isDamaged = false

    private let store: ShiftStore
    private let now: () -> Date
    private let calendar: () -> Calendar
    private var changes: AnyCancellable?

    init(store: ShiftStore, now: @escaping () -> Date = Date.init,
         calendar: @escaping () -> Calendar = { .autoupdatingCurrent }) {
        self.store = store
        self.now = now
        self.calendar = calendar
        reload()
        changes = NotificationCenter.default.publisher(for: ShiftStore.didChange, object: store)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
    }

    var words: ShiftWords { ShiftWords(now: now(), calendar: calendar()) }
    var rows: [ShiftDayRow] { plan.map { ShiftDayRow.rows($0, words: words) } ?? [] }

    func reload() {
        if case .plan(let kept) = store.reading { plan = kept } else { plan = nil }
        isDamaged = store.isDamaged
    }

    func set(_ date: ShiftDate, to day: ShiftDay) -> Bool { save { $0.change(date, to: day) } }
    func restore(_ date: ShiftDate) -> Bool { save { $0.restore(date) } }
    func setLead(_ minutes: Int) { save { $0.briefingLeadMinutes = minutes } }
    func setQuietHoursFollow(_ follows: Bool) { save { $0.quietHoursFollowShifts = follows } }

    func removeAll() {
        store.deleteAll()
        reload()
    }

    /// Changes what is kept now, which a voice command may have changed since the screen was drawn.
    @discardableResult
    private func save(_ change: (inout ShiftPlan) -> Void) -> Bool {
        defer { reload() }
        guard case .plan(var kept) = store.reading else { return false }
        change(&kept)
        return store.save(kept, now: now(), zone: calendar().timeZone)
    }

    // MARK: The briefing's lead

    /// The choices, with a length set some other way kept among them.
    static func leads(including current: Int) -> [Int] {
        Set([30, 45, 60, 90, 120, 180, current]).sorted()
    }

    /// "1 hr, 30 min", in the phone's language.
    static func length(_ minutes: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .short
        return formatter.string(from: Double(minutes) * 60) ?? "\(minutes)"
    }
}
