import Foundation

/// People looked up in Contacts, with the access rule the messaging tools have: without access
/// nobody is found, and `canLookUp` says that was why.
///
/// Someone with neither a number nor an address is not found, and nothing says when the wearer
/// last wrote to anyone. Nothing in the app reads the wearer's own card for relationships, and this
/// adds no such read, so "my mum" is looked up as a name.
struct ContactsShortcutPersonDirectory: ShortcutPersonDirectory {
    var isAllowed: () -> Bool = { ContactLookupHelper.canReadContacts }
    var cardsNamed: (String) -> [ContactLookupHelper.ContactCard] = { ContactLookupHelper.cards(name: $0) }
    var cardsOwning: (String) -> [ContactLookupHelper.ContactCard] = { ContactLookupHelper.cards(withHandle: $0) }

    var canLookUp: Bool { isAllowed() }

    /// One person per contact card, in the order found, numbers before addresses. Whether two cards
    /// are one person is `ShortcutPersonResolver`'s to say.
    func people(matching spokenName: String) -> [ShortcutPerson] {
        cardsNamed(spokenName).map(person).filter { !$0.handles.isEmpty }
    }

    func person(forRelationship relationship: String) -> ShortcutPerson? { nil }

    /// Nil when nobody has it, or when two different people do.
    func person(withHandle handle: String) -> ShortcutPerson? {
        let owners = ShortcutPersonResolver.merged(cardsOwning(handle).map(person))
        return owners.count == 1 ? owners[0] : nil
    }

    private func person(from card: ContactLookupHelper.ContactCard) -> ShortcutPerson {
        ShortcutPerson(fullName: card.name, handles: card.phoneNumbers + card.emailAddresses,
                       lastContact: nil, contactID: card.id)
    }
}
