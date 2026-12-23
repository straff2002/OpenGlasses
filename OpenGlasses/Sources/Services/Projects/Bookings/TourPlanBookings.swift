import Foundation

/// Keeping, changing and removing a tour's bookings (Plan OK P1). Pure edits on `TourPlan`, so the
/// screens only choose what to keep.
extension TourPlan {

    /// Keeps `bookings`, leaving out any that is the same trip as one already kept or one earlier in
    /// the list (a pass and the email for the same flight), unless it says it is for someone else.
    /// Returns how many were kept.
    @discardableResult
    mutating func addBookings(_ bookings: [TourBooking]) -> Int {
        var added = 0
        for booking in bookings where !self.bookings.contains(where: { $0.id == booking.id || $0.standsFor(booking) }) {
            self.bookings.append(booking)
            added += 1
        }
        return added
    }

    /// Puts `booking` in place of the one with its id. Nothing happens when there is none.
    mutating func replaceBooking(_ booking: TourBooking) {
        guard let index = bookings.firstIndex(where: { $0.id == booking.id }) else { return }
        bookings[index] = booking
    }

    mutating func removeBooking(id: String) {
        bookings.removeAll { $0.id == id }
    }

    /// Bookings that pointed at `documentId` stay, without the document: the booking was read, and
    /// the document is gone.
    mutating func forgetDocument(_ documentId: String) {
        for index in bookings.indices where bookings[index].documentId == documentId {
            bookings[index].documentId = nil
        }
    }

    /// Notes the calendar event a booking was added as, or that it has none.
    mutating func setCalendarEvent(_ eventId: String?, forBooking id: String) {
        guard let index = bookings.firstIndex(where: { $0.id == id }) else { return }
        bookings[index].calendarEventId = eventId
    }

    /// The bookings that already stand for one in `found`, by the same trip, so a review can say
    /// "already kept" rather than offer it twice.
    func keeps(_ found: TourBooking) -> Bool {
        bookings.contains { $0.standsFor(found) }
    }
}
