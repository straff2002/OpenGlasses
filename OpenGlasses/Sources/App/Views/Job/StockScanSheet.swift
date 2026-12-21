import SwiftUI
import VisionKit

/// Scan a carton on the Stock screen (Plan MY §5): the phone's camera reads its 2D code (Data
/// Matrix) or GS1-128 barcode, the code resolves to a line, a lot and an expiry, and the person
/// says what happened to it: Given, Wasted, Received or Count.
///
/// The phone's camera only (Decision 10). A product number not on the list starts a new line on
/// Received or Count, or, when the carton is a line already on the list that has no product number
/// yet (one imported from the clinic's list), is linked to the line the person chooses: the code
/// is kept on it, so the next scan finds it (`StockScanFlow.offersLink`). A lot not on the line
/// comes in only on Received or Count, never on Given. The same code
/// recorded again within ten seconds asks "Another one?" first. Nothing here takes or shows who a
/// dose was given to: this is the stock, not the patient's record.
@MainActor
struct StockScanSheet: View {
    @ObservedObject var store: VanStockStore
    var service: VanStockService = .shared

    @Environment(\.dismiss) private var dismiss

    /// The code being dealt with, read.
    @State private var scan: StockScan?
    /// Why the last code was not taken.
    @State private var unreadable: GS1ElementString.Failure?
    /// The line the person picked when several share the product number.
    @State private var pickedItemID: String?
    /// The line the person said a code no line carries belongs to ("Which line is this?").
    @State private var linkedItemID: String?
    @State private var choice = StockScanText.Choice.given
    @State private var wasteReason = VanStockMovement.WasteReason.other
    @State private var doses = 1
    @State private var inCartons = false
    @State private var cartons = 1
    @State private var newName = ""
    @State private var newDosesPerCarton = 10
    @State private var pendingRepeat: StockScan?
    @State private var repeatGuard = StockScanRepeatGuard()
    @State private var outcome: VanStockService.ScanOutcome?
    /// A new identity restarts the camera for the next carton.
    @State private var scannerID = UUID()

    private var today: StockDay { StockDay(Date(), calendar: .current) }

    var body: some View {
        NavigationStack {
            Form {
                if let scan {
                    scannedSections(scan)
                } else {
                    scannerSection
                }
                Section {
                    EmptyView()
                } footer: {
                    Text("This is a stock record, not the immunisation record. Nothing about a patient is kept here.")
                }
            }
            .ogFormStyle()
            .navigationTitle("Scan a carton")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Another one?", isPresented: Binding(
                get: { pendingRepeat != nil }, set: { if !$0 { pendingRepeat = nil } }),
                                titleVisibility: .visible) {
                Button("Yes, another one") {
                    if let again = pendingRepeat { take(again) }
                    pendingRepeat = nil
                }
                Button("No, the same one", role: .cancel) {
                    pendingRepeat = nil
                    scannerID = UUID()
                }
            } message: {
                Text("That carton was recorded a moment ago.")
            }
        }
    }

    // MARK: - Scanning

    @ViewBuilder
    private var scannerSection: some View {
        Section {
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                StockCartonScannerView(onCode: read)
                    .id(scannerID)
                    .frame(minHeight: 280)
                    .listRowInsets(EdgeInsets())
                    .accessibilityLabel(Text("Camera, reading the carton's code"))
            } else {
                Text("This phone can't scan a code here.")
            }
            if let unreadable {
                Label(StockScanText.unreadable(unreadable), systemImage: "exclamationmark.triangle")
                    .font(.callout)
            }
        } footer: {
            Text("Point the camera at the square code on the carton.")
        }
    }

    private func read(_ raw: String) {
        switch StockScan.read(raw, referenceYear: today.year) {
        case .failure(let failure):
            unreadable = failure
            scannerID = UUID()
        case .success(let read):
            unreadable = nil
            if repeatGuard.asksAgain(read.raw, at: Date()) {
                pendingRepeat = read
            } else {
                take(read)
            }
        }
    }

    private func take(_ read: StockScan) {
        scan = read
        pickedItemID = nil
        linkedItemID = nil
        outcome = nil
        doses = 1
        cartons = 1
        inCartons = false
        newName = ""
        let allowed = StockScanFlow.allowed(resolution(read), expiry: read.expiry, today: today)
        apply(StockScanFlow.defaultAction(allowed))
    }

    private func apply(_ action: StockScanFlow.Action?) {
        switch action {
        case .given, nil: choice = .given
        case .wasted(let reason): choice = .wasted; wasteReason = reason
        case .received: choice = .received
        case .counted: choice = .counted
        }
    }

    // MARK: - What was scanned

    /// The resolution, with a picked line standing in for "several lines" and a chosen line for
    /// a code no line carries yet.
    private func resolution(_ scan: StockScan) -> StockScanFlow.Resolution {
        let resolved = StockScanFlow.resolve(scan, in: store.log)
        switch resolved {
        case .severalLines:
            if let pickedItemID, let chosen = StockScanFlow.chosen(scan, itemID: pickedItemID, in: store.log) { return chosen }
        case .newProduct:
            if let linkedItemID, let chosen = StockScanFlow.chosen(scan, itemID: linkedItemID, in: store.log) { return chosen }
        case .known:
            break
        }
        return resolved
    }

    /// Start on the action the resolution allows first, after the line it means has changed.
    private func applyDefault(_ scan: StockScan) {
        apply(StockScanFlow.defaultAction(StockScanFlow.allowed(resolution(scan), expiry: scan.expiry, today: today)))
    }

    /// Whether the line shown is one the person chose for this code, not yet recorded on it.
    private func isLinking(_ scan: StockScan) -> Bool {
        guard linkedItemID != nil, outcome == nil else { return false }
        return StockScanFlow.resolve(scan, in: store.log) == .newProduct
    }

    @ViewBuilder
    private func scannedSections(_ scan: StockScan) -> some View {
        let resolved = resolution(scan)
        let allowed = StockScanFlow.allowed(resolved, expiry: scan.expiry, today: today)
        Section {
            switch resolved {
            case .known(let item, _, _):
                LabeledContent("Line") { Text(item.name) }
            case .newProduct:
                Text("This product isn't on the list yet.")
                    .font(.headline)
            case .severalLines(let items):
                Picker("Which line?", selection: $pickedItemID) {
                    Text("Choose").tag(String?.none)
                    ForEach(items) { item in Text(item.name).tag(String?.some(item.id)) }
                }
                .onChange(of: pickedItemID) { _, _ in applyDefault(scan) }
            }
            if isLinking(scan) {
                Text("The carton's code is kept on this line when you record it, so the next scan finds it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Add as a new line instead") {
                    linkedItemID = nil
                    applyDefault(scan)
                }
            }
            if let lot = scan.lot {
                LabeledContent("Lot") { Text(verbatim: lot) }
            }
            if let expiry = scan.expiry {
                LabeledContent("Expires") {
                    Text(verbatim: StockScanText.day(expiry))
                        .foregroundStyle(expiry < today ? .red : .primary)
                }
                if expiry < today {
                    Label("This lot has expired. It can't be recorded as given; record it as wasted.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout)
                }
            }
            if case .known(_, nil, let newLot?) = resolved {
                Text("Lot \(newLot) isn't on this line yet. It's added when it's received or counted.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let gtin = scan.gtin {
                LabeledContent("Product number") { Text(verbatim: gtin).monospacedDigit() }
            }
        } header: {
            Text("Scanned")
        }

        if StockScanFlow.offersLink(resolved, in: store.log) {
            Section {
                NavigationLink {
                    StockScanLinePicker(store: store) { id in
                        linkedItemID = id
                        applyDefault(scan)
                    }
                } label: {
                    Text("Choose a line")
                }
            } header: {
                Text("Which line is this?")
            } footer: {
                Text("A line imported from a list may not have this carton's code yet. Choose it, and the code is kept on it.")
            }
        }

        if case .newProduct = resolved {
            Section {
                TextField("Name, such as the flu vaccine", text: $newName)
                    .frame(minHeight: OGMetrics.minTouchTarget)
                Stepper(value: $newDosesPerCarton, in: 1...500) {
                    LabeledContent("Doses per carton") { Text("\(newDosesPerCarton)").monospacedDigit() }
                }
            } header: {
                StockScanFlow.offersLink(resolved, in: store.log) ? Text("Or add as a new line") : Text("New line")
            } footer: {
                Text("A new product is added when it's received or counted.")
            }
        }

        if !allowed.isEmpty {
            actionSection(resolved, allowed: allowed, scan: scan)
        }

        if let outcome {
            Section {
                Label(outcome.recorded ? "Recorded." : "Nothing was recorded.",
                      systemImage: outcome.recorded ? "checkmark.circle" : "xmark.circle")
                if let problem = outcome.problem {
                    Text(verbatim: StockScanText.problem(problem))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Scan the next carton") {
                    self.scan = nil
                    self.outcome = nil
                    scannerID = UUID()
                }
            }
        }
    }

    @ViewBuilder
    private func actionSection(_ resolved: StockScanFlow.Resolution, allowed: [StockScanFlow.Action],
                               scan: StockScan) -> some View {
        let choices = StockScanText.Choice.offered(allowed)
        let perCarton = knownDosesPerCarton(resolved)
        Section {
            Picker("What happened", selection: $choice) {
                ForEach(choices, id: \.self) { Text(StockScanText.name($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            if choice == .wasted {
                Picker("Why", selection: $wasteReason) {
                    ForEach(VanStockMovement.WasteReason.allCases, id: \.self) {
                        Text(StockScanText.wasteReasonName($0)).tag($0)
                    }
                }
            }
            if choice == .received, perCarton != nil {
                Toggle("Count in cartons", isOn: $inCartons)
            }
            if choice == .received, inCartons, let perCarton {
                Stepper(value: $cartons, in: 1...200) {
                    LabeledContent("Cartons") { Text("\(cartons) × \(perCarton)").monospacedDigit() }
                }
            } else {
                Stepper(value: $doses, in: choice == .counted ? 0...9_999 : 1...9_999) {
                    LabeledContent(choice == .counted ? "Doses counted" : "Doses") { Text("\(doses)").monospacedDigit() }
                }
            }
            Button("Record") { record(resolved, scan: scan, perCarton: perCarton) }
                .disabled(outcome != nil || !choices.contains(choice) || isNewLineIncomplete(resolved))
        } header: {
            Text("What happened")
        }
    }

    private func knownDosesPerCarton(_ resolved: StockScanFlow.Resolution) -> Int? {
        switch resolved {
        case .known(let item, _, _): return item.dosesPerCarton
        case .newProduct: return newDosesPerCarton
        case .severalLines: return nil
        }
    }

    private func isNewLineIncomplete(_ resolved: StockScanFlow.Resolution) -> Bool {
        guard case .newProduct = resolved else { return false }
        return newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func record(_ resolved: StockScanFlow.Resolution, scan: StockScan, perCarton: Int?) {
        let action: StockScanFlow.Action
        switch choice {
        case .given: action = .given
        case .wasted: action = .wasted(wasteReason)
        case .received: action = .received
        case .counted: action = .counted
        }
        let amount = choice == .received && inCartons ? cartons * (perCarton ?? 1) : doses
        let itemID: String?
        var newLine: VanStockService.NewScannedLine?
        switch resolved {
        case .known(let item, _, _): itemID = item.id
        case .newProduct:
            itemID = nil
            newLine = .init(name: newName, dosesPerCarton: newDosesPerCarton)
        case .severalLines: return
        }
        let result = service.recordScan(action, scan: scan, itemID: itemID, newLine: newLine,
                                        quantity: StockQuantity(whole: amount))
        outcome = result
        if result.recorded { repeatGuard.recorded(scan.raw, at: Date()) }
    }
}

/// "Which line is this?": the list's lines, searchable as the Stock screen is, for a carton whose
/// code no line carries yet. Choosing one goes back to the scan; nothing is recorded until Record.
private struct StockScanLinePicker: View {
    @ObservedObject var store: VanStockStore
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let rows = VanStockRows.rows(store.log, query: search)
        List {
            SearchHelpLine("Search by part number or description", query: search)
            ForEach(rows) { row in
                Button {
                    onPick(row.id)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.item.name)
                        if let number = row.item.number {
                            Text(verbatim: number)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            if rows.isEmpty {
                Text("Nothing on the list matches that.")
                    .foregroundStyle(.secondary)
            }
        }
        .ogFormStyle()
        .searchable(text: $search)
        .navigationTitle("Which line is this?")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The live scanner: Data Matrix and GS1-128 cartons, and the plain barcodes some boxes carry.
/// Hands back the first code it reads, then stops until it is given a new identity.
struct StockCartonScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.dataMatrix, .code128, .ean13, .ean8, .upce, .itf14])],
            qualityLevel: .accurate,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        try? controller.startScanning()
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onCode: (String) -> Void
        private var delivered = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            deliver(from: addedItems, scanner: dataScanner)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            deliver(from: [item], scanner: dataScanner)
        }

        private func deliver(from items: [RecognizedItem], scanner: DataScannerViewController) {
            guard !delivered else { return }
            for item in items {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue, !text.isEmpty {
                    delivered = true
                    scanner.stopScanning()
                    onCode(text)
                    return
                }
            }
        }
    }
}

/// What the scan sheet and the line page say, localised (Plan MY). The model's words are
/// `StockLotComposer`'s; these are the screen's.
enum StockScanText {

    /// The four choices, as the sheet's picker shows them.
    enum Choice: Hashable {
        case given, wasted, received, counted

        static func offered(_ allowed: [StockScanFlow.Action]) -> [Choice] {
            var choices: [Choice] = []
            for action in allowed {
                let choice: Choice
                switch action {
                case .given: choice = .given
                case .wasted: choice = .wasted
                case .received: choice = .received
                case .counted: choice = .counted
                }
                if !choices.contains(choice) { choices.append(choice) }
            }
            return choices
        }
    }

    static func name(_ choice: Choice) -> String {
        switch choice {
        case .given: return String(localized: "Given")
        case .wasted: return String(localized: "Wasted")
        case .received: return String(localized: "Received")
        case .counted: return String(localized: "Count")
        }
    }

    static func wasteReasonName(_ reason: VanStockMovement.WasteReason) -> String {
        switch reason {
        case .expired: return String(localized: "Expired")
        case .coldChain: return String(localized: "Cold chain")
        case .drawnUpNotGiven: return String(localized: "Drawn up, not given")
        case .broken: return String(localized: "Broken or dropped")
        case .openedVialDiscarded: return String(localized: "Opened vial discarded")
        case .other: return String(localized: "Other")
        }
    }

    /// Why a code was not taken, in a sentence for the person holding the carton.
    static func unreadable(_ failure: GS1ElementString.Failure) -> String {
        switch failure {
        case .badCheckDigit: return String(localized: "That code's product number doesn't check out. Scan it again.")
        case .impossibleDate: return String(localized: "That code's date isn't a real date. Scan it again.")
        case .truncated, .tooLong: return String(localized: "That code was read only in part. Scan it again.")
        case .empty, .unknownAI, .notDigits, .repeatedAI, .badCharacters:
            return String(localized: "That code couldn't be read safely. Scan it again.")
        }
    }

    /// Why a tap on Record recorded nothing, in a sentence for the person holding the carton.
    static func problem(_ problem: StockScanFlow.Problem) -> String {
        switch problem {
        case .listUnreadable: return String(localized: "The list on this phone can't be read.")
        case .heldBySystem(let system):
            return String(localized: "Stock is kept in \(system). Receiving and counting are done there; what is used is noted here and sent once confirmed.")
        case .codeOnAnotherLine(let line):
            return String(localized: "That code is already on \(line). Nothing was changed.")
        case .lineGone: return String(localized: "That line is no longer on the list. Scan the carton again.")
        case .amountOutOfRange: return String(localized: "That amount can't be recorded. Change it and try again.")
        case .whichLot(let line, let lots):
            let list = lots.formatted(.list(type: .and))
            return String(localized: "\(line) has more than one lot: \(list). This code doesn't say which. Scan the square code on the carton, which gives the lot.")
        case .lotNotOnLine(let lot, let line):
            return String(localized: "Lot \(lot) isn't on \(line) yet. It's added when it's received or counted.")
        case .lotExpired(let lot, let line):
            return String(localized: "Lot \(lot) of \(line) has expired. It can't be recorded as given; record it as wasted.")
        case .other: return String(localized: "Check the line on the Stock screen, then scan the carton again.")
        }
    }

    /// An expiry as the phone's locale shows a date.
    static func day(_ day: StockDay) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else {
            return day.description
        }
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: utc.timeZone)
        return date.formatted(style)
    }
}
