// BundleExtractAnnotationsBasesBlocksAndPartsTests.swift - Lane X2-4, three rows of `bundle extract-annotations`
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-ANNOTATIONS-MINUS-IUPAC-TO-N, EXTRACT-ANNOTATIONS-NEGATIVE-BLOCK-TRAP and
// EXTRACT-ANNOTATIONS-CLI-GTF-PARTS-NO-WORD (backlog-zero 2026-11-29, lane X2-4).

import ArgumentParser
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
        let source = try makeBundle(sequence: String(repeating: "A", count: 500), rows: [
            ["chr1", "100", "400", "goodGene", "0", "+", "100", "400", "0", "1", "300,", "0,", "gene", "ID=goodGene"],
            ["chr1", "100", "400", "badGene", "0", "+", "100", "400", "0", "2", sizes, starts, "gene", "ID=badGene"],
        ])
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
