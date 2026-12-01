// SequenceExtractionTrackCopyFailureTests+JoinedExtract.swift - A joined extract names no left-out track
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-LEFTOUT-PRECHECK-SKIPPED-CONCATENATED (S3, backlog-zero X6-7). The pre-check that names the tracks whose database
// cannot be read (`SequenceExtractionBundleBuilder.swift:144`) and the two copies (`SequenceExtractionBundleBuilder+Tracks.swift:94,100`)
// skip when the extract joins exons. The skip is right. A joined sequence has the exons' bases one after another, so no
// coordinate of a source track means anything in it, and the bundle keeps no source track, healthy or not. A pre-check that
// ran would say "missing" for the track whose database is gone and say nothing for the tracks it silently drops. The PR-10
// probe traced it the same way, and the CLI's words are pinned in `ExtractEscapingDatabasePathCLITests`. This pin holds the
// builder's side of it, the manifest and the record.

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension SequenceExtractionTrackCopyFailureTests {
    /// A joined extract keeps no source track and names none in its words or its record, whether the database of a track
    /// is healthy or missing.
    func testAJoinedExtractKeepsNoSourceTrackAndNamesNoLeftOutTrack() async throws {
        let genes = try makeSourceDatabase(name: "genes-a", gene: "geneA", start: 0, end: 12)
        let calls = try makeSourceVariantDatabase(name: "calls-a")

        let run = try await extractWholeContig(
            keeping: [
                .init(id: "track-a", name: "genes a", databaseURL: genes, annotationType: .gene),
                .init(id: "track-m", name: "genes m", databaseURL: root.appendingPathComponent("gone.db"), annotationType: .gene),
            ],
            keepingVariants: [
                .init(id: "track-va", name: "calls a", databaseURL: calls, variantType: .snp),
                .init(id: "track-vm", name: "calls m", databaseURL: root.appendingPathComponent("gone-calls.db"), variantType: .snp),
            ],
            joined: true)

        XCTAssertEqual(run.leftOut, [], "a joined extract names no track, healthy or missing")
        let manifest = try BundleManifest.load(from: run.url)
        XCTAssertTrue(manifest.annotations.isEmpty, "a joined sequence keeps no annotation track")
        XCTAssertTrue(manifest.variants.isEmpty, "a joined sequence keeps no variant track")
        XCTAssertNil(try recordedLeftOutTracks(in: run.url), "the record writes no left-out key")
        XCTAssertEqual(closingWords(of: run), "Bundle ready", "the closing words name no track")
    }
}
