// BundleExtractAnnotationsBasesBlocksAndPartsTests.swift - Lane X2-4, three rows of `bundle extract-annotations`
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-ANNOTATIONS-MINUS-IUPAC-TO-N, EXTRACT-ANNOTATIONS-NEGATIVE-BLOCK-TRAP and
// EXTRACT-ANNOTATIONS-CLI-GTF-PARTS-NO-WORD (backlog-zero 2026-11-29, lane X2-4).

import ArgumentParser
import SQLite3
import XCTest
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

final class BundleExtractAnnotationsBasesBlocksAndPartsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtractAnnotationsBasesBlocksParts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - EXTRACT-ANNOTATIONS-MINUS-IUPAC-TO-N

    /// A minus-strand feature writes the bases the window gives, `TranslationEngine.reverseComplement`, for every
    /// IUPAC code and keeps case. The command wrote an upper-case `N` for each code it did not list and for a lower-case
    /// `n`. The + strand feature over the same bases is the control, so a builder that changed case would show there.
    func testAMinusStrandFeatureKeepsEveryBaseCodeAsTheWindowDoes() async throws {
        let bases = "ACGTRYKMBDHVNacgtn"
        let source = try makeBundle(sequence: "CCCCC" + bases + "CCCCC", rows: [
            ["chr1", "5", "23", "plusGene", "0", "+", "5", "23", "0", "1", "18,", "0,", "gene", "ID=plusGene"],
            ["chr1", "5", "23", "minusGene", "0", "-", "5", "23", "0", "1", "18,", "0,", "gene", "ID=minusGene"],
        ])
        let output = root.appendingPathComponent("genes.lungfishref", isDirectory: true)

        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "gene",
            "--output-bundle", output.path, "--quiet",
        ])
        try await command.run()

        let extracted = try await ReferenceBundle(url: output)
        let plus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "plusGene", start: 0, end: 18))
        XCTAssertEqual(plus, bases, "the + strand feature is the bases as stored")
        let minus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "minusGene", start: 0, end: 18))
        XCTAssertEqual(minus, TranslationEngine.reverseComplement(bases), "the - strand feature is the window's bases")
        // R pairs with Y, K with M, B with V, D with H, N stays N, and case is kept.
        XCTAssertEqual(minus, "nacgtNBDHVKMRYACGT")
    }

    // MARK: - EXTRACT-ANNOTATIONS-NEGATIVE-BLOCK-TRAP

    /// A hand-made BED12 row can store a block with a negative size. The command stopped the process on a precondition.
    /// It now refuses the feature in words that name it and its block, exits non-zero and writes no bundle.
    func testABlockWithANegativeSizeIsRefusedByName() async throws {
        try await assertTheBadBlockIsRefused(sizes: "100,-50", starts: "0,200", blockWords: "start 200 and size -50")
    }

    /// The same for a negative start, a block that would begin before the chromosome.
    func testABlockWithANegativeStartIsRefusedByName() async throws {
        try await assertTheBadBlockIsRefused(sizes: "100,100", starts: "0,-200", blockWords: "start -200 and size 100")
    }

    private func assertTheBadBlockIsRefused(
        sizes: String, starts: String, blockWords: String, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        // The import refuses a block that starts below 0 or has a size below 0 (ANNOTATION-RECORD-NEGATIVE-SPAN-TRAP), so the row is
        // imported with good blocks and its block lists are rewritten in the database, the way a track attached before that fix holds it.
        let source = try makeBundle(sequence: String(repeating: "A", count: 500), rows: [
            ["chr1", "100", "400", "goodGene", "0", "+", "100", "400", "0", "1", "300,", "0,", "gene", "ID=goodGene"],
            ["chr1", "100", "400", "badGene", "0", "+", "100", "400", "0", "2", "100,100", "0,200", "gene", "ID=badGene"],
        ])
        try storeBlocks(sizes: sizes, starts: starts, ofFeature: "badGene", in: source.appendingPathComponent("annotations/genes.db"))
        let output = root.appendingPathComponent("genes.lungfishref", isDirectory: true)
        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "gene",
            "--output-bundle", output.path, "--quiet",
        ])

        var thrown: Error?
        let printed = try await captureStandardOutput {
            do { try await command.run() } catch { thrown = error }
        }

        let exit = try XCTUnwrap(thrown as? ExitCode, "the command exits with a code and does not stop", file: file, line: line)
        XCTAssertNotEqual(exit.rawValue, 0, file: file, line: line)
        XCTAssertTrue(printed.contains("Cannot extract badGene on chr1."), printed, file: file, line: line)
        XCTAssertTrue(printed.contains("Its block 2 has a negative start or size (\(blockWords), counted from the feature's start)."), printed, file: file, line: line)
        XCTAssertFalse(printed.contains("goodGene"), "only the feature with the bad block is named", file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "no bundle is written", file: file, line: line)
    }

    /// Rewrites the block lists of one stored row, so the database holds a row that an import from before the refusal stored.
    private func storeBlocks(
        sizes: String, starts: String, ofFeature name: String, in database: URL, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &connection), SQLITE_OK, file: file, line: line)
        defer { sqlite3_close(connection) }
        let update = "UPDATE annotations SET block_sizes = '\(sizes)', block_starts = '\(starts)' WHERE name = '\(name)'"
        XCTAssertEqual(sqlite3_exec(connection, update, nil, nil, nil), SQLITE_OK, file: file, line: line)
        XCTAssertEqual(sqlite3_changes(connection), 1, "one row holds the bad blocks", file: file, line: line)
    }

    // MARK: - EXTRACT-ANNOTATIONS-CLI-GTF-PARTS-NO-WORD

    /// The window's sentence for a CDS that an older GTF import stored as one row a part, on the extraction route.
    private static let cdsPartsSentence = "This CDS is one of several parts in a GTF track that an older version stored separately, so this sequence is only part of it. Attach the GTF file again to join the parts, remove the old track, then extract it again."

    /// A bundle built before the GTF-SPLICE fix keeps a CDS as one row a part, each with the `transcript_id`. The window says
    /// so when one is extracted. The command wrote each part as a record with no word. It now prints the window's sentence
    /// once, however many parts there are, as a Note on standard error, and writes the records as before.
    func testACDSStoredInPartsPrintsTheWindowsSentenceOnceAsANote() async throws {
        let source = try makeBundle(sequence: String(repeating: "A", count: 500), rows: [
            ["chr1", "100", "200", "cdsPart1", "0", "+", "100", "200", "0", "1", "100,", "0,", "CDS", "ID=cdsPart1;transcript_id=tx1"],
            ["chr1", "250", "300", "cdsPart2", "0", "+", "250", "300", "0", "1", "50,", "0,", "CDS", "ID=cdsPart2;transcript_id=tx1"],
            ["chr1", "350", "400", "cdsPart3", "0", "+", "350", "400", "0", "1", "50,", "0,", "CDS", "ID=cdsPart3;transcript_id=tx1"],
        ])
        let output = root.appendingPathComponent("cds.lungfishref", isDirectory: true)
        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "CDS",
            "--output-bundle", output.path, "--quiet",
        ])

        let said = try await captureStandardError { try await command.run() }

        // The Note counts the part records (EXTRACT-ANNOTATIONS-PARTS-NOTE-THIN, lane W3A-10).
        XCTAssertEqual(notes(in: said), ["Note: \(Self.cdsPartsSentence) This applies to 3 of the 3 extracted records."], said)
        let extracted = try await ReferenceBundle(url: output)
        let names = try XCTUnwrap(extracted.manifest.genome?.chromosomes).map(\.name).sorted()
        XCTAssertEqual(names, ["cdsPart1", "cdsPart2", "cdsPart3"], "each part is still written as its own record")
    }

    /// A CDS joined in one row of two blocks, as a current import writes it, has no parts to name, so no Note goes out.
    func testAJoinedCDSPrintsNoNote() async throws {
        let source = try makeBundle(sequence: String(repeating: "A", count: 500), rows: [
            ["chr1", "100", "400", "joinedCDS", "0", "+", "100", "400", "0", "2", "100,100", "0,200", "CDS", "ID=joinedCDS;transcript_id=tx1"],
        ])
        let output = root.appendingPathComponent("joined.lungfishref", isDirectory: true)
        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "CDS",
            "--output-bundle", output.path, "--quiet",
        ])

        let said = try await captureStandardError { try await command.run() }

        XCTAssertEqual(notes(in: said), [], said)
    }

    private func notes(in standardError: String) -> [String] {
        standardError.split(separator: "\n").map(String.init).filter { $0.hasPrefix("Note: ") }
    }

    /// Runs `operation` with standard error pointed at a file and returns what it wrote.
    private func captureStandardError(_ operation: () async throws -> Void) async throws -> String {
        let errorFile = root.appendingPathComponent("stderr-\(UUID().uuidString).txt")
        let descriptor = open(errorFile.path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let saved = dup(STDERR_FILENO)
        dup2(descriptor, STDERR_FILENO)
        close(descriptor)
        defer {
            dup2(saved, STDERR_FILENO)
            close(saved)
        }
        try await operation()
        return (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
    }

    // MARK: - Fixtures

    /// `source.lungfishref`: one chromosome `chr1` of `sequence` and a track `genes` built from the BED12 `rows`
    /// (14 tab-separated columns, the last two the type and the attributes).
    private func makeBundle(sequence: String, rows: [[String]]) throws -> URL {
        let bundleURL = root.appendingPathComponent("source.lungfishref", isDirectory: true)
        let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genomeDir, withIntermediateDirectories: true)
        try ">chr1\n\(sequence)\n".write(to: genomeDir.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        let offset = ">chr1\n".utf8.count
        try "chr1\t\(sequence.count)\t\(offset)\t\(sequence.count)\t\(sequence.count + 1)\n"
            .write(to: genomeDir.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            formatVersion: "1.0",
            name: "Source Reference",
            identifier: "org.lungfish.tests.extract-annotations-bases-blocks-parts",
            source: SourceInfo(organism: "Test organism", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(sequence.count),
                chromosomes: [
                    ChromosomeInfo(
                        name: "chr1",
                        length: Int64(sequence.count),
                        offset: Int64(offset),
                        lineBases: sequence.count,
                        lineWidth: sequence.count + 1
                    ),
                ]
            )
        ).save(to: bundleURL)

        let annotationsDir = bundleURL.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotationsDir, withIntermediateDirectories: true)
        let bedURL = annotationsDir.appendingPathComponent("genes.bed")
        let dbURL = annotationsDir.appendingPathComponent("genes.db")
        try rows.map { $0.joined(separator: "\t") }.joined(separator: "\n").appending("\n")
            .write(to: bedURL, atomically: true, encoding: .utf8)
        let featureCount = try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: dbURL)
        let manifest = try BundleManifest.load(from: bundleURL)
        try manifest.addingAnnotationTrack(AnnotationTrackInfo(
            id: "genes",
            name: "Genes",
            path: "annotations/genes.bed",
            databasePath: "annotations/genes.db",
            annotationType: .gene,
            featureCount: featureCount
        )).save(to: bundleURL)
        return bundleURL
    }

    /// Runs `operation` with standard output pointed at a pipe and returns what it printed.
    private func captureStandardOutput(_ operation: () async throws -> Void) async throws -> String {
        let pipe = Pipe()
        let originalStdout = dup(STDOUT_FILENO)
        fflush(stdout)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        do {
            try await operation()
            fflush(stdout)
        } catch {
            fflush(stdout)
            dup2(originalStdout, STDOUT_FILENO)
            close(originalStdout)
            pipe.fileHandleForWriting.closeFile()
            throw error
        }
        dup2(originalStdout, STDOUT_FILENO)
        close(originalStdout)
        pipe.fileHandleForWriting.closeFile()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
