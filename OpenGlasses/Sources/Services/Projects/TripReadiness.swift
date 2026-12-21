import Foundation

/// The on-device model's state, as the checklist's row reads it (decision 4).
enum TripOnDeviceModelState: Equatable, Sendable {
    /// The wearer has no on-device model chosen: the row does not apply.
    case notUsed
    /// The chosen model is on the phone.
    case downloaded
    /// The chosen model is not on the phone yet; the row offers it with its size, on Wi-Fi.
    case notDownloaded(sizeBytes: Int64)
}

/// One row of "Get ready for no signal" (Plan OL P4), decided headlessly in P0.
struct TripReadinessRow: Equatable, Sendable {

    enum Kind: String, CaseIterable, Sendable {
        case languages
        case onDeviceModel
        case rates
        case forecasts
        case places
        case documents
    }

    enum State: String, Equatable, Sendable {
        case ready
        case needsAction
        /// Nothing on this trip needs it (no language named, no stop in the forecast horizon, no
        /// on-device model chosen). Never counts against `TripReadiness.isReady`.
        case notApplicable
    }

    /// What the row is short of, or for documents what there is. Ids and codes, never wording: the
    /// screen words them (P4), and the tests compare values.
    enum Detail: Equatable, Sendable {
        case nothing
        /// Recogniser locales the tour or its stops name that are not prepared, in the tour's order.
        case languagesNotPrepared([String])
        /// The chosen on-device model's download size.
        case modelToDownload(sizeBytes: Int64)
        /// Trip currencies with no kept rate, or one older than `TripReadiness.rateFreshDays`, sorted.
        case currenciesWithoutFreshRate([String])
        /// Ids of dated stops with a place, inside the forecast horizon, with no kept forecast, in
        /// date order.
        case stopsWithoutForecast([String])
        /// Ids of stops with no place, in the tour's order, and whether a known stay lacks coordinates.
        case placesMissing(stopIds: [String], stayLacksCoordinates: Bool)
        /// How many documents the tour's project holds.
        case documentCount(Int)
    }

    let kind: Kind
    let state: State
    let detail: Detail
}

/// The Maps line under the checklist: the trip's cities to suggest downloading in Apple Maps.
///
/// It has no state on purpose. iOS gives an app no way to start an offline-map download or to see
/// whether one happened, so the line can never be "ready", never counts towards `isReady` and never
/// changes the offer. It is a suggestion that stays while the window is open.
struct TripMapsLine: Equatable, Sendable {
    /// Up to `TripReadiness.mapsCitiesShown` cities, in date order, each named once.
    let cities: [String]
    /// The cities beyond those, for "and 2 more".
    let moreCount: Int
}

/// "Get ready for no signal", pure (Plan OL P0): plain inputs in, the checklist's rows out. The
/// stores that will supply the inputs come in P1–P4 (kept rates, trip places, kept forecasts, the
/// screen); until then every input is a value, so every row is a unit test.
struct TripReadiness: Equatable, Sendable {

    /// A kept rate counts as fresh for this many calendar days (the plan's checklist: "a kept rate
    /// from the last three days").
    static let rateFreshDays = 3

    /// How far ahead a stop's forecast can be fetched: today and the next six days, the span
    /// `get_weather` already answers by name. A stop beyond it is not yet due, so it is not missing.
    static let forecastHorizonDays = 6

    /// Cities the Maps line names before "and N more".
    static let mapsCitiesShown = 3

    /// The rows, one per `TripReadinessRow.Kind`, in that order.
    let rows: [TripReadinessRow]
    /// Nil when no city is known (the caller passes the tour's name when no stop has a city).
    let mapsLine: TripMapsLine?

    /// Ready when every row that applies is ready. The Maps line never counts.
    var isReady: Bool { rows.allSatisfy { $0.state != .needsAction } }

    func row(_ kind: TripReadinessRow.Kind) -> TripReadinessRow? {
        rows.first { $0.kind == kind }
    }

    /// Builds the checklist.
    ///
    /// - Parameters:
    ///   - plan: the tour. Its languages are `TourPlan.spokenLanguage` and each stop's
    ///     `spokenLanguage`.
    ///   - preparedLanguages: recogniser locales whose recogniser and translation pair are on the
    ///     phone (Plan OH's prepare flows). Compared without case, "_" read as "-".
    ///   - onDeviceModel: the chosen on-device model's state.
    ///   - keptRates: each trip currency (ISO code, the wearer's own left out by the caller) with
    ///     the time its kept rate was fetched, nil for none kept.
    ///   - keptForecasts: stop id to the time its kept forecast was fetched. Only presence is judged
    ///     here; P3's six-hour refresh keeps them current, and P4 can say the time.
    ///   - stayHasCoordinates: whether the stay (Plan OK's booking) has coordinates; nil when no
    ///     stay is known, which is not a gap.
    ///   - documentCount: the documents in the tour's project (Plan NV); they are on the phone.
    ///   - cityNames: the stops' cities in date order, for the Maps line; duplicates allowed.
    static func make(plan: TourPlan, preparedLanguages: Set<String>,
                     onDeviceModel: TripOnDeviceModelState, keptRates: [String: Date?],
                     keptForecasts: [String: Date], stayHasCoordinates: Bool?, documentCount: Int,
                     cityNames: [String], now: Date, calendar: Calendar) -> TripReadiness {
        let rows = [
            languagesRow(plan: plan, prepared: preparedLanguages),
            modelRow(onDeviceModel),
            ratesRow(keptRates, now: now, calendar: calendar),
            forecastsRow(plan: plan, kept: keptForecasts, now: now, calendar: calendar),
            placesRow(plan: plan, stayHasCoordinates: stayHasCoordinates),
            documentsRow(count: documentCount),
        ]
        return TripReadiness(rows: rows, mapsLine: mapsLine(cityNames))
    }

    // MARK: - Rows

    /// The tour's languages in order: the tour's own first, then each stop's, each once.
    static func languages(of plan: TourPlan) -> [String] {
        var seen = Set<String>()
        let named = [plan.spokenLanguage] + plan.stops.map(\.spokenLanguage)
        return named.compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert(normalizedLanguage($0)).inserted }
    }

    static func languagesRow(plan: TourPlan, prepared: Set<String>) -> TripReadinessRow {
        let wanted = languages(of: plan)
        guard !wanted.isEmpty else { return plainRow(.languages, .notApplicable) }
        let have = Set(prepared.map(normalizedLanguage))
        let missing = wanted.filter { !have.contains(normalizedLanguage($0)) }
        return missing.isEmpty
            ? plainRow(.languages, .ready)
            : TripReadinessRow(kind: .languages, state: .needsAction, detail: .languagesNotPrepared(missing))
    }

    static func modelRow(_ state: TripOnDeviceModelState) -> TripReadinessRow {
        switch state {
        case .notUsed:
            return plainRow(.onDeviceModel, .notApplicable)
        case .downloaded:
            return plainRow(.onDeviceModel, .ready)
        case .notDownloaded(let size):
            return TripReadinessRow(kind: .onDeviceModel, state: .needsAction,
                                    detail: .modelToDownload(sizeBytes: size))
        }
    }

    static func ratesRow(_ kept: [String: Date?], now: Date, calendar: Calendar) -> TripReadinessRow {
        guard !kept.isEmpty else { return plainRow(.rates, .notApplicable) }
        let cutoff = calendar.date(byAdding: .day, value: -rateFreshDays, to: now) ?? now
        let stale = kept.filter { _, fetched in
            guard let fetched else { return true }
            return fetched < cutoff
        }.keys.sorted()
        return stale.isEmpty
            ? plainRow(.rates, .ready)
            : TripReadinessRow(kind: .rates, state: .needsAction, detail: .currenciesWithoutFreshRate(stale))
    }

    /// The dated stops with a place whose day is today or within the horizon, in date order.
    static func stopsDueAForecast(plan: TourPlan, now: Date, calendar: Calendar) -> [TourStop] {
        let today = calendar.startOfDay(for: now)
        guard let horizonEnd = calendar.date(byAdding: .day, value: forecastHorizonDays, to: today) else { return [] }
        return plan.stops
            .filter { stop in
                guard stop.place != nil, let date = stop.date else { return false }
                let day = calendar.startOfDay(for: date)
                return day >= today && day <= horizonEnd
            }
            .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    static func forecastsRow(plan: TourPlan, kept: [String: Date], now: Date,
                             calendar: Calendar) -> TripReadinessRow {
        let due = stopsDueAForecast(plan: plan, now: now, calendar: calendar)
        guard !due.isEmpty else { return plainRow(.forecasts, .notApplicable) }
        let missing = due.map(\.id).filter { kept[$0] == nil }
        return missing.isEmpty
            ? plainRow(.forecasts, .ready)
            : TripReadinessRow(kind: .forecasts, state: .needsAction, detail: .stopsWithoutForecast(missing))
    }

    static func placesRow(plan: TourPlan, stayHasCoordinates: Bool?) -> TripReadinessRow {
        guard !plan.stops.isEmpty || stayHasCoordinates != nil else { return plainRow(.places, .notApplicable) }
        let missing = plan.stops.filter { $0.place == nil }.map(\.id)
        let stayLacks = stayHasCoordinates == false
        return missing.isEmpty && !stayLacks
            ? plainRow(.places, .ready)
            : TripReadinessRow(kind: .places, state: .needsAction,
                               detail: .placesMissing(stopIds: missing, stayLacksCoordinates: stayLacks))
    }

    /// Documents are on the phone already (Plan NV), so the row is ready whenever there are any; a
    /// tour with none has nothing to show here.
    static func documentsRow(count: Int) -> TripReadinessRow {
        count > 0
            ? TripReadinessRow(kind: .documents, state: .ready, detail: .documentCount(count))
            : plainRow(.documents, .notApplicable)
    }

    // MARK: - The Maps line

    /// Each city once (without case or surrounding spaces), the first `mapsCitiesShown` in the order
    /// given, and a count of the rest. Nil when no city is named.
    static func mapsLine(_ cityNames: [String]) -> TripMapsLine? {
        var seen = Set<String>()
        let cities = cityNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        guard !cities.isEmpty else { return nil }
        return TripMapsLine(cities: Array(cities.prefix(mapsCitiesShown)),
                            moreCount: max(0, cities.count - mapsCitiesShown))
    }

    // MARK: - Helpers

    private static func plainRow(_ kind: TripReadinessRow.Kind, _ state: TripReadinessRow.State) -> TripReadinessRow {
        TripReadinessRow(kind: kind, state: state, detail: .nothing)
    }

    /// "vi_VN", "VI-vn" and "vi-VN" are one locale.
    private static func normalizedLanguage(_ identifier: String) -> String {
        identifier.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "-").lowercased()
    }
}
