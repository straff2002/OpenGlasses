import Foundation

/// People looked up through the contact lookup the messaging tools already use, with its access
/// rule: without access to Contacts nobody is found.
///
/// It knows only what that lookup gives. Someone with neither a number nor an address is not found,
/// and nothing says when the wearer last wrote to anyone. Nothing in the app reads the wearer's own
/// card for relationships, and this adds no such read, so "my mum" is looked up as a name.
struct ContactsShortcutPersonDirectory: ShortcutPersonDirectory {
    var phones: (String) -> [ContactLookupHelper.ResolvedContact] = { ContactLookupHelper.resolve(name: $0) }
    var emails: (String) -> [ContactLookupHelper.ResolvedEmail] = { ContactLookupHelper.resolveEmails(name: $0) }

    /// One person per display name, in the order found, numbers before addresses.
    func people(matching spokenName: String) -> [ShortcutPerson] {
        let found = phones(spokenName).map { (name: $0.name, handle: $0.phoneNumber) }
            + emails(spokenName).map { (name: $0.name, handle: $0.address) }
        var names: [String] = []
        var handles: [String: [String]] = [:]
        for (name, handle) in found {
            if handles[name] == nil { names.append(name) }
            if handles[name]?.contains(handle) != true { handles[name, default: []].append(handle) }
        }
        return names.map { ShortcutPerson(fullName: $0, handles: handles[$0] ?? [], lastContact: nil) }
    }

    func person(forRelationship relationship: String) -> ShortcutPerson? { nil }
}
