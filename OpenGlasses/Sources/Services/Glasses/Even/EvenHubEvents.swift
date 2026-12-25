import Foundation

/// What the wearer did on a temple, while a page is up.
enum EvenInput: String, CaseIterable, Equatable, Sendable {
    case click, doubleClick, scrollUp, scrollDown
}

/// Messages the glasses send about the page, read into our own terms. Pure; the numbers are the
/// vendor's published event contract. Strict: a message about another container or another page is
/// nothing, and a malformed one is never taken for a click, whose number is zero.
enum EvenHubEvents {

    enum Event: Equatable, Sendable {
        case input(EvenInput)
        /// The glasses closed the page (the wearer left it, or it ended abnormally). It may not say
        /// which page; one that names another is nothing to us.
        case pageClosed(abnormally: Bool, namesPage: Bool = true)
    }

    private static let command: UInt64 = 2
    private static let field: UInt64 = 13
    private static let fromText: UInt64 = 2
    private static let fromSystem: UInt64 = 3
    private static let abnormalExit: UInt64 = 6
    private static let exit: UInt64 = 7

    static func decode(_ message: EvenMessage, page: EvenHubPage) -> Event? {
        guard message.service == EvenService.evenHub, message.resultCode == 0, message.isNotification,
              let root = EvenWire.Message(message.payload), root.number(1) == .value(command),
              root.numbers.filter({ $0 >= 3 }) == [field],
              let body = root.message(field), body.fields.count == 1 else { return nil }
        if let text = body.message(fromText) { return textEvent(text, page: page) }
        if let system = body.message(fromSystem) { return systemEvent(system, page: page) }
        return nil
    }

    private static func textEvent(_ event: EvenWire.Message, page: EvenHubPage) -> Event? {
        guard event.numbers.isSubset(of: [1, 2, 3]), event.number(1) == .value(EvenHubPage.containerID),
              let type = event.numberOrZero(3) else { return nil }
        switch event.bytes(2) {
        case .absent: break
        case .value(let name): guard name == Array(page.containerName.utf8) else { return nil }
        case .invalid: return nil
        }
        return input(type).map(Event.input)
    }

    private static func systemEvent(_ event: EvenWire.Message, page: EvenHubPage) -> Event? {
        guard event.numbers.isSubset(of: [1, 2, 4, 5, 6]), let type = event.numberOrZero(1),
              let source = event.numberOrZero(2), source <= 3 else { return nil }
        let widget = event.number(5), session = event.number(6)
        let isThisPage = widget == .value(EvenHubPage.widgetID) && session == .value(UInt64(page.session))
        // Where the page is named, it must be ours.
        guard widget == .absent || widget == .value(EvenHubPage.widgetID),
              session == .absent || session == .value(UInt64(page.session)) else { return nil }
        if type == abnormalExit || type == exit {
            return .pageClosed(abnormally: type == abnormalExit, namesPage: isThisPage)
        }
        return input(type).map(Event.input)
    }

    private static func input(_ type: UInt64) -> EvenInput? {
        switch type {
        case 0: return .click
        case 1: return .scrollUp
        case 2: return .scrollDown
        case 3: return .doubleClick
        default: return nil
        }
    }
}
