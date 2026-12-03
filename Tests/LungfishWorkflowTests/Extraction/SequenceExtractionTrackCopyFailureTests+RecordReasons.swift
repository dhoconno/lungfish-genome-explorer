// SequenceExtractionTrackCopyFailureTests+RecordReasons.swift - The record's left-out names and reasons stay parallel
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// X6-7 review SF-2. `left_out_track_reasons` is a parallel array to `left_out_tracks`, and a reader can only use it by zipping
// the two. This pins that the two arrays have the same length and order when a list mixes a missing track, a track whose copy
// failed and a track outside the source bundle, and the reason each of the three holds.

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension SequenceExtractionTrackCopyFailureTests {
    func testTheRecordKeepsLeftOutNamesAndReasonsInOneOrder() async throws {
        let failing = try makeSourceVariantDatabase(name: "calls-b")
        let run = try await extractWholeContig(
            keeping: [
                .init(id: "track-m", name: "genes m", databaseURL: root.appendingPathComponent("gone.db"), annotationType: .gene)
            ],
            keepingVariants: [
                .init(id: Self.unwritableTrackID, name: "calls b", databaseURL: failing, variantType: .snp)
            ],
            outside: [AnnotationDatabase.LeftOutTrack(id: "track-out", name: "outside genes")])

        let envelope = try ProvenanceJSON.decoder.decode(
            ProvenanceEnvelope.self,
            from: Data(contentsOf: run.url.appendingPathComponent(ProvenanceWriter.provenanceFilename)))
        let options = envelope.options.resolvedDefaults
        // The pre-check's track first, the copy failure next, the outside track last: the builder's order.
        XCTAssertEqual(
            options["left_out_tracks"], .array([.string("genes m"), .string("calls b"), .string("outside genes")]))
        guard case .array(let reasons)? = options["left_out_track_reasons"] else {
            return XCTFail("the record holds no reasons")
        }
        XCTAssertEqual(reasons.count, 3)
        guard reasons.count == 3 else { return }
        XCTAssertEqual(reasons[0], .string("its annotation database is missing or cannot be read"))
        XCTAssertEqual(reasons[2], .string("its annotation database is outside the source bundle and was not read"))
        guard case .string(let copy) = reasons[1] else { return XCTFail("the copy failure's reason is not text") }
        XCTAssertTrue(copy.hasPrefix("its variant database could not be copied into this bundle ("), copy)
        XCTAssertTrue(copy.hasSuffix(")"), copy)
    }
}
