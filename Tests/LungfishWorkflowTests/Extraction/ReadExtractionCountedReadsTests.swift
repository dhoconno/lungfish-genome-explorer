// ReadExtractionCountedReadsTests.swift - A read-ID extraction runs when every source is reads built from sequence counts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W4-8 (backlog zero 2026-11-29), rulings FLUIDIGM-EXTRACT-REFUSED and FLUIDIGM-EXTRACT-REFUSAL-SCOPE (BIO-a L1).
// An extraction from reads built from sequence counts keeps their `u000001;size=N` names and their written `I` lines, so
// the child bundle, which no mark can sit on, is marked by its reads (`FASTQQualityScoreOrigin`) and reads "No quality
// scores". The extraction therefore runs when every source is counted reads, and still refuses when counted and measured
// reads mix (`ReadIDMatchingArgvTests`). The stand-in seqkit selects the records named in the ID file from the source, as
// `seqkit grep -f` does, so the bytes the tests compare are the bytes a run writes.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class ReadExtractionCountedReadsTests: XCTestCase {
    private var root: URL!

    /// Three records built from counts, as `CountedFASTQMaterializer` writes them.
    private static let countedRecords = [
        "@u000001;size=18\nACGTACGT\n+\nIIIIIIII\n",
        "@u000002;size=11\nTTGGCCAA\n+\nIIIIIIII\n",
        "@u000003;size=7\nCCCCAAAA\n+\nIIIIIIII\n",
    ].joined()

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "read-extraction-counted")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// Rows FLUIDIGM-EXTRACT-REFUSED and FLUIDIGM-EXTRACT-REFUSAL-SCOPE. The sources are all counted reads, so the
    /// extraction runs and writes a loose FASTQ of the selected records, byte for byte: the counted names and the written
    /// scores stay as the source holds them.
    func testAnIDExtractionFromCountedReadsRunsAndWritesTheSelectedRecordsUnchanged() async throws {
        let service = try standInService()
        let source = try makeBundle(named: "counted", records: Self.countedRecords)
        let config = ReadIDExtractionConfig(
            sourceFASTQs: [source], readIDs: ["u000001;size=18", "u000003;size=7"],
            outputDirectory: root.appendingPathComponent("out", isDirectory: true), outputBaseName: "picked"
        )

        let result = try await service.extractByReadIDs(config: config)

        XCTAssertEqual(result.readCount, 2)
        XCTAssertEqual(
            try lines(of: try XCTUnwrap(result.fastqURLs.first)),
            ["@u000001;size=18", "ACGTACGT", "+", "IIIIIIII", "@u000003;size=7", "CCCCAAAA", "+", "IIIIIIII"],
            "the child keeps the counted names and the written scores"
        )
    }

    /// Row FLUIDIGM-EXTRACT-REFUSED. The child bundle of the extraction holds the counted names and `I` lines, so the
    /// reader marks it by its reads, and every view that asks the reader shows no quality score for it.
    func testTheBundleOfACountedExtractionIsMarkedByItsReads() async throws {
        let service = try standInService()
        let source = try makeBundle(named: "counted", records: Self.countedRecords)
        let config = ReadIDExtractionConfig(
            sourceFASTQs: [source], readIDs: ["u000002;size=11"],
            outputDirectory: root.appendingPathComponent("out", isDirectory: true), outputBaseName: "picked"
        )

        let result = try await service.extractByReadIDs(config: config)
        let child = try await service.createBundle(
            from: result, sourceName: "counted", selectionDescription: "extract",
            metadata: ExtractionMetadata(sourceDescription: "counted", toolName: "extract reads"), in: root
        )

        let payload = child.appendingPathComponent(try XCTUnwrap(result.fastqURLs.first).lastPathComponent)
        XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: payload), "the child is marked by its reads")
        XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: child), "and so is its bundle")
    }

    /// The pin on every extraction that already ran. Reads whose scores were measured are written exactly as before, and
    /// the child is not marked.
    func testAnIDExtractionFromMeasuredReadsWritesTheSelectedRecordsUnchanged() async throws {
        let service = try standInService()
        let source = try makeBundle(named: "measured", records: "@r1\nACGTACGT\n+\n5555IIII\n@r2\nTTGGCCAA\n+\n##II55II\n")
        let config = ReadIDExtractionConfig(
            sourceFASTQs: [source], readIDs: ["r2"],
            outputDirectory: root.appendingPathComponent("out", isDirectory: true), outputBaseName: "picked"
        )

        let result = try await service.extractByReadIDs(config: config)

        XCTAssertEqual(try lines(of: try XCTUnwrap(result.fastqURLs.first)), ["@r2", "TTGGCCAA", "+", "##II55II"])
        let child = try await service.createBundle(
            from: result, sourceName: "measured", selectionDescription: "extract",
            metadata: ExtractionMetadata(sourceDescription: "measured", toolName: "extract reads"), in: root
        )
        let payload = child.appendingPathComponent(try XCTUnwrap(result.fastqURLs.first).lastPathComponent)
        XCTAssertFalse(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: payload), "measured reads stay unmarked")
    }

    /// Row FLUIDIGM-MAPPED-MIX-REFUSES-ALL. A mix of counted and measured sources is refused before any folder is made, and
    /// the words say that no read was extracted and name the measured source beside the counted bundle. The sentence that
    /// extracted reads would show their scores as measured is not true of a mix.
    func testTheRefusalOfMixedSourcesNamesTheMeasuredSources() async throws {
        let service = try standInService()
        let counted = try makeBundle(named: "counted", records: Self.countedRecords)
        let measured = try makeBundle(named: "measured", records: "@r1\nACGTACGT\n+\n5555IIII\n")
        let output = root.appendingPathComponent("out", isDirectory: true)
        let config = ReadIDExtractionConfig(
            sourceFASTQs: [counted, measured], readIDs: ["r1"], outputDirectory: output, outputBaseName: "picked"
        )

        var refusal: Error?
        do {
            _ = try await service.extractByReadIDs(config: config)
        } catch {
            refusal = error
        }

        let words = try XCTUnwrap((refusal as? LocalizedError)?.errorDescription, "the extraction of a mix refuses with words")
        XCTAssertTrue(words.contains("No read was extracted"), "the words say nothing was extracted: \(words)")
        XCTAssertTrue(words.contains("counted.lungfishfastq"), "the words name the counted bundle: \(words)")
        XCTAssertTrue(words.contains("measured.lungfishfastq"), "the words name the measured source: \(words)")
        XCTAssertFalse(words.contains("would show them as measured"), "a mix is not shown as measured: \(words)")
        XCTAssertTrue(words.contains("in separate runs"), "the words give a next step: \(words)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a refusal makes no folder")
    }

    /// W4-8 review SF2. Two bundles of one name in two folders, one of counted reads and one of measured reads, are two
    /// sources, so the mix is refused. Red when the sources are keyed by file name: the two then read as one counted bundle.
    func testSourcesFromTwoBundlesOfOneNameThatMixAreRefused() async throws {
        let service = try standInService()
        let counted = try makeBundle(named: "a/S01", records: Self.countedRecords)
        let measured = try makeBundle(named: "b/S01", records: "@r1\nACGTACGT\n+\n5555IIII\n")
        let config = ReadIDExtractionConfig(
            sourceFASTQs: [counted, measured], readIDs: ["r1"],
            outputDirectory: root.appendingPathComponent("out", isDirectory: true), outputBaseName: "picked"
        )

        var refusal: Error?
        do {
            _ = try await service.extractByReadIDs(config: config)
        } catch {
            refusal = error
        }

        let words = try XCTUnwrap((refusal as? LocalizedError)?.errorDescription, "the extraction of a mix refuses with words")
        XCTAssertTrue(words.contains("No read was extracted"), "the words say nothing was extracted: \(words)")
    }

    // MARK: - Fixtures

    /// The FASTQ of a `.lungfishfastq` bundle of `records`, `<name>.lungfishfastq/reads.fastq`.
    private func makeBundle(named name: String, records: String) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let reads = bundle.appendingPathComponent("reads.fastq")
        try records.write(to: reads, atomically: true, encoding: .utf8)
        return reads
    }

    private func lines(of url: URL) throws -> [String] {
        var lines: [String] = []
        try url.forEachLineAutoDecompressing { lines.append($0) }
        return lines
    }

    /// A service whose seqkit, under a home of its own, writes the records of the source that the ID file names, gzipped as
    /// `seqkit grep -f ids source -o output` does, and counts the records of a file for `stats`.
    private func standInService() throws -> ReadExtractionService {
        let home = root.appendingPathComponent("home", isDirectory: true)
        let bin = home.appendingPathComponent(".lungfish/conda/envs/seqkit/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = """
        #!/bin/bash
        if [ "$1" = "grep" ]; then
          /usr/bin/awk 'NR == FNR { want[$1] = 1; next } FNR % 4 == 1 { keep = (substr($1, 2) in want) } keep { print }' "$3" "$4" | /usr/bin/gzip -c > "$6"
          exit 0
        fi
        count=$(/usr/bin/gzip -dc "$3" | /usr/bin/awk 'END { print NR / 4 }')
        printf 'file\\tformat\\ttype\\tnum_seqs\\n%s\\tFASTQ\\tDNA\\t%s\\n' "$3" "$count"

        """
        let tool = bin.appendingPathComponent("seqkit")
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return ReadExtractionService(toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview))
    }
}
