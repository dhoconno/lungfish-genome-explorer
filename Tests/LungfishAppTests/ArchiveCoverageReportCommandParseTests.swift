import Foundation
import XCTest
@testable import LungfishApp
@testable import LungfishCLI
@testable import LungfishKit
import LungfishWorkflow

@MainActor
final class ArchiveCoverageReportCommandParseTests: XCTestCase {
    private let bundle = URL(fileURLWithPath: "/work/Two words.lungfishref")
    private let fields = ["--alignment-track", "reads", "--name", "Depth A", "--low", "3",
                          "--high", "9", "--separate-zero", "--low-length", "4",
                          "--reference", "r", "--start", "2", "--end", "8"]

    func testSaveCoverageRecordedCriteria() throws {
        let args = ["--bundle", bundle.path] + fields + ["--register", "--format", "json"]
        let recorded = InspectorViewController.saveCoverage(commandFor: args)
        let command = try RecordedCLICommand.parse(recorded, as: BAMCoverageRegions.self)
        XCTAssertEqual(command.bundle, bundle.path)
        XCTAssertEqual(command.name, "Depth A")
        XCTAssertEqual(command.alignmentTrack, "reads")
        XCTAssertEqual(command.low, 3)
        XCTAssertEqual(command.high, 9)
        XCTAssertTrue(command.separateZero)
        XCTAssertEqual(command.lowLength, 4)
        XCTAssertEqual(try command.settings().scope, "r:2-8")
        XCTAssertTrue(command.register)
        XCTAssertNil(command.output)
    }

    func testPreviewInvocationUsesTemporaryOutputOnlyForTheChild() throws {
        let output = URL(fileURLWithPath: "/work/Preview 1")
        let args = CoverageRegionPreview.run(argumentsFor: bundle, output: output, parameters: fields)
        let command = try RecordedCLICommand.parse(
            OperationCenter.buildCLICommand(subcommand: "bam coverage-regions", args: args),
            as: BAMCoverageRegions.self
        )
        XCTAssertFalse(command.register)
        XCTAssertEqual(command.output, output.path)
        XCTAssertEqual(command.bundle, bundle.path)
        XCTAssertEqual(try command.settings().scope, "r:2-8")
        XCTAssertEqual(command.lowLength, 4)
        XCTAssertTrue(command.separateZero)
    }

    func testArchiveRefreshCommandParses() throws {
        let target = URL(fileURLWithPath: "/work/Sample 1.lungfishfastq")
        let request = SRAArchiveSection.refresh(requestFor: "SRR123", bundle: target)
        let command = try RecordedCLICommand.parse(request.command, as: SRADownloadSubcommand.self)
        XCTAssertEqual(command.accession, "SRR123")
        XCTAssertEqual(command.refreshMetadata, target.path)
        XCTAssertEqual(try RecordedCLICommand.arguments(of: request.command), ["fetch", "sra", "download"] + request.arguments)
    }

    func testExportRecordedRowsAndFilter() throws {
        let filter = ReportTable.Filters(rules: [.init(column: "Name", comparison: .equals, value: "one two")])
        let json = String(decoding: try JSONEncoder().encode(filter), as: UTF8.self)
        let args = ["--input", "/work/Results A.tsv", "--output", "/work/Output 2", "--rows", "2-5,7",
                    "--filters-json", json, "--file-type", "csv", "--format", "json"]
        let recorded = ReportExportRunner.run(commandFor: args)
        let command = try RecordedCLICommand.parse(recorded, as: BundleExportReport.self)
        XCTAssertEqual(command.input, "/work/Results A.tsv")
        XCTAssertEqual(command.output, "/work/Output 2")
        XCTAssertEqual(command.fileType, "csv")
        XCTAssertEqual(command.rows, "2-5,7")
        XCTAssertEqual(command.filtersJson, json)
    }
}
