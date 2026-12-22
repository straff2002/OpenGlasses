import Foundation
import UniformTypeIdentifiers

/// What a file someone adds to a tour holds in bookings (Plan OK P1), and the text to keep as the
/// tour's document beside them. Pure apart from the airport table: nothing is fetched or sent, and
/// nothing is kept until the review's button.
///
/// The readers go deterministic first (§ Where bookings come from): a Wallet pass's typed fields,
/// then an email's or a page's reservation markup, then the plain text of a confirmation. An email
/// or a page whose markup holds nothing is read as text too.
enum BookingIntake {

    enum Kind: Equatable {
        case walletPass
        case email
        case html
        case text
    }

    /// The largest file read at all: the email reader's own limit, above a pass's.
    static let maximumFileBytes = BookingMarkupReader.Limit.bytes * 2

    /// The file types the tour's "Add from a Wallet pass or email" picker offers.
    static var pickerTypes: [UTType] {
        var types: [UTType] = [.emailMessage, .html, .plainText, .text]
        if let pass = UTType("com.apple.pkpass") { types.insert(pass, at: 0) }
        if let mail = UTType("com.apple.mail.email") { types.append(mail) }
        if let eml = UTType(filenameExtension: "eml"), !types.contains(eml) { types.append(eml) }
        return types
    }

    static func kind(ofFileNamed name: String) -> Kind {
        switch (name as NSString).pathExtension.lowercased() {
        case "pkpass": return .walletPass
        case "eml": return .email
        case "html", "htm": return .html
        default: return .text
        }
    }

    /// Whether a file the system opened in the app is one this takes (a pass or an email). Plain
    /// text and pages are added from the tour's own screen only, where the tour is known.
    static func isBookingFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return [.walletPass, .email].contains(kind(ofFileNamed: url.lastPathComponent))
    }

    /// The text kept as the tour's document, with its name. A pass has none: its fields are the
    /// booking.
    struct Document: Equatable {
        var name: String
        var text: String
    }

    struct Found: Equatable {
        var kind: Kind
        var reading: BookingReading
        var document: Document?

        /// The document as one no booking was read from (Plan OK P4); nil when one was, and for a pass.
        var unread: BookingModelReader.Document? {
            guard reading.bookings.isEmpty, let document else { return nil }
            return BookingModelReader.Document(id: document.name, name: document.name, text: document.text,
                                               documentId: nil, incomplete: reading.incomplete)
        }
    }

    enum Refusal: Error, Equatable {
        case tooLarge
        /// Not a pass, an email, a page or text this can read.
        case unreadable
    }

    static func read(data: Data, fileName: String, airports: AirportTable = .bundled,
                     newId: () -> String = { UUID().uuidString }) -> Result<Found, Refusal> {
        guard data.count <= maximumFileBytes else { return .failure(.tooLarge) }
        let kind = kind(ofFileNamed: fileName)
        let baseName = TourText.oneLine((fileName as NSString).deletingPathExtension, limit: BookingFields.Limit.name)
        switch kind {
        case .walletPass:
            guard data.count <= WalletPassReader.Limit.passBytes, ZipArchiveReader(data: data) != nil else {
                return .failure(.unreadable)
            }
            return .success(Found(kind: kind, reading: WalletPassReader.read(pkpass: data, airports: airports, newId: newId),
                                  document: nil))
        case .email:
            guard data.count <= BookingMarkupReader.Limit.bytes else { return .failure(.tooLarge) }
            let text = emailText(data)
            guard let text else { return .failure(.unreadable) }
            let name = MIMEMessage.subject(of: data).map { TourText.oneLine($0, limit: BookingFields.Limit.name) } ?? baseName
            var reading = BookingMarkupReader.read(email: data, airports: airports, newId: newId)
            if reading.bookings.isEmpty { reading = merged(reading, BookingTextReader.read(text: text, airports: airports, newId: newId)) }
            return .success(Found(kind: kind, reading: reading, document: Document(name: name.isEmpty ? baseName : name, text: text)))
        case .html:
            guard data.count <= BookingMarkupReader.Limit.bytes,
                  let html = MIMEMessage.string(data, charset: nil) else { return .failure(.unreadable) }
            let text = AddOnDocsText.plainText(fromHTML: html)
            var reading = BookingMarkupReader.read(html: html, airports: airports, newId: newId)
            if reading.bookings.isEmpty { reading = merged(reading, BookingTextReader.read(text: text, airports: airports, newId: newId)) }
            return .success(Found(kind: kind, reading: reading, document: text.isEmpty ? nil : Document(name: baseName, text: text)))
        case .text:
            guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return .failure(.unreadable) }
            return .success(Found(kind: kind, reading: BookingTextReader.read(text: text, airports: airports, newId: newId),
                                  document: Document(name: baseName, text: text)))
        }
    }

    /// The bookings in a document already in the tour, read from its text.
    static func read(documentText text: String, documentId: String, airports: AirportTable = .bundled,
                     newId: () -> String = { UUID().uuidString }) -> BookingReading {
        // A pasted email source carries its markup in the text.
        let markup = text.contains("application/ld+json")
            ? BookingMarkupReader.read(html: text, documentId: documentId, airports: airports, newId: newId) : BookingReading()
        if !markup.bookings.isEmpty { return markup }
        return merged(markup, BookingTextReader.read(text: text, documentId: documentId, airports: airports, newId: newId))
    }

    /// An email's words for its document: its plain-text parts, else its HTML as text.
    static func emailText(_ data: Data) -> String? {
        let plain = MIMEMessage.plainParts(of: data).joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !plain.isEmpty { return plain }
        let html = MIMEMessage.htmlParts(of: data).joined(separator: "\n")
        let text = AddOnDocsText.plainText(fromHTML: html)
        return text.isEmpty ? nil : text
    }

    /// `first`'s bookings and `second`'s, the incomplete counts added.
    private static func merged(_ first: BookingReading, _ second: BookingReading) -> BookingReading {
        BookingReading(bookings: first.bookings + second.bookings, incomplete: first.incomplete + second.incomplete)
    }

    /// The bookings to keep from a review: those ticked, pointed at the document they were kept
    /// with, and not already on the tour.
    static func keeping(_ found: [TourBooking], chosen: Set<String>, documentId: String?, on plan: TourPlan) -> [TourBooking] {
        found.filter { chosen.contains($0.id) && !plan.keeps($0) }.map { booking in
            var kept = booking
            if kept.documentId == nil { kept.documentId = documentId }
            return kept
        }
    }
}
