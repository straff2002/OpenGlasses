import Foundation

/// How a tour's bookings take in an update (Plan OK P5, with Plan OG P2's rules). Pure.
///
/// Changed only by them, take theirs. Changed only here, keep mine. Changed by both, keep mine and say
/// what theirs is: two copies of one flight with two times would be reminded of twice. Removed by them
/// and not changed here, remove it. Removed here, leave it removed.
///
/// **Always the receiver's own:** bookings they added, and a booking's seat, gate, boarding group and
/// calendar event, which no file carries. A file that has no reference for a booking takes none away.
struct TourBookingMerge: Equatable {
    var bookings: [TourBooking] = []
    var changes: [TourUpdate.Change] = []
    /// Changed bookings that are in this phone's calendar, so their events change too.
    var changedEvents: [TourBooking] = []
    /// Removed bookings whose events go with them.
    var removedEvents: [TourBooking] = []

    struct Versions {
        /// The version both copies started from, when it is known.
        var base: TourVersion?
        /// Every version this phone remembers, oldest first.
        var known: [TourVersion]
        /// Whether something missing from the file was taken out by them.
        var mayRemove: Bool
        var replacing: Bool
        /// Bookings this phone left out of what it last sent.
        var leftOut: Set<String>
    }

    /// `document` gives this phone's document for one of the file's.
    init(theirs: [TourBooking], mine: [TourBooking], versions: Versions, document: (String) -> String?) {
        let base = versions.base, latest = versions.known.last
        let replacing = versions.replacing
        let theirIds = Set(theirs.map(\.id))
        /// Bookings here by the id the file has for them. One typed in here that is the same trip is
        /// theirs from now on, rather than a second one beside it.
        var held: [String: TourBooking] = [:]
        var taken: Set<String> = []
        for booking in theirs {
            let same = mine.first { $0.id == booking.id }
                ?? mine.first { !theirIds.contains($0.id) && !taken.contains($0.id) && $0.isSameBooking(as: booking) }
            guard let same else { continue }
            taken.insert(same.id)
            held[booking.id] = same
        }
        var merged: [String: TourBooking] = [:]
        var added: [TourBooking] = []

        for booking in theirs {
            guard let current = held[booking.id] else {
                // It was here and isn't now: this phone removed it, so it stays removed.
                if !replacing, base?.booking(booking.id) != nil || latest?.booking(booking.id) != nil { continue }
                var new = booking
                new.documentId = booking.documentId.flatMap(document)
                added.append(new)
                changes.append(.init(kind: .newBooking, name: BookingWording.named(new), detail: BookingWording.time(new.startsAt)))
                continue
            }
            let before = base?.booking(booking.id)
            let ours = TourFile.Booking(current).fingerprint, other = TourFile.Booking(booking).fingerprint
            var result = current
            result.id = booking.id
            if result.documentId == nil { result.documentId = booking.documentId.flatMap(document) }
            var changed = false
            if ours != other, replacing || before?.fingerprint != other {
                // One typed in here for the same trip had no version in common: theirs is the fuller one
                // unless the times disagree, which is for the person to settle.
                let joining = current.id != booking.id && current.agreesOnTimes(with: booking)
                if replacing || joining || before?.fingerprint == ours {
                    result = result.taking(booking)
                    changed = true
                    changes.append(.init(kind: .changedBooking, name: BookingWording.named(result),
                                         detail: BookingWording.change(from: current, to: booking)))
                    if result.calendarEventId != nil { changedEvents.append(result) }
                } else {
                    let said = BookingWording.change(from: current, to: booking)
                    changes.append(.init(kind: .bothBookings, name: BookingWording.named(current),
                                         detail: String(localized: "The update says: \(said)", comment: "A booking changed on both phones. The value is what the other person's copy says, as a sentence.")))
                }
            }
            if let theirReference = booking.reference, theirReference != current.reference,
               replacing || before?.reference != TourVersion.Booking.digest(reference: theirReference, of: booking.id) {
                let mineUntouched = current.reference == nil
                    || before?.reference == current.reference.map { TourVersion.Booking.digest(reference: $0, of: booking.id) }
                if replacing || mineUntouched {
                    result.reference = theirReference
                    if !changed {
                        changes.append(.init(kind: .changedBooking, name: BookingWording.named(result),
                                             detail: String(localized: "Its booking reference is \(theirReference).")))
                    }
                } else {
                    changes.append(.init(kind: .bothBookings, name: BookingWording.named(current),
                                         detail: String(localized: "In the update, its booking reference is \(theirReference).")))
                }
            }
            merged[current.id] = result
        }

        let everShared = Set(versions.known.flatMap { $0.bookings ?? [] }.map(\.id))
        for booking in mine {
            if let result = merged[booking.id] { bookings.append(result); continue }
            let unchanged = base?.booking(booking.id).map { $0.fingerprint == TourFile.Booking(booking).fingerprint } ?? false
            let removedByThem = versions.mayRemove && unchanged
            guard removedByThem || (replacing && everShared.contains(booking.id) && !versions.leftOut.contains(booking.id)) else {
                bookings.append(booking)
                continue
            }
            let inCalendar = booking.calendarEventId != nil
            if inCalendar { removedEvents.append(booking) }
            changes.append(.init(kind: .removedBooking, name: BookingWording.named(booking),
                                 detail: inCalendar ? String(localized: "Its event in your calendar is removed too.") : nil))
        }
        bookings += added
    }
}

extension TourBooking {
    /// Whether `other` is this booking: the same trip, for the same person. One with no label is the
    /// wearer's own, or everyone's, so Mum's seat on the wearer's flight is a booking of its own.
    func isSameBooking(as other: TourBooking) -> Bool {
        details.sameTrip(as: other.details) && isForSamePerson(as: other)
    }

    func isForSamePerson(as other: TourBooking) -> Bool { travellerKey == other.travellerKey }

    /// Whether this booking, kept, already stands for `found`. A booking just read never says who it is
    /// for, so it is this one whoever this one is for. The exception is another seat on a flight kept
    /// for somebody named: that is the next person's boarding pass.
    func standsFor(_ found: TourBooking) -> Bool {
        guard details.sameTrip(as: found.details) else { return false }
        if found.travellerKey != nil { return isForSamePerson(as: found) }
        guard travellerKey != nil, let seat = flight?.seat, let theirs = found.flight?.seat else { return true }
        return seat == theirs
    }

    /// Whether the two say the same times, as far as this one says them.
    func agreesOnTimes(with other: TourBooking) -> Bool {
        let mine = TourFile.Booking(self), theirs = TourFile.Booking(other)
        return mine.starts == theirs.starts && (mine.ends == nil || mine.ends == theirs.ends)
    }

    /// The label, compared without case or accents.
    var travellerKey: String? {
        traveller.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    }

    /// What `theirs` says, with this phone's own details kept: the seat, gate and boarding group while
    /// it is still the same flight, and the reference, document and calendar event always.
    func taking(_ theirs: TourBooking) -> TourBooking {
        var copy = self
        copy.traveller = theirs.traveller
        copy.details = theirs.details
        if var flight = theirs.flight, let own = self.flight, details.sameTrip(as: theirs.details) {
            flight.seat = own.seat
            flight.gate = own.gate
            flight.boardingGroup = own.boardingGroup
            copy.details = .flight(flight)
        }
        return copy
    }
}
