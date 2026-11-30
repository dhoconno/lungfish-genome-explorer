// RNASeqExportCommandTests.swift - `lungfish-cli rnaseq export` (Phase 5.1 lane RS-HANDOFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The family's cases (`docs/contracts/SCOPE-AND-DELIVERY.md`, Tests per family). The recorded argv parses to equal options,
// a replay of the recorded command gives files of equal sha256 but the record, and a refusal writes nothing. The cancel
// case with a real SIGTERM is `RNASeqExportSIGTERMTests` of the continuation, and `RNASeqExportFolderTests` covers the
// cancel of the folder writer itself.

import ArgumentParser
import CryptoKit
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqExportCommandTests: XCTestCase {
    private var root: URL!
    private var analyses: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "rnaseq-export-cli")
        analyses = root.appendingPathComponent("Analyses", isDirectory: true)
        try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private static let salmonRoute = RNASeqResultManifest.Route(id: "salmon-reads", tool: "salmon", toolVersion: "2.11.0", settings: ["input": "reads"])
    private let salmon = RNASeqExportCommandTests.salmonRoute

    private func result(_ name: String, route: RNASeqResultManifest.Route, samples: [String], groups: [String: String] = [:]) throws -> URL {
        try Self.makeResult(name, route: route, samples: samples, groups: groups, in: root)
    }

    /// A result of three host genes made by RS-KIND's writer under `root/Analyses`, which the transcript capture and
    /// the SIGTERM test share.
    static func makeResult(
        _ name: String, route: RNASeqResultManifest.Route = salmonRoute, samples: [String], groups: [String: String] = [:], in root: URL
    ) throws -> URL {
        let set = RNASeqResultManifest.ReferenceSet(id: "human-lge-1", layout: .lge)
        let analyses = root.appendingPathComponent("Analyses", isDirectory: true)
        try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
        let genes = ["G1", "G2", "G3"]
        let scratch = root.appendingPathComponent("inputs-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let geneFile = scratch.appendingPathComponent("genes.tsv")
        let text = "gene_id\tname\tbiotype\tcontig\tlength\tnot_host\tmask\tunreliable\n" + genes.map { "\($0)\t\($0)\tprotein_coding\tchr1\t900\tfalse\t\t\n" }.joined()
        try text.write(to: geneFile, atomically: true, encoding: .utf8)
        let rows = genes.enumerated().map { gene, id in RNASeqCountTable.Row(id: id, counts: samples.indices.map { Double(20 * (gene + 1) + $0) }) }
        let request = RNASeqResultWriter.Request(
            name: name, modality: .bulk, origin: .init(kind: .quantified), route: route, referenceSet: set,
            samples: samples.map { RNASeqSampleRecord(id: $0, group: groups[$0], runs: [$0]) },
            genes: .referenceSetTable(url: geneFile, keeping: genes),
            counts: [.init(rows: .gene, column: .default, unit: .estimated, table: RNASeqCountTable(sampleIDs: samples, rows: rows))],
            sourceFiles: [], notHost: [])
        let url = analyses.appendingPathComponent("\(name).lungfishrnaseq", isDirectory: true)
        let envelope = ProvenanceEnvelope(workflowName: "RNA-seq quantification", toolName: "lungfish-cli", toolVersion: "test")
        try RNASeqResultWriter(provenanceWriter: ProvenanceWriter(signingProvider: nil)).write(request, to: url, envelope: envelope)
        return url
    }

    private func arguments(_ results: [URL], output: URL, extra: [String] = []) -> [String] {
        results.map(\.path) + ["--output", output.path] + extra + ["--quiet"]
    }

    private func hashes(_ folder: URL) throws -> [String: String] {
        var all: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name != ".lungfish-provenance.json" {
            all[name] = SHA256.hash(data: try Data(contentsOf: folder.appendingPathComponent(name))).map { String(format: "%02x", $0) }.joined()
        }
        return all
    }

    private func twoResults() throws -> [URL] {
        [try result("a", route: salmon, samples: ["S1", "S2"], groups: ["S1": "TB", "S2": "HIV"]),
         try result("b", route: salmon, samples: ["S3", "S4"], groups: ["S3": "TB", "S4": "HIV"])]
    }

    private let extra = ["--design", "group", "--contrast", "group:TB:HIV", "--padj-cutoff", "0.05", "--lfc-bar", "1.4"]

    func testTheRecordedArgvParsesToEqualOptions() async throws {
        let out = root.appendingPathComponent("export1", isDirectory: true)
        let command = try RNASeqExportSubcommand.parse(arguments(try twoResults(), output: out, extra: extra))
        try await command.run()
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: out))
        XCTAssertEqual(Array(record.argv.prefix(3)), ["lungfish-cli", "rnaseq", "export"])
        let reparsed = try RNASeqExportSubcommand.parse(Array(record.argv.dropFirst(3)))
        XCTAssertEqual(reparsed.canonicalArgv(), record.argv)
        XCTAssertEqual(reparsed.settings(), command.settings())
    }

    func testAReplayOfTheRecordedCommandGivesFilesOfEqualSha256ButTheRecord() async throws {
        let first = root.appendingPathComponent("export1", isDirectory: true)
        let second = root.appendingPathComponent("export2", isDirectory: true)
        try await RNASeqExportSubcommand.parse(arguments(try twoResults(), output: first, extra: extra)).run()
        var argv = Array(try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: first)).argv.dropFirst(3))
        argv[try XCTUnwrap(argv.firstIndex(of: "--output")) + 1] = second.path
        try await RNASeqExportSubcommand.parse(argv + ["--quiet"]).run()
        XCTAssertEqual(try hashes(second), try hashes(first))
        XCTAssertFalse(try hashes(first).isEmpty)
    }

    func testAMixOfRoutesExitsWithTheInputCodeAndWritesNothing() async throws {
        let other = RNASeqResultManifest.Route(id: "star-salmon", tool: "salmon", toolVersion: "2.11.0", settings: ["flag": "-a"])
        let a = try result("a", route: salmon, samples: ["S1", "S2"])
        let c = try result("c", route: other, samples: ["U1", "U2", "U3"])
        let out = root.appendingPathComponent("export1", isDirectory: true)
        do {
            try await RNASeqExportSubcommand.parse(arguments([a, c], output: out)).run()
            XCTFail("a table of two routes was exported")
        } catch let code as ExitCode {
            XCTAssertEqual(code, CLIExitCode.inputError.exitCode)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".") }, [])
    }

    /// The same call parses with no flag, so each throw below is the unknown flag, never the missing result path (SWIFT S-1).
    func testNoFlagOverridesTheRefusal() throws {
        let a = try result("a", route: salmon, samples: ["S1", "S2"])
        let out = root.appendingPathComponent("export1", isDirectory: true)
        XCTAssertNoThrow(try RNASeqExportSubcommand.parse(arguments([a], output: out)), "the same call parses with no flag")
        for flag in ["--allow-mixed-routes", "--force", "--ignore-route"] {
            XCTAssertThrowsError(try RNASeqExportSubcommand.parse(arguments([a], output: out, extra: [flag])), flag)
        }
    }

    /// A contrast is three parts, FACTOR, NUMERATOR and DENOMINATOR, and none of them is empty (BIO-EXPORT-EMPTY-PART). The CLI used to
    /// count only the parts that hold text, so `group::TB:HIV` exited 0 and wrote `c("group", "", "TB")` into both R scripts, no level
    /// that any of the tools can fit. Each refusal names `--contrast`. The same call parses with the good contrast, so each throw is
    /// the contrast and not a missing result path.
    func testAContrastOfThreePartsWithNoneEmptyIsTheOnlyOneAccepted() throws {
        let a = try result("a", route: salmon, samples: ["S1", "S2"])
        let out = root.appendingPathComponent("export1", isDirectory: true)
        let good = try RNASeqExportSubcommand.parse(arguments([a], output: out, extra: ["--contrast", "group:TB:HIV"]))
        let contrast = try XCTUnwrap(good.settings().contrasts.first)
        XCTAssertEqual([contrast.factor, contrast.numerator, contrast.denominator], ["group", "TB", "HIV"])
        XCTAssertEqual(good.settings().contrasts.count, 1)
        for words in [
            "group::TB:HIV", "group:TB::HIV", ":group:TB:HIV", "group:TB:HIV:", "group:TB:HIV::", "group:::TB:HIV",
            "group:TB:", ":TB:HIV", "group::TB", "group:TB:HIV:ctl", "TB:HIV", "TB",
        ] {
            XCTAssertThrowsError(
                try RNASeqExportSubcommand.parse(arguments([a], output: out, extra: ["--contrast", words])), words
            ) { error in
                let message = RNASeqExportSubcommand.message(for: error)
                XCTAssertTrue(message.contains("--contrast \(words) is not FACTOR:NUMERATOR:DENOMINATOR"), "\(words): \(message)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "a refused contrast writes nothing")
    }

    /// RNASEQ-EXPORT-NEGATIVE-BAR-PARSER-WORDS. `-1` looked like a flag to the parser, so a negative bar or cutoff was refused in the
    /// parser's words for a missing value and never reached `validate()` and its own sentence. Both options take the next input as
    /// the value. The same call parses with a good value, so each throw is the negative one.
    func testANegativeBarOrCutoffIsRefusedInLungfishsWords() throws {
        let a = try result("a", route: salmon, samples: ["S1", "S2"])
        let out = root.appendingPathComponent("export1", isDirectory: true)
        XCTAssertNoThrow(try RNASeqExportSubcommand.parse(arguments([a], output: out, extra: ["--lfc-bar", "1", "--padj-cutoff", "0.5"])))
        let bar = "--lfc-bar is a log2 fold change of 0 or more"
        let cutoff = "--padj-cutoff is a fraction above 0 and at most 1"
        for (flag, value, words) in [("--lfc-bar", "-1", bar), ("--lfc-bar", "-0.5", bar), ("--padj-cutoff", "-1", cutoff), ("--padj-cutoff", "-0.05", cutoff)] {
            XCTAssertThrowsError(try RNASeqExportSubcommand.parse(arguments([a], output: out, extra: [flag, value])), "\(flag) \(value)") { error in
                let message = RNASeqExportSubcommand.message(for: error)
                XCTAssertTrue(message.contains(words), "\(flag) \(value): \(message)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "a refused bar writes nothing")
    }

    /// The same row. A bar of `-0` is the bar of 0, since a bar of 0 passes every gene with a fold change and so does `-0`, and the
    /// record and both scripts write it as 0 and not as `-0.0`.
    func testAFoldChangeBarOfNegativeZeroIsHeldAndWrittenAsZero() async throws {
        let out = root.appendingPathComponent("export1", isDirectory: true)
        let command = try RNASeqExportSubcommand.parse(
            arguments(try twoResults(), output: out, extra: ["--design", "group", "--contrast", "group:TB:HIV", "--lfc-bar", "-0"]))
        XCTAssertEqual(command.settings().lfcBar, 0)
        XCTAssertEqual(command.settings().lfcBar?.sign, .plus, "-0 is held as 0")
        try await command.run()
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: out))
        XCTAssertEqual(record.options.resolvedDefaults["lfcBar"], .string("0.0"), "the record holds lfcBar as 0")
        XCTAssertEqual(record.argv[try XCTUnwrap(record.argv.firstIndex(of: "--lfc-bar")) + 1], "0.0", "the recorded command names the bar as 0")
        for script in ["deseq2.R", "edger-limma-dream.R"] {
            let text = try String(contentsOf: out.appendingPathComponent(script), encoding: .utf8)
            XCTAssertTrue(text.contains("lfc_bar <- 0.0"), "\(script) writes the bar as 0")
            XCTAssertFalse(text.contains("lfc_bar <- -0"), "\(script) never writes the bar as -0")
        }
    }

    /// RNASEQ-EXPORT-LEAF-INPUT-EDGES. A sheet that cannot be read, or that is not UTF-8 text, is the person's input, so it exits 3 as
    /// a refusal and not 64 as a failure, and writes nothing. A sheet that starts with a UTF-8 byte order mark, as Excel saves it,
    /// reads as the same sheet without one. That part passed at the base too, so it pins the row's third edge.
    func testAnUnreadableOrNonUTF8SheetIsARefusalAndASheetWithAByteOrderMarkReads() async throws {
        let results = try twoResults()
        let binary = root.appendingPathComponent("binary.tsv")
        try Data([0xFF, 0xFE, 0x73, 0x00, 0x80, 0x0A]).write(to: binary)
        let missing = root.appendingPathComponent("missing.tsv")
        for (sheet, needle) in [(binary, "binary.tsv could not be read, because it is not UTF-8 text"), (missing, "missing.tsv could not be read")] {
            XCTAssertThrowsError(try RNASeqExportSheet.read(sheet)) { error in
                XCTAssertTrue(error is RNASeqExportRefusal, "\(sheet.lastPathComponent): \(error)")
                XCTAssertTrue(error.localizedDescription.contains(needle), error.localizedDescription)
            }
            let out = root.appendingPathComponent("export-\(sheet.lastPathComponent)", isDirectory: true)
            do {
                try await RNASeqExportSubcommand.parse(arguments(results, output: out, extra: extra + ["--sample-sheet", sheet.path])).run()
                XCTFail("\(sheet.lastPathComponent) was exported")
            } catch let code as ExitCode {
                XCTAssertEqual(code, CLIExitCode.inputError.exitCode, sheet.lastPathComponent)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), sheet.lastPathComponent)
        }
        let marked = root.appendingPathComponent("marked.tsv")
        try (Data([0xEF, 0xBB, 0xBF]) + Data("sample\tday\nS1\tD3\nS2\tD5\nS3\tD3\nS4\tD5\n".utf8)).write(to: marked)
        let out = root.appendingPathComponent("export-marked", isDirectory: true)
        try await RNASeqExportSubcommand.parse(arguments(results, output: out, extra: extra + ["--sample-sheet", marked.path])).run()
        let header = try String(contentsOf: out.appendingPathComponent("samples.tsv"), encoding: .utf8).prefix { $0 != "\n" }
        XCTAssertTrue(header.split(separator: "\t").contains("day"), String(header))
    }

    /// Every file under `folder` by its path inside it and its sha256, the record left out (Phase 5.2 lane RS-SC-HANDOFF).
    private func treeHashes(_ folder: URL) throws -> [String: String] {
        var all: [String: String] = [:]
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]))
        for case let url as URL in walker where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            let name = String(url.standardizedFileURL.path.dropFirst(folder.standardizedFileURL.path.count + 1))
            if name != ".lungfish-provenance.json" { all[name] = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined() }
        }
        return all
    }

    func testASingleCellExportParsesItsRecordedArgvAndReplaysToEqualFiles() async throws {
        let result = try RNASeqPseudobulkCommandTests.makeSingleCellResult(in: root)
        let first = root.appendingPathComponent("cells1", isDirectory: true)
        let second = root.appendingPathComponent("cells2", isDirectory: true)
        try await RNASeqExportSubcommand.parse(arguments([result], output: first)).run()
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: first))
        XCTAssertEqual(Array(record.argv.prefix(3)), ["lungfish-cli", "rnaseq", "export"])
        XCTAssertEqual(try RNASeqExportSubcommand.parse(Array(record.argv.dropFirst(3))).canonicalArgv(), record.argv)
        var argv = Array(record.argv.dropFirst(3))
        argv[try XCTUnwrap(argv.firstIndex(of: "--output")) + 1] = second.path
        try await RNASeqExportSubcommand.parse(argv + ["--quiet"]).run()
        XCTAssertEqual(try treeHashes(second), try treeHashes(first))
        XCTAssertEqual(try treeHashes(first).count, 7, "genes.tsv, samples.tsv, seurat.R, scanpy.py and the three files of the matrix")
    }

    func testAFlagThatDoesNothingOnASingleCellExportExitsWithTheInputCodeAndWritesNothing() async throws {
        let result = try RNASeqPseudobulkCommandTests.makeSingleCellResult(in: root)
        let out = root.appendingPathComponent("cells1", isDirectory: true)
        do {
            try await RNASeqExportSubcommand.parse(arguments([result], output: out, extra: ["--design", "group"])).run()
            XCTFail("a flag that does nothing was accepted")
        } catch let code as ExitCode {
            XCTAssertEqual(code, CLIExitCode.inputError.exitCode)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".") }, [])
    }
}
