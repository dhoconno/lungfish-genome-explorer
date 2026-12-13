import Foundation
import XCTest
import LungfishCore
import LungfishWorkflow
@testable import LungfishCLI

final class ArchiveSampleTableTests: XCTestCase {
    func testBundleWithoutArchiveIsListedAsNoSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Demo.lungfish")
        let file = project.appendingPathComponent("Imports/old.lungfishfastq")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let output = root.appendingPathComponent("comparison")
        let command = try BundleExportReport.parse(["--archive-samples", "--project", project.path,
                                                    "--output", output.path, "--file-type", "tsv", "--quiet"])
        try await command.run()
        let result = try ReportTable(contentsOf: output.appendingPathComponent("report.tsv"))
        XCTAssertEqual(result.rows.map { $0[0] }, ["Imports/old.lungfishfastq"])
        XCTAssertEqual(result.rows.map { $0[8] }, ["No archive records"])
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: output))
        XCTAssertTrue(record.argv.contains("--project"))
    }

    func testBundleInNestedProjectFolderIsListed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Demo.lungfish")
        for path in ["Imports/a.lungfishfastq", "Other/Group/a.lungfishfastq", ".temp/hide.lungfishfastq",
                     "Other/Group/a.lungfishfastq/inside.lungfishfastq"] {
            try FileManager.default.createDirectory(at: project.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("alias"),
                                                   withDestinationURL: project.appendingPathComponent("Other"))
        let table = try ArchiveSampleTable.load(project: project)
        XCTAssertEqual(table.bundleCount, 2)
        XCTAssertEqual(table.table.rows.map { $0[0] }, ["Imports/a.lungfishfastq", "Other/Group/a.lungfishfastq"])
        XCTAssertTrue(table.inputs.isEmpty)
    }

    func testBundlesUnderPrivateSpelledRootAreListed() async throws {
        let temp = FileManager.default.temporaryDirectory
        let base = temp.path.hasPrefix("/private/") ? temp : URL(fileURLWithPath: "/private" + temp.path)
        let root = base.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let imports = root.appendingPathComponent("Example.lungfish/Imports")
        let real = imports.appendingPathComponent("real.lungfishfastq")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: imports.appendingPathComponent("alias.lungfishfastq"), withDestinationURL: real)
        let client = ArchiveResponses()
        let capture = try await SRAArchiveLoader(client: client, interval: .zero, environment: [:]).capture(run: "SRR1")
        _ = try capture.save(in: real)
        let result = try ArchiveSampleTable.load(imports: imports)
        XCTAssertEqual(result.table.rows.map { $0[0] }, ["real.lungfishfastq"])
    }
}
