// ReadExtractionNestedSourceNameTests.swift - A source nested in a bundle is named by its bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W14-2 (backlog zero 2026-11-29), row FLUIDIGM-SOURCE-NAME-NESTED-FILE. The words of a refusal named a source nested
// deeper than one folder in its bundle by the file, `reads.fastq`, which every bundle holds, where the alignment's inputs were
// named by their bundle. W4-8 moved both sites to `scoreOrigins`, which names the enclosing bundle of any source. These cases
// pin that, for the origins and for the read-ID extraction's own refusal. The evidence route of `extract reads` is pinned in
// `ExtractReadsPlaceholderAlignmentRefusalTests`.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class ReadExtractionNestedSourceNameTests: XCTestCase {
    private var root: URL!

    private static let countedRecords = "@u000001;size=18\nACGTACGT\n+\nIIIIIIII\n@u000002;size=11\nTTGGCCAA\n+\nIIIIIIII\n"
    private static let measuredRecords = "@r1\nACGTACGT\n+\n5555IIII\n"

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "read-extraction-nested-name")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// Sources nested one and two folders below their bundles are told by their bundles, counted from measured, and a file in
    /// no bundle is told by its own name.
    func testTheOriginsOfSourcesNestedInBundlesAreNamedByTheirBundles() throws {
        let counted = try makeNestedSource(bundle: "counted", folders: "payload", records: Self.countedRecords)
        let measured = try makeNestedSource(bundle: "measured", folders: "a/b", records: Self.measuredRecords)
        let loose = root.appendingPathComponent("plain.fastq")
        try Self.measuredRecords.write(to: loose, atomically: true, encoding: .utf8)

        let origins = ReadExtractionService.scoreOrigins(of: [counted, measured, loose], looseFilesAreMeasured: true)

        XCTAssertEqual(origins.counted, ["counted.lungfishfastq"], "counted reads nested one folder deep are named by their bundle")
        XCTAssertEqual(
            origins.measured, ["measured.lungfishfastq", "plain.fastq"],
            "measured reads nested two folders deep are named by their bundle, and a file in no bundle by its name"
        )
    }

    /// The refusal of an extraction from nested sources that mix names the two bundles and not the file they share.
    func testTheRefusalOfAMixOfNestedSourcesNamesTheirBundlesNotTheFile() async throws {
        let counted = try makeNestedSource(bundle: "counted", folders: "payload", records: Self.countedRecords)
        let measured = try makeNestedSource(bundle: "measured", folders: "a/b", records: Self.measuredRecords)
        let output = root.appendingPathComponent("out", isDirectory: true)
        let config = ReadIDExtractionConfig(
            sourceFASTQs: [counted, measured], readIDs: ["r1"], outputDirectory: output, outputBaseName: "picked"
        )

        var refusal: Error?
        do {
            _ = try await ReadExtractionService().extractByReadIDs(config: config)
        } catch {
            refusal = error
        }

        let words = try XCTUnwrap((refusal as? LocalizedError)?.errorDescription, "the extraction of a mix refuses with words")
        XCTAssertTrue(words.contains("counted.lungfishfastq"), "the words name the counted bundle: \(words)")
        XCTAssertTrue(words.contains("measured.lungfishfastq"), "the words name the measured bundle: \(words)")
        XCTAssertFalse(words.contains("reads.fastq"), "the words name no file that every bundle holds: \(words)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a refusal makes no folder")
    }

    /// `<bundle>.lungfishfastq/<folders>/reads.fastq` holding `records`, the file a source list names.
    private func makeNestedSource(bundle name: String, folders: String, records: String) throws -> URL {
        let folder = root
            .appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
            .appendingPathComponent(folders, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let reads = folder.appendingPathComponent("reads.fastq")
        try records.write(to: reads, atomically: true, encoding: .utf8)
        return reads
    }
}
