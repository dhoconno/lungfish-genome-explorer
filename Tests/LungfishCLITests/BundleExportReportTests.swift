import Foundation
import XCTest
import LungfishWorkflow
@testable import LungfishCLI

final class BundleExportReportTests: XCTestCase {
    func testRyanExportRecordsFormatsAndSecondSheet() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("input.tsv")
        let output = root.appendingPathComponent("review")
        let header = ReportPreset.ryan.columns.map(\.field).joined(separator: "\t")
        let values = ["row", "001", "10", "+AT", "0.012", "50", "6", "2", "30", "44",
                      "20", "32", "example", "", "2", "", "", "", "1e-35", "FALSE"]
        try Data((header + "\n" + values.joined(separator: "\t") + "\n").utf8).write(to: source)
        let command = try BundleExportReport.parse([
            "--input", source.path, "--output", output.path, "--preset", "ryan-variant", "--quiet"
        ])
        try await command.run()
        struct Column: Decodable { let numberFormat: String? }
        struct Presentation: Decodable { let layout: [Column] }
        let data = try Data(contentsOf: output.appendingPathComponent("presentation.json"))
        let layout = try JSONDecoder().decode(Presentation.self, from: data).layout
        XCTAssertEqual(layout.count, 20)
        XCTAssertEqual(layout[4].numberFormat, "General")
        XCTAssertEqual(layout[18].numberFormat, "0.00E+00")
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: output))
        XCTAssertTrue(record.steps.contains { $0.argv.contains("xl/worksheets/sheet2.xml") })
    }

    func testNamedLayoutAndMultipleSortKeysOnSelectedRows() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("input.tsv")
        try Data("ID\tN\nA\t10\nA\t2\nB\t1\nC\t0\n".utf8).write(to: input)
        var layout = ReportPreset.original.duplicate(named: "Review")
        layout.columns = try layout.resolved(for: ReportTable(contentsOf: input)).reversed()
        let order = [ReportTable.Sort(column: "ID", ascending: false), .init(column: "N", ascending: true)]
        let destination = folder.appendingPathComponent("copy")
        let command = try BundleExportReport.parse([
            "--input", input.path, "--output", destination.path, "--file-type", "tsv",
            "--preset", layout.id, "--layout-json", String(decoding: try JSONEncoder().encode(layout), as: UTF8.self),
            "--order-json", String(decoding: try JSONEncoder().encode(order), as: UTF8.self),
            "--rows", "1-3", "--quiet"
        ])
        try await command.run()
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("subset.tsv"), encoding: .utf8),
                       "N\tID\n1\tB\n2\tA\n10\tA\n")
    }

    func testCompoundFilterMatchesViewAndRecordsResolvedRules() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input.tsv")
        let output = root.appendingPathComponent("result")
        try Data("ID\tN\nA\t10\nB\t2\nA\t2\n".utf8).write(to: input)
        let filters = ReportTable.Filters(rules: [
            .init(column: "ID", comparison: .equals, value: "A"),
            .init(column: "N", comparison: .lessThan, value: "5")
        ])
        let encoded = String(decoding: try JSONEncoder().encode(filters), as: UTF8.self)
        let command = try BundleExportReport.parse([
            "--input", input.path, "--output", output.path, "--file-type", "tsv", "--filters-json", encoded, "--quiet"
        ])
        try await command.run()
        XCTAssertEqual(try String(contentsOf: output.appendingPathComponent("subset.tsv"), encoding: .utf8), "ID\tN\nA\t2\n")
        struct Saved: Decodable {
            let filters: ReportTable.Filters
            let sourceRows: [Int]
        }
        let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: output.appendingPathComponent("presentation.json")))
        XCTAssertEqual(saved.filters, filters)
        XCTAssertEqual(saved.sourceRows, [3])
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: output))
        XCTAssertTrue(record.argv.contains(encoded))
    }

    // F-NCSV, walk W12 of 2026.12.3. The export reads Nextclade's `;` table with the reader the app's table view uses,
    // so each Nextclade field becomes one column and a comma list such as `C241T,C3037T` stays in its own cell.
    func testNextcladeSemicolonCSVExportsOneColumnPerField() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("S1.nextclade.csv")
        let output = root.appendingPathComponent("lineage")
        try Data(("seqName;clade;substitutions;aaSubstitutions;errors\n"
                  + "S1 MN908947.3;21K;C241T,C3037T;S:D614G,ORF1b:P314L;\n").utf8).write(to: source)
        let command = try BundleExportReport.parse([
            "--input", source.path, "--output", output.path, "--file-type", "tsv", "--quiet"
        ])
        try await command.run()
        XCTAssertEqual(try String(contentsOf: output.appendingPathComponent("report.tsv"), encoding: .utf8),
                       "seqName\tclade\tsubstitutions\taaSubstitutions\terrors\n"
                       + "S1 MN908947.3\t21K\tC241T,C3037T\tS:D614G,ORF1b:P314L\t\n")
    }

    func testFilteredExportNamesFinalPayloadsAndPreservesSource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("input.tsv")
        let destination = root.appendingPathComponent("output")
        let original = Data("Ref\tPos\nsample\t10\nsample\t2\nother\t4\n".utf8)
        try original.write(to: source)
        let command = try BundleExportReport.parse([
            "--input", source.path, "--output", destination.path, "--file-type", "tsv",
            "--query", "sample", "--sort", "Pos", "--quiet"
        ])
        try await command.run()
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("subset.tsv"), encoding: .utf8),
                       "Ref\tPos\nsample\t2\nsample\t10\n")
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: destination))
        XCTAssertEqual(record.exitStatus, 0)
        XCTAssertTrue(record.argv.contains("sample"))
        XCTAssertTrue(record.argv.contains("Pos"))
        XCTAssertTrue(record.outputs.contains { $0.path.hasSuffix("presentation.json") })
        for descriptor in record.outputs {
            let url = URL(fileURLWithPath: descriptor.path)
            XCTAssertTrue(url.resolvingSymlinksInPath().deletingLastPathComponent().path == destination.resolvingSymlinksInPath().path)
            XCTAssertEqual(descriptor.checksumSHA256, try ProvenanceFileHasher.sha256(of: url))
        }
    }
}
