import Foundation
import XCTest
@testable import LungfishWorkflow

final class ReportPresetTests: XCTestCase {
    private let fields = "REGION REF POS ALT ALT_FREQ TOTAL_DP ALT_DP ALT_RV ALT_QUAL REF_DP REF_RV REF_QUAL GFF_FEATURE REF_AA POS_AA ALT_AA REF_CODON ALT_CODON PVAL PASS".components(separatedBy: " ")
    private let headers = ". ref pos qry freq totDP qryDP qryRV qryQC refDP refRV refQC gene refAA posAA qryAA refCodon qryCodon pval pass".components(separatedBy: " ")
    private let widths = [0.5, 2.67, 6.0, 10.33, 6.33, 7.33, 7.33, 6.33, 6.33, 7.33, 6.33, 5.0, 6.33, 2.17, 5.17, 2.17, 5.83, 5.33, 5.33, 4.0]
    private let row = ["sequence", "001", "10", "=2+2", "0.123456789", "50", "6", "2", "30", "44",
                       "20", "32", "example", "", "2", "-", "AAA", "", "1e-35", "FALSE"]

    func testRowRangesUseOriginalOneBasedIDsAndKeepViewOrder() throws {
        let rows = Set(0..<50_000).union([50_003, 50_005])
        XCTAssertEqual(ReportTable.rowArgument(rows), "1-50000,50004,50006")
        let table = try ReportTable(headers: ["N"], rows: [["3"], ["2"], ["4"], ["1"]])
        let order = try table.rowIDs(query: "", order: [.init(column: "N", ascending: true)])
        XCTAssertEqual(try table.selectedRows("1-2,2,4", in: order), [3, 1, 0])
        XCTAssertEqual(try table.selectedRows("1,2", in: order), [1, 0])
        XCTAssertThrowsError(try table.selectedRows("1-4", in: [0, 2, 3]))
        for invalid in ["", "0", "-1", "4-1", "1-", "1,,2", "1-3-4", "1-9223372036854775807"] {
            XCTAssertThrowsError(try table.selectedRows(invalid, in: order))
        }
    }

    func testCaseSensitivePresetProjectsBySourceNameAndPreservesRows() throws {
        let table = try ReportTable(headers: Array(fields.reversed()), rows: [Array(row.reversed()), Array(row.reversed())])
        let preset = ReportPreset.ryan
        let result = try preset.project(table)
        XCTAssertEqual(result.columns.map(\.title), headers)
        XCTAssertEqual(result.columns.compactMap(\.workbookWidth), widths)
        XCTAssertEqual(result.rows.count, 2)
        XCTAssertEqual(result.rows[0][1], .text("001"))
        XCTAssertEqual(result.rows[0][3], .text("=2+2"))
        XCTAssertEqual(result.rows[0][4], .number(0.123456789))
        XCTAssertEqual(result.rows[0][18], .number(1e-35))
        XCTAssertEqual(try preset.project(table, forWorkbook: false).rows[0][18], .text("1e-35"))
        XCTAssertEqual(result.rows[0][19], .text("FALSE"))
        XCTAssertEqual(try ReportPreset.original.project(table).columns.map(\.title), Array(fields.reversed()))
        XCTAssertThrowsError(try preset.project(ReportTable(headers: ["region"], rows: [])))
        XCTAssertTrue(try preset.project(ReportTable(headers: fields, rows: [])).rows.isEmpty)
        let copy = preset.duplicate(named: "Review")
        XCTAssertNotEqual(copy.id, preset.id)
        let reopened = try JSONDecoder().decode(ReportPreset.self, from: JSONEncoder().encode(copy))
        XCTAssertEqual(try reopened.project(table), result)
    }

    func testCombinedFiltersUseRawFieldsAndStableRowIDs() throws {
        let table = try ReportTable(headers: ["Sample", "Score"], rows: [
            ["A", "2"], ["B", "10"], ["A", "1e-5"], ["A", ""], ["A", "unknown"], ["a", "2"]
        ])
        var filters = ReportTable.Filters(rules: [
            .init(column: "Sample", comparison: .equals, value: "A"),
            .init(column: "Score", comparison: .atLeast, value: "2")
        ])
        XCTAssertEqual(try table.rowIDs(query: "", order: [], filters: filters), [0])
        filters.matchAny = true
        XCTAssertEqual(try table.rowIDs(query: "", order: [], filters: filters), [0, 1, 2, 3, 4, 5])
        filters.rules[1] = .init(column: "Score", comparison: .isEmpty)
        filters.rules[0] = .init(column: "Score", comparison: .lessThan, value: "2")
        XCTAssertEqual(try table.rowIDs(query: "A", order: [], filters: filters), [2, 3])
        filters.rules[0].value = "nan"
        XCTAssertThrowsError(try table.rowIDs(query: "", order: [], filters: filters))
        filters.rules = [.init(column: "Unknown", comparison: .isEmpty)]
        XCTAssertThrowsError(try table.rowIDs(query: "", order: [], filters: filters))
        XCTAssertThrowsError(try table.rowIDs(query: "", order: [.init(column: "Unknown", ascending: true)]))
    }

    func testNumericOrderAndStableSourceRows() throws {
        var second = row
        second[2] = "2"
        let table = try ReportTable(headers: fields, rows: [row, second, row])
        XCTAssertEqual(try table.rowIDs(query: "", order: [.init(column: "POS", ascending: true)]), [1, 0, 2])
        XCTAssertEqual(try table.rowIDs(query: "example", order: []), [0, 1, 2])
        XCTAssertEqual(try ReportPreset.ryan.project(table, rows: [1]).rows.count, 1)
    }

    func testClipboardKeepsMultilineCellsTogetherAndPreservesText() throws {
        let cells = ["Notes\r\nsecond line", "quoted \"tab\"\tvalue", " =1+1", "-", "001"]
        let line = ScientificTableWriter.clipboardRow(cells)
        XCTAssertEqual(line, "\"Notes\r\nsecond line\"\t\"quoted \"\"tab\"\"\tvalue\"\t =1+1\t-\t001")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tsv")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(("A\tB\tC\tD\tE\n" + line + "\n").utf8).write(to: file)
        let saved = try ReportTable(contentsOf: file)
        XCTAssertEqual(saved.rows, [[cells[0], cells[1], " =1+1", "-", "001"]])
    }

    private func readTable(_ text: String, named name: String) throws -> ReportTable {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return try ReportTable(contentsOf: file)
    }

    // F-NCSV, walk W12 of 2026.12.3. Nextclade writes its `.csv` with `;` between fields and `,` inside them, and its
    // header line holds no `,`. A row whose last field (`errors`) is empty ends in `;`, while the header does not. Read
    // with `,`, the header was one name, the row many, and the table view said the row lengths were inconsistent.
    func testNextcladeSemicolonCSVKeepsCommaListsInsideTheirFields() throws {
        let text = "index;seqName;clade;Nextclade_pango;qc.overallStatus;substitutions;aaSubstitutions;warnings;errors\n"
            + "0;S1 MN908947.3;21K;BA.1;bad;C241T,C3037T,A23403G;S:D614G,ORF1b:P314L;;\n"
        let table = try readTable(text, named: "S1.nextclade.csv")
        XCTAssertEqual(table.headers, ["index", "seqName", "clade", "Nextclade_pango", "qc.overallStatus",
                                       "substitutions", "aaSubstitutions", "warnings", "errors"])
        XCTAssertEqual(table.rows, [["0", "S1 MN908947.3", "21K", "BA.1", "bad", "C241T,C3037T,A23403G",
                                     "S:D614G,ORF1b:P314L", "", ""]])
    }

    // The header line alone picks the `.csv` delimiter, read outside quotes: `;` when it holds `;` and no `,`, else `,`.
    // A `.tsv` stays tab whatever its header holds.
    func testCSVDelimiterComesFromTheHeaderLineOutsideQuotes() throws {
        let cases: [(name: String, text: String, headers: [String], rows: [[String]])] = [
            ("bom.csv", "\u{FEFF}seqName;clade\nS1;21K\n", ["seqName", "clade"], [["S1", "21K"]]),
            ("upper.CSV", "seqName;clade\nS1;21K\n", ["seqName", "clade"], [["S1", "21K"]]),
            ("quoted-field.csv", "seqName;clade\n\"S2;x\";21L\n", ["seqName", "clade"], [["S2;x", "21L"]]),
            ("comma.csv", "Sample,Notes\nS1,a;b\n", ["Sample", "Notes"], [["S1", "a;b"]]),
            ("both.csv", "a;b,c\n1;2,3\n", ["a;b", "c"], [["1;2", "3"]]),
            ("quoted-header.csv", "\"a;b\",c\n1,2\n", ["a;b", "c"], [["1", "2"]]),
            ("quoted-only.csv", "\"a;b\"\n1;2\n", ["a;b"], [["1;2"]]),
            ("one.csv", "Value\n1\n", ["Value"], [["1"]]),
            ("tab.tsv", "a;b\tc\n1;2\t3\n", ["a;b", "c"], [["1;2", "3"]])
        ]
        for item in cases {
            do {
                let table = try readTable(item.text, named: item.name)
                XCTAssertEqual(table.headers, item.headers, item.name)
                XCTAssertEqual(table.rows, item.rows, item.name)
            } catch {
                XCTFail("\(item.name): \(error.localizedDescription)")
            }
        }
    }

    func testDelimitedExportKeepsIndelAllelesAndNegativeNumbersVerbatim() throws {
        let values = ["+AT", "-AT", "-0.42", "001", "=example", "@literal"]
        let table = try ReportTable(headers: ["Value"], rows: values.map { [$0] })
        let projected = try ReportPreset.original.project(table, forWorkbook: false)
        XCTAssertEqual(ScientificTableWriter.clipboardRow(values), values.joined(separator: "\t"))
        for format in [ScientificTableFormat.csv, .tsv] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + format.rawValue)
            defer { try? FileManager.default.removeItem(at: file) }
            try ScientificTableWriter.write(projected, format: format, to: file)
            XCTAssertEqual(try ReportTable(contentsOf: file).rows, table.rows)
        }
    }

    func testRyanWorkbookNumberFormatsAndReportedIndels() throws {
        var insertion = row
        insertion[3] = "+AT"
        insertion[12] = "feature"
        insertion[13] = "A"
        insertion[14] = "12"
        insertion[15] = "B"
        var deletion = insertion
        deletion[3] = "-AT"
        deletion[15] = ""
        let table = try ReportTable(headers: fields, rows: [row, insertion, deletion, insertion])
        let report = try ReportPreset.ryan.project(table, rows: [2, 0, 1])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = try XLSXArchiveProbe.export("annotated.xlsx", in: folder, table: report).url
        func part(_ path: String) throws -> String {
            String(decoding: try XLSXArchiveProbe.output(of: "/usr/bin/unzip", ["-p", url.path, "xl/" + path]), as: UTF8.self)
        }
        let styles = try part("styles.xml")
        let cells = try part("worksheets/sheet1.xml")
        let xfs = try XCTUnwrap(styles.components(separatedBy: "<cellXfs").last)
        let formats = xfs.components(separatedBy: "<xf ")
        XCTAssertGreaterThanOrEqual(formats.count, 4)
        guard formats.count >= 4 else { return }
        XCTAssertTrue(formats[1].contains(#"numFmtId="0""#))
        XCTAssertTrue(formats[3].contains(#"numFmtId="11""#))
        XCTAssertTrue(cells.contains(#"r="E2" s="0""#))
        XCTAssertTrue(cells.contains(#"r="S2" s="2""#))
        XCTAssertTrue(try part("workbook.xml").contains(#"name="Indels""#))
        let indels = try part("worksheets/sheet2.xml")
        XCTAssertTrue(indels.contains(#"r="A2"><v>3</v>"#))
        XCTAssertTrue(indels.contains(#"r="A3"><v>2</v>"#))
        XCTAssertTrue(indels.contains(">+AT<"))
        XCTAssertTrue(indels.contains(">-AT<"))
        XCTAssertTrue(indels.contains(">feature<"))
        XCTAssertTrue(indels.contains(">12<"))
        XCTAssertTrue(indels.contains(">B<"))
        XCTAssertTrue(indels.contains(#"<c r="F2"/>"#))
        XCTAssertFalse(indels.contains(#"r="G2""#))
        XCTAssertFalse(indels.contains("=2+2"))
        XCTAssertFalse(indels.contains(#"<row r="4""#))
        XCTAssertTrue(try part("_rels/workbook.xml.rels").contains("worksheets/sheet2.xml"))
    }

    func testSavedWorkbookNumbersAreStyledAndLiteralFormulaTextIsInert() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let table = try ReportPreset.ryan.project(ReportTable(headers: fields, rows: [row]))
        let url = try XLSXArchiveProbe.export("fixture.xlsx", in: root, table: table).url
        let data = try XLSXArchiveProbe.output(of: "/usr/bin/unzip", ["-p", url.path, "xl/worksheets/sheet1.xml"])
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(xml.contains(#"width="0.5""#))
        XCTAssertTrue(xml.contains(#"r="D2" t="inlineStr""#))
        XCTAssertFalse(xml.contains("<f>"))
        XCTAssertTrue(xml.contains(#"r="E2" s="0"><v>0.123456789</v>"#))
        XCTAssertTrue(xml.contains(#"r="S2" s="2"><v>1e-35</v>"#))
        XCTAssertTrue(xml.contains(#"ref="A1:T2""#))
    }
}
