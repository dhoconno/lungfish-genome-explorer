import CryptoKit
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import LungfishIO
@testable import LungfishWorkflow
import XCTest

final class PrimerOrderSheetWriterTests: XCTestCase {
  private let spreadsheetNamespace = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

  func testReplacesEverySampleWithoutDeduplicatingOligosOrMergingSchemePools() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let oligos = [oligo("one", pool: "Scheme_1_Pool_1"), oligo("two", pool: "Scheme_2_Pool_1")]
    let receipt = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: .init(),
      selection: selection(oligos), to: directory)
    let workbook = try await xml("xl/workbook.xml", in: directory.appendingPathComponent("primer-order.xlsx"))
    XCTAssertEqual(try workbook.nodes(forXPath: "//*[local-name()='sheet']/@name").compactMap(\.stringValue),
      ["Sheet1", "Order metadata"])
    let uploadWorkbook = try await xml("xl/workbook.xml", in: directory.appendingPathComponent("IDT-oPools.xlsx"))
    XCTAssertEqual(try uploadWorkbook.nodes(forXPath: "//*[local-name()='sheet']/@name").compactMap(\.stringValue), ["Sheet1"])
    let upload = try await xml("xl/worksheets/sheet1.xml", in: directory.appendingPathComponent("IDT-oPools.xlsx"))
    let entries = try upload.nodes(forXPath: "//*[local-name()='row' and @r != '1']/*[local-name()='c' and (starts-with(@r,'A') or starts-with(@r,'B'))]")
    XCTAssertEqual(entries.count, 4)
    XCTAssertEqual(try value("A2", in: upload), "Scheme_1_Pool_1")
    XCTAssertEqual(try value("A3", in: upload), "Scheme_2_Pool_1")
    XCTAssertEqual(try value("B2", in: upload), "ACGTRYSW")
    XCTAssertEqual(try value("B3", in: upload), "ACGTRYSW")
    XCTAssertTrue(try upload.nodes(forXPath: "//*[local-name()='c' and @r='A4']").isEmpty)
    XCTAssertEqual(try upload.nodes(forXPath: "//*[local-name()='mergeCell']/@ref").first?.stringValue, "D3:G19")
    XCTAssertFalse(try upload.nodes(forXPath: "//*[local-name()='c' and @r='D33']").isEmpty)
    let shared = try await xml("xl/sharedStrings.xml", in: directory.appendingPathComponent("IDT-oPools.xlsx"))
    XCTAssertFalse(shared.xmlString.contains("poolOne"))
    XCTAssertFalse(shared.xmlString.contains("CGATAGTC"))
    XCTAssertTrue(shared.xmlString.contains("Mixed-base code for DNA"))
    let template = try Data(contentsOf: directory.appendingPathComponent("template.xlsx"))
    XCTAssertEqual(receipt.templateSHA256, SHA256.hash(data: template).map { String(format: "%02x", $0) }.joined())
    XCTAssertEqual(receipt.commands.count, 3)
    for command in receipt.commands {
      XCTAssertEqual(command.exitStatus, 0)
      XCTAssertFalse(command.argv.isEmpty)
      XCTAssertFalse(command.toolVersion.isEmpty)
      XCTAssertNotEqual(command.toolVersion, ProcessInfo.processInfo.operatingSystemVersionString)
      XCTAssertTrue(FileManager.default.fileExists(atPath: command.workingDirectory))
      XCTAssertGreaterThanOrEqual(command.completedAt, command.startedAt)
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("workbook-parts/xl/worksheets/sheet2.xml").path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("upload-parts/xl/worksheets/sheet1.xml").path))
    let originalSheet = try await xml("xl/worksheets/sheet1.xml", in: directory.appendingPathComponent("template.xlsx"))
    let templateSheet = try XMLDocument(contentsOf: directory.appendingPathComponent("template-parts/xl/worksheets/sheet1.xml"), options: [])
    XCTAssertEqual(templateSheet.xmlString, originalSheet.xmlString, "Retain unmodified extraction output for the unzip provenance step")
  }

  func testMetadataAndCSVPreserveLiteralTextFrozenFiltersAndBlankOptionalFields() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let oligos = [oligo("literal", pool: "=SUM(1,1) & <pool> _x0041_")]
    var metadata = PrimerOrderMetadata()
    metadata.name = "=SUM(2,2)"
    metadata.notes = "First line\n\"Quoted\" & <literal>"
    let receipt = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: metadata,
      selection: selection(oligos), to: directory)
    XCTAssertFalse(receipt.templateSHA256.isEmpty)
    let workbook = directory.appendingPathComponent("primer-order.xlsx")
    let sheet = try await xml("xl/worksheets/sheet2.xml", in: workbook)
    XCTAssertEqual(sheet.rootElement()?.uri, spreadsheetNamespace,
      "The saved metadata worksheet must declare the OpenXML spreadsheet namespace")
    XCTAssertTrue(try sheet.nodes(forXPath: "//*[local-name()='f']").isEmpty)
    let text = sheet.rootElement()?.stringValue ?? ""
    XCTAssertTrue(text.contains("=SUM(2,2)"))
    XCTAssertTrue(text.contains("Captured display settings"))
    XCTAssertTrue(text.contains("Minimum observed MSA compatibility (%)"))
    XCTAssertTrue(text.contains("Primer ID"))
    XCTAssertTrue(text.contains("literal"))
    XCTAssertTrue(text.contains("_x005F_x0041_"))
    let csv = try String(contentsOf: directory.appendingPathComponent("ordering.csv"), encoding: .utf8)
    XCTAssertTrue(csv.contains("\"'=SUM(1,1) & <pool> _x0041_\""))
    XCTAssertTrue(csv.contains("\"'=SUM(2,2)\""))
    XCTAssertTrue(csv.contains("\"First line\n\"\"Quoted\"\" & <literal>\""))
    XCTAssertTrue(csv.contains("\"Requested by\",\"Project\",\"Order reference\",\"Order notes\""))
    XCTAssertTrue(csv.contains("\"'=SUM(2,2)\",\"\",\"\",\"\",\"First line"))
    let upload = try await xml("xl/worksheets/sheet1.xml", in: directory.appendingPathComponent("IDT-oPools.xlsx"))
    XCTAssertEqual(try value("B2", in: upload), "ACGTRYSW", "Order notes must never infer sequence modifications")
  }

  func testMoreThanTemplateSampleRowsRetainsEverySavedSequence() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let oligos = (0..<60).map { oligo("primer-\($0)", pool: "Pool_1") }
    _ = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: .init(),
      selection: selection(oligos), to: directory)
    let sheet = try await xml("xl/worksheets/sheet1.xml", in: directory.appendingPathComponent("IDT-oPools.xlsx"))
    XCTAssertEqual(try value("A61", in: sheet), "Pool_1")
    XCTAssertEqual(try value("B61", in: sheet), "ACGTRYSW")
    XCTAssertEqual(try sheet.nodes(forXPath: "//*[local-name()='dimension']/@ref").first?.stringValue, "A1:G61")
  }

  func testUnpooledNormalizedRowsOmitIDTPoolWorkbookAndRetainGenericProvenance() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let assayID = UUID().uuidString.lowercased()
    let oligoID = UUID().uuidString.lowercased()
    let row = PrimerOrderOligo(primerID: "\(oligoID):\(assayID)", targetID: UUID().uuidString.lowercased(),
      sourceResultID: UUID().uuidString.lowercased(), schemeLabel: "varVAMP qPCR",
      poolName: "Scheme_1_Unpooled_Alternative_Rank_2_Assay_2", pool: nil, referenceID: "generated-target",
      name: "probe alternative", sequence: "ACGTRYSW", start: 25, end: 33, strand: "+",
      ampliconIDs: [assayID], compatibility: nil, sourceOligoID: oligoID, oligoRole: .probe,
      candidateStatus: .alternative, assayIDs: [assayID], nativePool: nil)
    var explicitSelection = selection([row])
    explicitSelection.selectedAssayIDs = [assayID]
    explicitSelection.includesAllReportedAssays = false
    let receipt = try await PrimerOrderSheetWriter.write(oligos: [row], metadata: .init(),
      selection: explicitSelection, to: directory)

    XCTAssertEqual(receipt.commands.count, 2, "Only unzip and the generic workbook ZIP are replayable")
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("IDT-oPools.xlsx").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("upload-parts").path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("primer-order.xlsx").path))
    let workbook = directory.appendingPathComponent("primer-order.xlsx")
    let workbookXML = try await xml("xl/workbook.xml", in: workbook)
    XCTAssertEqual(try workbookXML.nodes(forXPath: "//*[local-name()='sheet']/@name").compactMap(\.stringValue),
      ["Assay review", "Order metadata"])
    let review = try await xml("xl/worksheets/sheet1.xml", in: workbook)
    XCTAssertEqual(try value("A1", in: review), "Order group")
    XCTAssertEqual(try value("D2", in: review), "probe")
    XCTAssertEqual(try value("E2", in: review), "alternative")
    XCTAssertEqual(try value("G2", in: review), "", "Native pool stays absent")
    let metadataSheet = try await xml("xl/worksheets/sheet2.xml", in: workbook)
    let metadataText = metadataSheet.rootElement()?.stringValue ?? ""
    XCTAssertTrue(metadataText.contains("Explicit saved assay selection"))
    XCTAssertTrue(metadataText.contains("Order groups"))
    XCTAssertFalse(metadataText.contains("Named pools"))
    let csv = try String(contentsOf: directory.appendingPathComponent("ordering.csv"), encoding: .utf8)
    XCTAssertTrue(csv.contains("Source oligo ID"))
    XCTAssertTrue(csv.contains("Oligo role"))
    XCTAssertTrue(csv.contains("Candidate status"))
    XCTAssertTrue(csv.contains("Native pool"))
    XCTAssertTrue(csv.contains(oligoID))
    XCTAssertTrue(csv.contains("probe"))
    XCTAssertTrue(csv.contains("alternative"))
    XCTAssertTrue(csv.contains("\"\""), "Absent native pool must remain blank in the generic order")
  }

  func testMetadataLayoutFitsWrappedIdentifiersAndMultilineNotes() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let longID = String(repeating: "source_identifier/", count: 60)
    let oligos = [oligo(longID, pool: "Pool_1"), oligo("short", pool: "Pool_1")]
    var metadata = PrimerOrderMetadata()
    metadata.notes = "First line\nSecond line\nThird line"
    _ = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: metadata,
      selection: selection(oligos), to: directory)
    let sheet = try await xml("xl/worksheets/sheet2.xml", in: directory.appendingPathComponent("primer-order.xlsx"))
    XCTAssertEqual(try sheet.nodes(forXPath: "//*[local-name()='sheetView']/@showGridLines").first?.stringValue, "0")
    let columns = try sheet.nodes(forXPath: "//*[local-name()='col']").compactMap { $0 as? XMLElement }
    let widths = try columns.map { try XCTUnwrap(Double($0.attribute(forName: "width")?.stringValue ?? "")) }
    XCTAssertEqual(widths[0], 43)
    XCTAssertEqual(widths[1], 62)
    XCTAssertGreaterThanOrEqual(widths[2], 48)
    for column in [6, 7, 10] { XCTAssertGreaterThanOrEqual(widths[column], 70) }
    for column in [8, 9] { XCTAssertGreaterThanOrEqual(widths[column], 64) }
    let rows = try sheet.nodes(forXPath: "//*[local-name()='sheetData']/*[local-name()='row']").compactMap { $0 as? XMLElement }
    let heights = try rows.map { try XCTUnwrap(Double($0.attribute(forName: "ht")?.stringValue ?? "")) }
    XCTAssertTrue(heights.allSatisfy { (20...409).contains($0) })
    XCTAssertGreaterThanOrEqual(heights[5], 45, "The notes row must accommodate all three explicit lines")
    XCTAssertGreaterThan(heights[heights.count - 2], heights[heights.count - 1],
      "Long identifiers need more wrapped lines than the shorter oligo row")
    XCTAssertGreaterThanOrEqual(heights[heights.count - 3], 30, "Wrapped mapping headers need two readable lines")
    let longRow = try XCTUnwrap(rows.dropLast().last?.attribute(forName: "r")?.stringValue)
    XCTAssertEqual(try value("G\(longRow)", in: sheet), longID, "Layout must preserve the complete saved identifier")
  }

  func testRefusesExistingOutputBeforeWritingOtherFiles() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let sentinel = directory.appendingPathComponent("ordering.csv")
    try Data("keep".utf8).write(to: sentinel)
    let oligos = [oligo("one", pool: "Pool_1")]
    do {
      _ = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: .init(),
        selection: selection(oligos), to: directory)
      XCTFail("Existing output must be preserved")
    } catch { }
    XCTAssertEqual(try Data(contentsOf: sentinel), Data("keep".utf8))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["ordering.csv"])
  }

  /// Row PRIMER-ORDER-CSV-STRAND-APOSTROPHE. The formula guard put an apostrophe before every cell that starts with
  /// `=`, `+`, `-` or `@`, so a strand cell read `'+` and a script could not match it. A strand cell is exactly `+`
  /// or `-`, which no spreadsheet reads as a formula, so it prints plain. Any other cell that starts with a trigger
  /// keeps its apostrophe.
  func testStrandCellsPrintPlainAndOtherTriggerCellsKeepTheApostrophe() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let oligos = [oligo("fwd", pool: "Pool_1", strand: "+"),
      oligo("rev", pool: "Pool_1", strand: "-", name: "-rev_RIGHT_1")]
    _ = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: .init(),
      selection: selection(oligos), to: directory)
    let csv = try String(contentsOf: directory.appendingPathComponent("ordering.csv"), encoding: .utf8)
    let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
    func cells(_ line: String) -> [String] { line.dropFirst().dropLast().components(separatedBy: "\",\"") }
    let strand = try XCTUnwrap(cells(lines[0]).firstIndex(of: "Strand"))
    let strandByName = Dictionary(uniqueKeysWithValues: lines.dropFirst().map(cells).map { ($0[1], $0[strand]) })
    XCTAssertEqual(strandByName["fwd_RIGHT_1"], "+")
    XCTAssertEqual(strandByName["'-rev_RIGHT_1"], "-", "the dash name keeps its guard and its strand prints plain")
  }

  private func oligo(_ id: String, pool: String, strand: String = "-", name: String? = nil) -> PrimerOrderOligo {
    .init(primerID: id, targetID: "target-\(id)", sourceResultID: "result-\(id)", schemeLabel: "Scheme \(id)",
      poolName: pool, pool: 1, referenceID: "reference-\(id)", name: name ?? "\(id)_RIGHT_1", sequence: "ACGTRYSW",
      start: 10, end: 18, strand: strand, ampliconIDs: ["amplicon-\(id)"],
      compatibility: .init(matchingRows: 1, assessableRows: 2, totalRows: 3))
  }

  private func selection(_ oligos: [PrimerOrderOligo]) -> PrimerOrderSelection {
    .init(capturedAt: Date(timeIntervalSince1970: 1_700_000_000), analysisURL: URL(fileURLWithPath: "/fixture.lungfishprimeranalysis"),
      manifest: .init(analysisID: UUID(), runID: UUID(), inputs: [], results: [], artifacts: [],
        provenance: .init(relativePath: "provenance.json", role: "provenance", format: "json", sha256: "", byteSize: 0),
        grouping: .combined, publishedRootPath: "/fixture.lungfishprimeranalysis"),
      settings: .init(filterByCompatibility: true, minimumCompatibilityPercent: 50), compatibilityReady: true,
      compatibilitySummaries: [:], selectedPrimerIDs: oligos.map(\.primerID))
  }

  /// PrimalScheme's ordering-v1.csv carries blank Synthesis scale, Purification and
  /// Modifications columns. The order CSV lacked them, so the two order routes gave
  /// a vendor different forms for the same job.
  func testOrderCSVCarriesTheSameVendorColumnsAsThePrimalSchemeSheet() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let oligos = [oligo("primer-1", pool: "Pool_1")]
    _ = try await PrimerOrderSheetWriter.write(oligos: oligos, metadata: .init(),
      selection: selection(oligos), to: directory)
    let csv = try String(contentsOf: directory.appendingPathComponent("ordering.csv"), encoding: .utf8)
    let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
    let header = lines[0]
    for column in PrimerOrderSheetWriter.vendorSuppliedColumns {
      XCTAssertTrue(header.contains("\"\(column)\""), "missing \(column) in: \(header)")
    }
    // The vendor supplies these values, so LGE writes them blank rather than guessing.
    XCTAssertTrue(lines[1].hasSuffix("\"\",\"\",\"\""), lines[1])
    // Every row must still line up with the header.
    let headerCount = header.components(separatedBy: "\",\"").count
    for row in lines.dropFirst() {
      XCTAssertEqual(row.components(separatedBy: "\",\"").count, headerCount, row)
    }
  }

  /// The same column names appear in PrimalScheme's own sheet, so one vendor form
  /// covers both routes.
  func testVendorColumnNamesMatchPrimalSchemeOrderSheetExactly() throws {
    let bed = Data("ref\t10\t30\tscheme_1_LEFT\t1\t+\tACGTACGTAC\n".utf8)
    let csv = String(decoding: try PrimalSchemeOrderSheet.csv(fromBED: bed), as: UTF8.self)
    let header = csv.components(separatedBy: "\r\n")[0]
    for column in PrimerOrderSheetWriter.vendorSuppliedColumns {
      XCTAssertTrue(header.contains(column), "PrimalScheme header lacks \(column): \(header)")
    }
  }

  private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("primer-order-writer-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func xml(_ member: String, in archive: URL) async throws -> XMLDocument {
    let result = try await NativeToolRunner.shared.runProcess(executableURL: URL(fileURLWithPath: "/usr/bin/unzip"),
      arguments: ["-p", archive.path, member], timeout: 30)
    XCTAssertEqual(result.exitCode, 0, result.stderr)
    return try XMLDocument(xmlString: result.stdout, options: [])
  }

  private func value(_ coordinate: String, in document: XMLDocument) throws -> String? {
    try document.nodes(forXPath: "//*[local-name()='c' and @r='\(coordinate)']/*[local-name()='is']").first?.stringValue
  }
}
