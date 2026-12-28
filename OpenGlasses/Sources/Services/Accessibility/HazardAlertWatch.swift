import Foundation

/// Knows when walking guidance has stopped being able to warn, so the wearer is told.
///
/// The hazard loop is silent when it sees nothing worth saying. It was equally silent when the
/// model stopped answering, answered too late, or the camera delivered nothing, and a wearer who
/// cannot see has no way to tell those silences apart. This counts the time since the loop last
/// had a usable answer and says when to speak up, when to repeat it, and when alerts are back.
///
/// Pure and deterministic: the caller passes monotonic seconds. Time while the app is talking is
/// not counted, because the loop does not look then; nor is time while the camera is starting.
struct HazardAlertWatch: Equatable, Sendable {

    /// Why the loop cannot warn right now.
    enum Reason: String, Equatable, Sendable {
        /// The model failed, answered with nothing usable, or answered about a frame gone stale.
        case noAnswer
        /// No usable picture: no camera frames, too dark, or the model said the view is unclear.
        case noView
        /// The camera could not be started at all.
        case cameraFailed
    }

    enum Notice: Equatable, Sendable {
        case stopped(Reason)
        case resumed
    }

    /// Unwatched seconds before the wearer is told. Two of the loop's slowest good answers.
    static let noticeAfter: TimeInterval = 10
    /// How often it is said again while alerts stay stopped.
    static let repeatAfter: TimeInterval = 60
    /// Good answers in a row before alerts are called back, so one lucky answer in a bad patch
    /// is not announced as a recovery.
    static let answersToResume = 2
    /// The most one gap between two ticks can count for: a suspended app is not a long outage.
    static let longestTick: TimeInterval = 5

    /// The wearer has been told alerts stopped, and not yet that they are back.
    private(set) var isDown = false
    private var reason: Reason = .noAnswer
    private var unwatched: TimeInterval = 0
    private var dueAt: TimeInterval = Self.noticeAfter
    private var lastTick: TimeInterval?
    private var goodAnswers = 0

    init() {}

    /// Time moved on. `counting` is false while the app is speaking or the camera is starting.
    mutating func advance(to now: TimeInterval, counting: Bool) {
        defer { lastTick = now }
        guard counting, let lastTick else { return }
        let step = now - lastTick
        guard step.isFinite, step > 0 else { return }
        unwatched += min(step, Self.longestTick)
    }

    /// The loop got an answer it could act on, whether or not there was anything to say.
    mutating func noteAnswer() {
        goodAnswers += 1
        if !isDown || goodAnswers >= Self.answersToResume {
            unwatched = 0
            dueAt = Self.noticeAfter
        }
    }

    /// The loop could not look, or got nothing usable back.
    mutating func noteMiss(_ reason: Reason) {
        self.reason = reason
        goodAnswers = 0
        // A camera that will not start is known at once; there is nothing to wait out.
        if reason == .cameraFailed { dueAt = min(dueAt, unwatched) }
    }

    /// What to say now, if anything. Asking does not count as saying it: see `noteSaid`.
    var due: Notice? {
        if isDown, goodAnswers >= Self.answersToResume { return .resumed }
        return unwatched >= dueAt ? .stopped(reason) : nil
    }

    /// A notice was put to the voice. One that was cut off or withheld is still owed, and is tried
    /// again after `noticeAfter`; one that played to the end waits for `repeatAfter`. "Working
    /// again" is tried once: missing it leaves the wearer more careful, not less, and the next
    /// callout shows it anyway.
    mutating func noteSaid(_ notice: Notice, completed: Bool) {
        switch notice {
        case .stopped:
            if completed { isDown = true }
            dueAt = unwatched + (completed ? Self.repeatAfter : Self.noticeAfter)
        case .resumed:
            isDown = false
        }
    }
}

extension HazardAlertWatch.Notice {
    /// The spoken line. Never suggests the way is clear: "working again" is about the alerts.
    var line: String {
        switch self {
        case .stopped(.noAnswer):
            return String(localized: "Hazard alerts have stopped. The AI isn't answering in time, so I can't warn you about what's ahead.",
                          comment: "Spoken to a blind or low-vision wearer who is walking, when the AI fails. Must be clear that silence no longer means anything.")
        case .stopped(.noView):
            return String(localized: "Hazard alerts have stopped. I can't see clearly through the camera, so I can't warn you about what's ahead.",
                          comment: "Spoken to a blind or low-vision wearer who is walking, when the camera gives no usable picture.")
        case .stopped(.cameraFailed):
            return String(localized: "The camera didn't start, so I can't warn you about what's ahead. Hazard alerts are off.",
                          comment: "Spoken to a blind or low-vision wearer who asked for walking guidance, when the camera could not be started.")
        case .resumed:
            return String(localized: "Hazard alerts are working again.",
                          comment: "Spoken after hazard alerts had stopped and came back. Must not suggest that the way ahead is clear or safe.")
        }
    }
}

/// Whether a hazard callout repeats the one the wearer just heard.
///
/// Only a callout that played to its end is remembered, so one that was cut off is said again.
/// A repeat is let through when it is more urgent than last time, when it is about something else,
/// or when long enough has passed that it may be a different step or kerb worded the same way.
struct HazardRepeatRule: Equatable, Sendable {
    /// Matches the window ambient narration uses for the same line.
    static let window: TimeInterval = 45

    private var said: (advice: AssistiveAdvice, at: TimeInterval)?

    init() {}

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.said?.advice == rhs.said?.advice && lhs.said?.at == rhs.said?.at
    }

    func isRepeat(_ advice: AssistiveAdvice, now: TimeInterval) -> Bool {
        guard let said, NavigationAssistService.isSimilar(advice.advice, said.advice.advice) else { return false }
        guard advice.urgency.rank <= said.advice.urgency.rank else { return false }
        let age = now - said.at
        return age >= 0 && age < Self.window
    }

    mutating func noteSaid(_ advice: AssistiveAdvice, now: TimeInterval) { said = (advice, now) }

    /// The view has moved on to something else that was not said, so the last callout is old news.
    mutating func forget() { said = nil }
}

private extension AssistiveAdvice.Urgency {
    var rank: Int {
        switch self {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        }
    }
}
