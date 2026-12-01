// SequenceExtractionTrackCopyFailureTests+PartialDatabase.swift - A variant copy that fails after its file is open leaves no file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-VARIANT-PARTIAL-DB-LISTED (S3, backlog-zero X6-7). `VariantDatabase.extractRegion` creates the track's database in
// the new bundle before it fills it, so a write that fails after the file is open (a full disk, an I/O error) left a
// partial `variants_<n>_<id>.db`, and the record listed that file as an output of the run while the words said the track
// is not in the bundle. A valid source database reaches none of the late throws, since the open checks every column the
// copy reads, so the test fails the copy's write the way a full disk does. A soft file-size limit with SIGXFSZ ignored
// makes the first page written past it fail with EFBIG, and the output file is open by then.

import Darwin
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension SequenceExtractionTrackCopyFailureTests {
    /// The copy's write fails after its output file is open. The track is named as left out, the bundle's `variants`
    /// folder holds no file of it, and the record lists no database among the run's outputs.
    func testAVariantCopyWhoseWriteFailsAfterItsFileIsOpenLeavesNoFileAndNoRecordedOutput() async throws {
        let failing = try makeSourceVariantDatabase(name: "calls-b")

        let run = try await withFileSizeLimit(32 * 1024) {
            try await extractWholeContig(keepingVariants: [
                .init(id: "track-vb", name: "calls b", databaseURL: failing, variantType: .snp),
            ])
        }

        XCTAssertEqual(run.leftOut.map(\.name), ["calls b"], "the track whose copy failed is named as left out")
        XCTAssertTrue(try BundleManifest.load(from: run.url).variants.isEmpty, "the manifest names no variant track")
        let variants = run.url.appendingPathComponent("variants", isDirectory: true)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: variants.path), [],
            "the failed copy leaves no partial database in the bundle")
        let listed = try recordedOutputPaths(in: run.url)
        XCTAssertFalse(listed.contains { $0.hasSuffix(".db") }, "the record lists no database of the failed copy. \(listed)")
    }

    /// The paths the new bundle's record lists as outputs of the run, in the envelope and in each step.
    func recordedOutputPaths(in bundleURL: URL) throws -> [String] {
        let envelope = try ProvenanceJSON.decoder.decode(
            ProvenanceEnvelope.self,
            from: Data(contentsOf: bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)))
        return (envelope.outputs + envelope.steps.flatMap(\.outputs)).map(\.path)
    }

    /// Runs `body` with the soft file-size limit at `bytes` and SIGXFSZ ignored, so a write past the limit fails with EFBIG
    /// as a write to a full disk fails, and puts both back when `body` ends.
    private func withFileSizeLimit<T>(_ bytes: UInt64, _ body: () async throws -> T) async throws -> T {
        var original = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &original), 0)
        let previousHandler = signal(SIGXFSZ, SIG_IGN)
        var limited = original
        limited.rlim_cur = min(rlim_t(bytes), original.rlim_max)
        XCTAssertEqual(setrlimit(RLIMIT_FSIZE, &limited), 0)
        defer {
            _ = setrlimit(RLIMIT_FSIZE, &original)
            _ = signal(SIGXFSZ, previousHandler)
        }
        return try await body()
    }
}
