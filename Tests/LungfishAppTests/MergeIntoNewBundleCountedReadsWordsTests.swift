// MergeIntoNewBundleCountedReadsWordsTests.swift - The sidebar words for a refused merge of counted reads hold
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W4-8 (backlog zero 2026-11-29), rulings FLUIDIGM-UNLINKED-GUARD-PREMISE and FLUIDIGM-MERGE-WORDS (BIO-a L1). The
// alert of Merge into New Bundle carries its own sentence for reads built from sequence counts, beside the service's. It
// gives the reasons that hold, that each counted dataset names its reads from u000001 so merged reads would share names and
// that a dataset that mixes them with measured reads cannot show which scores were measured, and it no longer says that a
// merged dataset would show the written scores as measured.

import XCTest
import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations

final class MergeIntoNewBundleCountedReadsWordsTests: XCTestCase {

    func testTheFailureWordsOfARefusedMergeOfCountedReadsGiveReasonsThatHold() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("merge-counted-alert-\(UUID().uuidString)", isDirectory: true)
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

        let report = SidebarFailureReports.mergeIntoNewBundle(kind: .fastq, try XCTUnwrap(refusal, "the merge of counted reads ran"))
        let words = report.whatHappened
        XCTAssertTrue(words.contains("first.lungfishfastq"), "the words name the bundle: \(words)")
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
