// RNASeqQualitySubcommandTests.swift - `lungfish-cli rnaseq quality` (5.4 lane RS-BULK-VIEW M1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The leaf writes nothing, so its family's cases are the argv round trip, the two refusals in their words and a run that
// leaves the result's files as they were. The numbers themselves are `RNASeqQualitySummaryTests` in Workflow.

import ArgumentParser
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqQualitySubcommandTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-quality-cli") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func bulk() throws -> URL { try RNASeqExportCommandTests.makeResult("bulk", samples: ["S1", "S2", "S3"], in: root) }

    /// Every file of the folder with its bytes, to show a run wrote nothing.
    private func files(_ folder: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]))
        for case let url as URL in enumerator where (try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            out[String(url.path.dropFirst(folder.path.count))] = try Data(contentsOf: url)
        }
        return out
    }

    func testTheArgvRoundTripsAndEachTablePrintsTheWorkflowCells() async throws {
        let result = try bulk()
        for table in ["samples", "correlation"] {
            let command = try RNASeqQualitySubcommand.parse([result.path, "--table", table, "--format", "json"])
            let argv = command.canonicalArgv()
            XCTAssertEqual(Array(argv.prefix(3)), ["lungfish-cli", "rnaseq", "quality"])
            let reparsed = try RNASeqQualitySubcommand.parse(Array(argv.dropFirst(3)))
            XCTAssertEqual(reparsed.canonicalArgv(), argv, table)
            let document = try JSONDecoder().decode(RNASeqQualityDocument.self, from: Data(try command.render().utf8))
            let expected = table == "samples"
                ? try RNASeqQualitySummary.read(resultAt: result).document() : try RNASeqSampleCorrelation.read(resultAt: result).document()
            XCTAssertEqual(document, expected, table)
            XCTAssertEqual(document.table, table)
        }
        let tsv = try RNASeqQualitySubcommand.parse([result.path, "--format", "tsv"]).render()
        XCTAssertEqual(tsv.split(separator: "\n").first.map(String.init), RNASeqQualitySummary.columns.joined(separator: "\t"))
        XCTAssertEqual(tsv.split(separator: "\n").count, 4, "a header and one line for each of three samples")
        let text = try RNASeqQualitySubcommand.parse([result.path, "--table", "correlation"]).render()
        XCTAssertTrue(
            text.hasPrefix("Sample correlation of bulk: Pearson r of log2(CPM + 1) over 3 features of counts/genes.counts.tsv that the manifest does not list under notHost"),
            text)
    }

    /// The help says what the leaf does: the globin share is never a number yet, and an import has no notion of host genes.
    func testTheHelpSaysTheGlobinShareReadsNotRecordedAndNamesTheCorrelationFeaturesByNotHost() {
        let discussion = RNASeqQualitySubcommand.configuration.discussion
        XCTAssertTrue(discussion.contains("The globin share reads Not recorded, since LGE names no globin genes yet."), discussion)
        XCTAssertTrue(discussion.contains("on the features that the manifest does not list under notHost"), discussion)
        XCTAssertTrue(discussion.contains("and the shares on annotated rRNA genes and not-host features."), discussion)
        XCTAssertFalse(discussion.contains("host genes only"), discussion)
        XCTAssertFalse(discussion.contains("not-host features and globin genes"), discussion)
    }

    func testARunWritesNothingIntoTheResult() async throws {
        let result = try bulk()
        let before = try files(root)
        try await RNASeqQualitySubcommand.parse([result.path, "--table", "correlation", "--format", "tsv"]).run()
        try await RNASeqQualitySubcommand.parse([result.path]).run()
        XCTAssertEqual(try files(root), before)
    }

    func testASingleCellResultIsRefusedInWordsThatNameCellsSqlite() async throws {
        let result = try RNASeqPseudobulkCommandTests.makeSingleCellResult(in: root)
        XCTAssertThrowsError(try RNASeqQualitySubcommand.parse([result.path]).render()) { error in
            XCTAssertEqual(
                (error as? LocalizedError)?.errorDescription,
                "cells.lungfishrnaseq is a single-cell result, whose numbers for each cell are in its cells.sqlite. "
                    + "rnaseq quality reads the count table of a bulk result. Run rnaseq pseudobulk to sum its cells into a bulk result.")
        }
        do {
            try await RNASeqQualitySubcommand.parse([result.path]).run()
            XCTFail("a single-cell result was read")
        } catch let code as ExitCode {
            XCTAssertEqual(code, CLIExitCode.inputError.exitCode)
        }
    }

    /// RNASEQ-BULK-MODEL-ERROR-NO-STEP. A table that does not read, listed under its own sha256 so the checks pass, is refused
    /// in the words of the result view, which end with the step and a period, so the app and the CLI say the same.
    func testAFileErrorIsRefusedInWordsThatEndWithTheStepAndAPeriod() async throws {
        let result = try bulk()
        let manifestURL = RNASeqResultBundle.manifestURL(in: result)
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        var entry = try XCTUnwrap(manifest["genes"] as? [String: Any])
        let path = try XCTUnwrap(entry["path"] as? String)
        let genes = result.appendingPathComponent(path)
        try Data("gene_id\tlength\nG1\t12.5\n".utf8).write(to: genes)
        entry["sha256"] = try RNASeqResultBundle.sha256Hex(fileAt: genes)
        manifest["genes"] = entry
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        XCTAssertThrowsError(try RNASeqQualitySubcommand.parse([result.path]).render()) { error in
            XCTAssertEqual(
                (error as? LocalizedError)?.errorDescription,
                "bulk.lungfishrnaseq cannot be read. The RNA-seq result's table \(path) is not valid: line 2 holds \"12.5\" in length, "
                    + "which is not a whole number. The file may have changed after LGE wrote it. Import or run the result again.")
        }
        do {
            try await RNASeqQualitySubcommand.parse([result.path]).run()
            XCTFail("a table that does not read was printed")
        } catch let code as ExitCode {
            XCTAssertEqual(code, CLIExitCode.inputError.exitCode)
        }
    }

    /// An error with no step keeps its words, which already end in a period.
    func testAFileErrorWithNoStepKeepsItsWords() throws {
        let result = try bulk()
        try FileManager.default.removeItem(at: RNASeqResultBundle.manifestURL(in: result))
        XCTAssertThrowsError(try RNASeqQualitySubcommand.parse([result.path]).render()) { error in
            XCTAssertEqual(
                (error as? LocalizedError)?.errorDescription,
                "bulk.lungfishrnaseq cannot be read. The RNA-seq result has no readable manifest.")
        }
    }

    func testAResultWhoseFileDiffersFromTheManifestIsRefusedInWordsThatNameTheFile() async throws {
        let result = try bulk()
        let counts = result.appendingPathComponent("counts/genes.counts.tsv")
        let handle = try FileHandle(forWritingTo: counts)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("G4\t1\t2\t3\n".utf8))
        try handle.close()
        XCTAssertThrowsError(try RNASeqQualitySubcommand.parse([result.path, "--table", "correlation"]).render()) { error in
            XCTAssertEqual(
                (error as? LocalizedError)?.errorDescription,
                "The RNA-seq result bulk.lungfishrnaseq changed after LGE wrote it. Its file counts/genes.counts.tsv no longer matches "
                    + "the sha256 the result lists, so its numbers are not the ones LGE recorded. "
                    + "Restore the file from a copy, or import or count the data again.")
        }
        do {
            try await RNASeqQualitySubcommand.parse([result.path]).run()
            XCTFail("a changed result was read")
        } catch let code as ExitCode {
            XCTAssertEqual(code, CLIExitCode.inputError.exitCode)
        }
    }
}
