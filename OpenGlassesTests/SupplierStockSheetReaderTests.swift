import XCTest
@testable import OpenGlasses

/// Plan NS §3: a supplier's sheet read into lines — the header found under titles by its words or by
/// the names the profile gives, figures read as whole numbers, in/out or unknown, section and total
/// rows passed over, and price columns never read. Invented fixtures only.
final class SupplierStockSheetReaderTests: XCTestCase {

    private let csv = """
    Northside Supply — branch stock,,,,
    Updated weekly,,,,
    Part #,Description,Branch,Qty Available,Unit Price
    MOTORS,,,,
    QMX90-12,Condenser fan motor 1/4 HP,Eastgate,6,189.50
    QMX90-12,Condenser fan motor 1/4 HP,Westfield,0,189.50
    CAP-455,"Run capacitor 45/5 MFD, round",Eastgate,TBD,24.00
    CAP-455,"Run capacitor 45/5 MFD, round",Westfield,in stock,24.00
    FLT-2020,Pleated filter 20x20x1,Eastgate,"1,200",3.10
    Total,,,1206,
    """

    func testTheHeaderIsFoundUnderTitlesAndOnlyTheFourColumnsAreRead() throws {
        let read = try SupplierStockSheetReader.read(csv: Data(csv.utf8)).get()
        XCTAssertEqual(read.columns, .init(part: "Part #", description: "Description", branch: "Branch", quantity: "Qty Available"))
        XCTAssertEqual(read.lines.count, 5, "the section row and the totals row are passed over")
        XCTAssertEqual(read.lines[0], .init(part: "QMX90-12", description: "Condenser fan motor 1/4 HP", branch: "Eastgate",
                                            figure: .count(6)))
        XCTAssertEqual(read.lines[1].figure, .count(0))
        XCTAssertEqual(read.lines[2].figure, .unknown)
        XCTAssertEqual(read.lines[3].figure, .inStock)
        XCTAssertEqual(read.lines[4].figure, .count(1_200))
        let encoded = String(decoding: try JSONEncoder().encode(read.lines), as: UTF8.self)
        XCTAssertFalse(encoded.contains("189.50"), "a price is never read")
        XCTAssertFalse(encoded.contains("24.00"))
    }

    func testAPriceHeaderIsNeverTakenForTheFigure() {
        let sheet = "Part,Description,Price\nQMX90-12,Fan motor,189.50\n"
        XCTAssertEqual(try? SupplierStockSheetReader.read(csv: Data(sheet.utf8)).get(), nil)
        if case .failure(let failure) = SupplierStockSheetReader.read(csv: Data(sheet.utf8)) {
            XCTAssertEqual(failure, .noHeader)
        }
    }

    func testTheProfileMayNameTheColumnsOutright() throws {
        let sheet = "Ref,Description,Depot,Free\nQMX90-12,Fan motor,Eastgate,3\n"
        XCTAssertNil(try? SupplierStockSheetReader.read(csv: Data(sheet.utf8)).get().lines.first?.figure,
                     "'Free' is no figure's header word")
        let named = SupplierColumnNames(part: "Ref", quantity: "Free")
        let read = try SupplierStockSheetReader.read(csv: Data(sheet.utf8), names: named).get()
        XCTAssertEqual(read.lines, [.init(part: "QMX90-12", description: "Fan motor", branch: "Eastgate", figure: .count(3))])
    }

    func testFiguresAreWholeNumbersInOrOutOrUnknown() {
        let cases: [(String, SupplierStockSnapshot.Figure)] = [
            ("6", .count(6)), ("0", .count(0)), ("12.0", .count(12)), ("2,400", .count(2_400)), (" 7 ", .count(7)),
            ("In stock", .inStock), ("yes", .inStock), ("Out", .out), ("out of stock", .out), ("No", .out),
            ("TBD", .unknown), ("-", .unknown), ("", .unknown), ("2.5", .unknown), ("-3", .unknown), ("call", .unknown),
            ("lots", .unknown),
        ]
        for (cell, expected) in cases {
            XCTAssertEqual(SupplierStockSheetReader.figure(cell), expected, cell)
        }
    }

    func testASheetsAPIReplyReadsTheSameAsItsCSV() throws {
        let json = """
        {"range":"'Branch stock'!A1:E9","majorDimension":"ROWS","values":[
          ["Northside Supply — branch stock"],
          ["Part #","Description","Branch","Qty Available","Unit Price"],
          ["QMX90-12","Condenser fan motor 1/4 HP","Eastgate","6","189.50"],
          ["QMX90-12","Condenser fan motor 1/4 HP","Westfield",0,"189.50"],
          [],
          ["CAP-455","Run capacitor 45/5 MFD, round","Westfield","in stock"]
        ]}
        """
        let read = try SupplierStockSheetReader.read(sheetsValues: Data(json.utf8)).get()
        XCTAssertEqual(read.lines.map(\.figure), [.count(6), .count(0), .inStock])
        XCTAssertEqual(read.columns.quantity, "Qty Available")
        XCTAssertEqual(SupplierStockSheetReader.read(sheetsValues: Data(#"{"error":{"code":403}}"#.utf8)).failureValue,
                       .notASheetsReply)
        XCTAssertEqual(SupplierStockSheetReader.read(sheetsValues: Data(#"{"range":"A1:A1","majorDimension":"COLUMNS"}"#.utf8)).failureValue,
                       .notASheetsReply)
    }

    func testAQuotedLineBreakDoesNotEndTheHeaderSearchEarly() {
        let text = "\"Northside\nSupply\"\nPart,Description,Qty\nA1-2345,Thing,1\n"
        XCTAssertEqual(SupplierStockSheetReader.prefix(of: text, records: 1), "\"Northside\nSupply\"\n")
        XCTAssertEqual(try? SupplierStockSheetReader.read(csv: Data(text.utf8)).get().lines.count, 1)
    }

    func testAnEmptyOrHeaderlessSheetSaysWhy() {
        XCTAssertEqual(SupplierStockSheetReader.read(csv: Data("Part,Description,Qty\n".utf8)).failureValue, .noRows)
        XCTAssertEqual(SupplierStockSheetReader.read(csv: Data("just,some,words\n1,2,3\n".utf8)).failureValue, .noHeader)
        XCTAssertEqual(SupplierStockReadFailure(.noHeader), .noColumns)
    }
}

private extension Result {
    var failureValue: Failure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}
