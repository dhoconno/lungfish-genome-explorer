// BundleExtractAnnotationsRefusalAndPartsNotesTests.swift - Lane W3A-10, three rows of `bundle extract-annotations`
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-BED-REFUSAL-FIRST-LINE-ONLY (the extraction's count), EXTRACT-ANNOTATIONS-REFUSAL-STEP-NOT-DOABLE and
// EXTRACT-ANNOTATIONS-PARTS-NOTE-THIN (backlog-zero 2026-11-29, lane W3A-10).

import ArgumentParser
import SQLite3
import XCTest
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

final class BundleExtractAnnotationsRefusalAndPartsNotesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtractAnnotationsRefusalPartsNotes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - ANNOTATION-BED-REFUSAL-FIRST-LINE-ONLY, the extraction's count

    /// Three features with a negative block: the refusal names the first and counts the 2 more, as the BED import does.
    /// The base named the first alone.
    func testThreeFeaturesWithANegativeBlockAreRefusedOnceNamingTheFirstAndTwoMore() async throws {
        let rows = ["badA", "badB", "badC"].enumerated().map { index, name in
            ["chr1", "\(100 + index)", "\(400 + index)", name, "0", "+", "\(100 + index)", "\(400 + index)", "0", "2",
             "100,100", "0,200", "gene", "ID=\(name)"]
        }
        let source = try makeBundle(sequence: String(repeating: "A", count: 500), rows: [
            ["chr1", "50", "450", "goodGene", "0", "+", "50", "450", "0", "1", "400,", "0,", "gene", "ID=goodGene"],
        ] + rows)
        for name in ["badA", "badB", "badC"] {
            try storeBlocks(sizes: "100,-50", starts: "0,200", ofFeature: name, in: source.appendingPathComponent("annotations/genes.db"))
        }
        let output = root.appendingPathComponent("genes.lungfishref", isDirectory: true)
        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "gene",
            "--output-bundle", output.path, "--quiet",
        ])

        var thrown: Error?
        let printed = try await captureStandardOutput {
            do { try await command.run() } catch { thrown = error }
        }

        XCTAssertNotNil(thrown as? ExitCode, "the command exits with a code")
        XCTAssertTrue(printed.contains("Cannot extract badA on chr1."), printed)
        XCTAssertTrue(printed.contains("2 more features have a block with a negative start or size."), printed)
        XCTAssertFalse(printed.contains("badB") || printed.contains("goodGene"), "only the first bad feature is named")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "no bundle is written")
    }

    // MARK: - EXTRACT-ANNOTATIONS-REFUSAL-STEP-NOT-DOABLE

    /// The refusal's step is one the person can take: a stored block cannot be edited in the annotation track, so the words
    /// say to fix the line in the BED file, remove the track, attach the BED file again and run again. The base said to
    /// correct the blocks "in the annotation track".
    func testTheNegativeBlockRefusalGivesAStepThePersonCanTake() {
        let record = AnnotationDatabaseRecord(
            name: "badGene", type: "gene", chromosome: "chr1", start: 100, end: 400, strand: "+",
            blockCount: 2, blockSizes: "100,-50", blockStarts: "0,200"
        )
        let fault = "Cannot extract badGene on chr1. Its block 2 has a negative start or size (start 200 and size -50, counted from the feature's start)."
        XCTAssertEqual(
            BundleExtractAnnotationsSubcommand.refusalForStoredBlocks(of: record),
            fault + " Fix the feature's line in the BED file the track came from, remove the track, attach the BED file again, then run this again."
        )
        XCTAssertEqual(
            BundleExtractAnnotationsSubcommand.refusalForStoredBlocks(of: record, more: 2),
            fault + " 2 more features have a block with a negative start or size. Fix the features' lines in the BED file the track came from, remove the track, attach the BED file again, then run this again."
        )
    }

    // MARK: - Fixtures

    /// Rewrites the block lists of one stored row, so the database holds a row that an import from before the refusal stored.
    private func storeBlocks(sizes: String, starts: String, ofFeature name: String, in database: URL) throws {
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &connection), SQLITE_OK)
        defer { sqlite3_close(connection) }
        let update = "UPDATE annotations SET block_sizes = '\(sizes)', block_starts = '\(starts)' WHERE name = '\(name)'"
        XCTAssertEqual(sqlite3_exec(connection, update, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_changes(connection), 1, "one row holds the bad blocks")
    }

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
            identifier: "org.lungfish.tests.extract-annotations-refusal-parts-notes",
            source: SourceInfo(organism: "Test organism", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(sequence.count),
                chromosomes: [
                    ChromosomeInfo(
                        name: "chr1", length: Int64(sequence.count), offset: Int64(offset),
                        lineBases: sequence.count, lineWidth: sequence.count + 1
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
            id: "genes", name: "Genes", path: "annotations/genes.bed", databasePath: "annotations/genes.db",
            annotationType: .gene, featureCount: featureCount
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
