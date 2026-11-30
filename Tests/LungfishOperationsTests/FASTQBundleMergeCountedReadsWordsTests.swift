// FASTQBundleMergeCountedReadsWordsTests.swift - The merge refusal of reads built from counts gives reasons that hold
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W4-8 (backlog zero 2026-11-29), rulings FLUIDIGM-UNLINKED-GUARD-PREMISE and FLUIDIGM-MERGE-WORDS (BIO-a L1). Merge
// into New Bundle keeps refusing reads built from sequence counts. Its words said that a merged dataset would show their
// written scores as measured, which a plain bundle of counted reads does not do since the reader marks it by its reads.
// The reasons that hold are that each counted dataset names its reads from u000001, so merged reads would share names, and
// that a dataset that mixes them with measured reads cannot show which scores were measured.

import XCTest
import LungfishIO
@testable import LungfishOperations

final class FASTQBundleMergeCountedReadsWordsTests: XCTestCase {

    func testTheRefusalToMergeCountedReadsGivesTheSharedNamesAndTheMixedScoresAsReasons() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("merge-counted-words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try makeCountedBundle(named: "first", in: root)
        let second = try makeCountedBundle(named: "second", in: root)

        var refusal: Error?
        do {
            _ = try await FASTQBundleMergeService.merge(
                sourceBundleURLs: [first, second], outputDirectory: root, bundleName: "Merged"
            )
        } catch {
            refusal = error
        }

        let words = try XCTUnwrap((refusal as? LocalizedError)?.errorDescription, "the merge refuses with words")
        XCTAssertTrue(words.contains("first.lungfishfastq"), "the words name the bundle: \(words)")
        XCTAssertTrue(words.contains("built from sequence counts"), "the words say where the reads come from: \(words)")
        XCTAssertTrue(words.contains("u000001"), "the words say each counted dataset names its reads from u000001: \(words)")
        XCTAssertTrue(words.contains("share names"), "the words say merged reads would share names: \(words)")
        XCTAssertTrue(words.contains("which scores were measured"), "the words say a mix cannot show which scores were measured: \(words)")
        XCTAssertFalse(words.contains("would show them as measured"), "a plain bundle of counted reads is marked by its reads: \(words)")
    }

    /// `<name>.lungfishfastq/reads.fastq` of three reads built from counts, as `CountedFASTQMaterializer` writes them.
    private func makeCountedBundle(named name: String, in root: URL) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try (1...3).map { "@u\(String(format: "%06d", $0));size=\(9 - $0)\nACGTACGTAC\n+\nIIIIIIIIII\n" }.joined()
            .write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        return bundle
    }
}
