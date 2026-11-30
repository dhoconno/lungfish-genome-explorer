// GroupedResultRowCommandTests.swift - Copy CLI Command of a grouped run gives one command for each input
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W13-2, row GROUPED-RESULT-WORDS (ruling UX-a). A grouped run of several inputs runs one plan for each
// input (`FASTQOperationPlanner`), but its Operations row began with one command that named the first input only, and a
// grouped row is never refined after the run (`FASTQOperationRowCommand`), so Copy CLI Command gave a command that leaves
// the other inputs out. The row now begins with one command for each input. The help page and the help summary of
// Output Strategy take the ruling's words.

import XCTest
@testable import LungfishApp
import LungfishIO
@testable import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class GroupedResultRowCommandTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "grouped-result-row-command")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// A reads bundle of one 60-base read in a project's Imports folder, as the sidebar hands it to the dialog.
    private func makeDataset(_ name: String) throws -> URL {
        let imports = root.appendingPathComponent("Project.lungfish/Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
        let bundle = try FASTQOperationTestHelper.makeBundle(named: name, in: imports)
        try FASTQOperationTestHelper.writeSyntheticFASTQ(to: bundle.fastqURL, readCount: 1, readLength: 60, idPrefix: name)
        return bundle.bundleURL
    }

    /// The command the row begins with, which a grouped row keeps, so it is what Copy CLI Command gives after the run.
    private func rowCommand(of request: FASTQOperationLaunchRequest) throws -> String {
        let reporter = RecordingOperationReporter()
        _ = try MainSplitViewController.beginFASTQLaunchRequestOperation(
            title: "FASTQ: \(request.operationDisplayTitle)",
            request: request,
            executionService: FASTQOperationExecutionService(),
            routeContext: nil,
            reporter: reporter
        ) { _ in }.requireStarted()
        return try XCTUnwrap(reporter.items.first?.cliCommand)
    }

    /// Base: one line, which named datasetA only.
    func testAGroupedLengthFilterOfTwoDatasetsGivesOneCommandForEachInput() throws {
        let (datasetA, datasetB) = (try makeDataset("datasetA"), try makeDataset("datasetB"))
        let request = FASTQOperationLaunchRequest.derivative(
            request: .lengthFilter(min: 1, max: nil), inputURLs: [datasetA, datasetB], outputMode: .groupedResult
        )

        let lines = try rowCommand(of: request).split(separator: "\n").map(String.init)

        XCTAssertEqual(lines.count, 2, "one command for each input: \(lines)")
        for (line, (named, other)) in zip(lines, [(datasetA, datasetB), (datasetB, datasetA)]) {
            XCTAssertTrue(line.hasPrefix("lungfish-cli fastq "), line)
            XCTAssertTrue(line.contains(named.path), "the line names \(named.lastPathComponent): \(line)")
            XCTAssertFalse(line.contains(other.path), "the line names only its own input: \(line)")
        }
    }

    /// The control: Per Input keeps the one command it begins with, which the run's manifests replace afterwards.
    func testAPerInputLengthFilterOfTwoDatasetsStillBeginsWithOneCommand() throws {
        let (datasetA, datasetB) = (try makeDataset("datasetA"), try makeDataset("datasetB"))
        let request = FASTQOperationLaunchRequest.derivative(
            request: .lengthFilter(min: 1, max: nil), inputURLs: [datasetA, datasetB], outputMode: .perInput
        )

        XCTAssertEqual(try rowCommand(of: request).split(separator: "\n").count, 1)
    }

    /// The ruling's words for the Output Strategy summary and the help page.
    func testTheHelpSaysWhatAGroupedResultDoes() throws {
        XCTAssertEqual(
            LungfishHelpContent.fastqOutputStrategy.summary,
            "Choose whether each input's output is its own result or all of them sit together in one result."
        )
        let page = try String(
            contentsOf: try XCTUnwrap(HelpResourceLocator.markdownURL(for: "reads-and-workflows")), encoding: .utf8
        )
        XCTAssertTrue(
            page.contains(
                "Grouped Result runs the operation on each input and keeps every input's output together in one result."
            ),
            "the help page says what Grouped Result does"
        )
        XCTAssertFalse(page.contains("combines compatible inputs"), "the help page no longer says the inputs combine")
    }
}
