// ImportRNASeqSampleNamesTests.swift - The sample ids of salmon folders that share a name, and the words of the single-cell import (backlog zero lane W11-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

/// RNASEQ-IMPORT-SAME-FOLDER-NAMES, RNASEQ-IMPORT-SC-WARNINGS-NOT-SHOWN and COUNT-OF-ONE-SC-IMPORT.
final class ImportRNASeqSampleNamesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "import-rnaseq-names") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// A copy of the fixture's first salmon folder at `path` under the scratch folder, with the folders above it made.
    private func salmonFolder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let run = try XCTUnwrap(RNASeqFixtures.salmonRunIDs.first)
        try FileManager.default.copyItem(at: try RNASeqFixtures.salmonRun(run), to: url)
        return url
    }

    private func plan(_ inputs: [URL], sheet: URL? = nil) -> ImportCommand.RNASeqSubcommand.Plan {
        .init(inputs: inputs, isTable: false, unit: .estimated, tx2gene: nil, sheet: sheet, name: "names", command: [], explicit: [:])
    }

    // MARK: - Salmon folders that share a last name (RNASEQ-IMPORT-SAME-FOLDER-NAMES)

    /// `S1/quant` and `S2/quant` share the name `quant`, so each is the sample of its parent folder's name. Today the
    /// import is refused as `The sample quant appears twice`.
    func testFoldersThatShareALastNameTakeTheirParentFoldersNames() throws {
        let folders = [try salmonFolder("S1/quant"), try salmonFolder("S2/quant")]
        let (request, _, summary) = try plan(folders).request()
        XCTAssertEqual(request.samples.map(\.id), ["S1", "S2"])
        XCTAssertEqual(Set(request.sourceFiles.compactMap(\.sample)), ["S1", "S2"])
        XCTAssertTrue(summary.hasPrefix("2 salmon folders and "), summary)
    }

    /// The folders that share no name keep their own: `A/quant` and `B/quant` give A and B, and `C` stays C.
    func testAFolderOfAnotherNameKeepsItsOwnName() throws {
        let folders = [try salmonFolder("A/quant"), try salmonFolder("B/quant"), try salmonFolder("C")]
        let (request, _, _) = try plan(folders).request()
        XCTAssertEqual(request.samples.map(\.id), ["A", "B", "C"])
    }

    /// The sheet matches the id so made: its `run` column names `S1` and `S2`, and its `sample` column renames them.
    func testTheSheetMatchesTheIDMadeFromTheParentFolder() throws {
        let folders = [try salmonFolder("S1/quant"), try salmonFolder("S2/quant")]
        let sheet = root.appendingPathComponent("samples.tsv")
        try "sample\trun\ntreated\tS1\nuntreated\tS2\n".write(to: sheet, atomically: true, encoding: .utf8)
        let (request, _, _) = try plan(folders, sheet: sheet).request()
        XCTAssertEqual(request.samples.map(\.id), ["treated", "untreated"])
        XCTAssertEqual(request.samples.map(\.runs), [["S1"], ["S2"]])
    }

    /// `X/A/quant` and `Y/A/quant` repeat the parent's name too, so the import is refused in words that name both paths
    /// and the id they would share.
    func testFoldersWhoseParentsShareANameAreRefusedNamingBothPaths() throws {
        let first = try salmonFolder("X/A/quant")
        let second = try salmonFolder("Y/A/quant")
        XCTAssertThrowsError(try plan([first, second]).request()) { error in
            let words = error.localizedDescription
            XCTAssertTrue(error is RNASeqImportError, "\(error)")
            XCTAssertTrue(words.contains(first.path), words)
            XCTAssertTrue(words.contains(second.path), words)
            XCTAssertTrue(words.contains("the sample A"), words)
        }
    }

    /// A folder named for another's parent repeats that id as well: `P/quant` is P, and so is the folder `elsewhere/P`.
    func testAFolderNamedForAnotherFoldersParentIsRefusedNamingBothPaths() throws {
        let first = try salmonFolder("P/quant")
        let second = try salmonFolder("Q/quant")
        let third = try salmonFolder("elsewhere/P")
        XCTAssertThrowsError(try plan([first, second, third]).request()) { error in
            let words = error.localizedDescription
            XCTAssertTrue(words.contains(first.path), words)
            XCTAssertTrue(words.contains(third.path), words)
            XCTAssertFalse(words.contains(second.path), "the folder that gives a sample of its own is not named: \(words)")
        }
    }

    /// One folder given twice is refused in the words it had before the parent-name rule, and not as two folders to rename.
    func testTheSameFolderGivenTwiceIsRefusedAsARepeatedSample() throws {
        let folder = try salmonFolder("S1/quant")
        XCTAssertThrowsError(try plan([folder, folder]).request()) { error in
            XCTAssertEqual(error.localizedDescription, "The sample quant appears twice. Each sample is one folder or one column.")
        }
    }

    // MARK: - The single-cell import's warnings (RNASEQ-IMPORT-SC-WARNINGS-NOT-SHOWN)

    /// A stand-in samtools in a scratch home, as `SingleCellNotHostSetTests` places it: the version, a header that holds the
    /// set's one record at its 10 bases, and two alignments of it with no CB or UB, so the BAM counts nothing.
    private func standInRunner(in folder: URL) throws -> NativeToolRunner {
        let home = folder.appendingPathComponent("home", isDirectory: true)
        let samtools = CoreToolLocator.managedExecutableURL(
            environment: "samtools", executableName: "samtools", homeDirectory: home, appIdentity: .current)
        try FileManager.default.createDirectory(at: samtools.deletingLastPathComponent(), withIntermediateDirectories: true)
        let alignment = { (name: String) in "\(name)\\t0\\tNC_045512.2\\t1\\t255\\t5M\\t*\\t0\\t0\\t*\\t*\\tNH:i:1" }
        let script = """
            #!/bin/sh
            case "$*" in
              *version*) echo "samtools 1.20"; exit 0 ;;
              "view -H "*) printf '@HD\\tVN:1.4\\tSO:coordinate\\n@SQ\\tSN:1\\tLN:5000\\n@SQ\\tSN:NC_045512.2\\tLN:10\\n' ;;
              "view "*" NC_045512.2") printf '\(alignment("r1"))\\n\(alignment("r2"))\\n' ;;
              *) echo "unexpected: $*" >&2; exit 2 ;;
            esac
            """
        try Data(script.utf8).write(to: samtools)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: samtools.path)
        return NativeToolRunner(toolsDirectory: nil, homeDirectory: home)
    }

    /// The warnings a not-host import of one library sends as events, with the library's raw matrix too small for an ambient
    /// pool and its BAM carrying no barcode tags. Today the import line holds both facts and no event carries either.
    func testAnImportWithNoAmbientPoolSendsWarningEventsThatNameTheLibrary() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let (set, outs, bam) = try ImportRNASeqCommandTests.writeNotHostInputs(in: scratch.root, notHost: true)
        let raw = outs.appendingPathComponent("raw_feature_bc_matrix", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        try Data("%%MatrixMarket matrix coordinate integer general\n1 3 3\n1 1 3\n1 2 6\n1 3 1\n".utf8)
            .write(to: raw.appendingPathComponent("matrix.mtx"))
        try Data("AAAC-1\nCCCG-1\nGGGT-1\n".utf8).write(to: raw.appendingPathComponent("barcodes.tsv"))
        let runner = try standInRunner(in: scratch.root)
        let plan = ImportCommand.RNASeqSubcommand.Plan(
            inputs: [outs], isTable: false, unit: .estimated, tx2gene: nil, sheet: nil, name: "lib1", command: [], explicit: [:],
            isSingleCell: true, referenceSet: set, notHostBAMs: [("lib1", bam)])
        let emitter = ImportCLIEventEmitter(enabled: true)

        let output = try await ImportStreamCapture.capture(in: scratch) {
            _ = try await plan.fullRequest(runner: runner, warn: { emitter.emitWarning($0) })
        }

        XCTAssertNil(output.thrown)
        let warnings = try output.standardOutput.compactMap { line -> String? in
            guard case let .log(.warning, message)? = try CLIEventLineDecoder().decodeLine(line)?.event else { return nil }
            return message
        }
        XCTAssertEqual(warnings.count, 2, "\(warnings)")
        XCTAssertEqual(warnings.first, "lib1: 2 cells not computed (3 barcodes, too few for an ambient pool)")
        XCTAssertEqual(
            warnings.last,
            "lib1 counted 0 alignments, left out 0 not at NH 1, 2 without a CB or UB and 0 barcodes not in the raw list, "
                + "so check the BAM's tags and barcodes")
    }

    // MARK: - A count of one in the single-cell import's words (COUNT-OF-ONE-SC-IMPORT)

    /// `ImportRNASeqSubcommand+SingleCell.swift:85`, one cell with no flag computed, then two.
    func testTheImportLineReadsRightForOneCellNotComputed() {
        let summary = ImportCommand.RNASeqSubcommand.Plan.notHostSummary
        XCTAssertEqual(summary(0, 1), ", 0 flagged above ambient, 1 cell not computed (no ambient pool or no rRNA mask)")
        XCTAssertEqual(summary(0, 2), ", 0 flagged above ambient, 2 cells not computed (no ambient pool or no rRNA mask)")
    }

    /// `ImportRNASeqSubcommand+SingleCell.swift:93`, a library that counted one alignment and has one barcode that the raw
    /// list lacks, then one that counted none and has two.
    func testTheImportLineReadsRightForOneBarcodeNotInTheRawList() {
        let raw = SingleCellRawMatrix(barcodes: SingleCellBarcodeTable(data: Data("AAAC\n".utf8)), totals: [1])
        func library(counted: Int, notInRaw: [String]) -> SingleCellNotHostSample {
            let tallies = Dictionary(uniqueKeysWithValues: notInRaw.map { ($0, SingleCellNotHostTally(genome: [], records: [])) })
            var sample = SingleCellNotHostPass.sample("GSM1", cells: [], raw: raw, pool: SingleCellAmbientPool(raw), tallies: tallies, extras: [])
            sample.alignmentsCounted = counted
            return sample
        }
        let note = ImportCommand.RNASeqSubcommand.Plan.notHostLeftOutNote
        XCTAssertEqual(
            note([library(counted: 1, notInRaw: ["TTTT"])]),
            "; GSM1 counted 1 alignment, left out 0 not at NH 1, 0 without a CB or UB and 1 barcode not in the raw list, "
                + "so check the BAM's tags and barcodes")
        XCTAssertEqual(
            note([library(counted: 0, notInRaw: ["TTTT", "GGGG"])]),
            "; GSM1 counted 0 alignments, left out 0 not at NH 1, 0 without a CB or UB and 2 barcodes not in the raw list, "
                + "so check the BAM's tags and barcodes")
    }

    /// `ImportRNASeqSubcommand+SingleCell.swift:118`, the summary of a Cell Ranger folder of one cell, which already
    /// reads `folder` for one folder.
    func testTheSummaryOfOneCellReadsInTheSingular() throws {
        let matrix = root.appendingPathComponent("lib1/outs/filtered_feature_bc_matrix", isDirectory: true)
        try FileManager.default.createDirectory(at: matrix, withIntermediateDirectories: true)
        let files = [
            "matrix.mtx": "%%MatrixMarket matrix coordinate integer general\n1 1 1\n1 1 5\n",
            "features.tsv": "ENSMMUG1\tACTB\tGene Expression\n", "barcodes.tsv": "AAAC-1\n",
        ]
        for (name, text) in files { try Data(text.utf8).write(to: matrix.appendingPathComponent(name)) }
        let outs = matrix.deletingLastPathComponent()
        let one = ImportCommand.RNASeqSubcommand.Plan(
            inputs: [outs], isTable: false, unit: .estimated, tx2gene: nil, sheet: nil, name: "one-cell", command: [], explicit: [:],
            isSingleCell: true)
        let summary = try one.request().2
        XCTAssertTrue(summary.hasSuffix(" folder and 1 cell"), summary)
    }
}
