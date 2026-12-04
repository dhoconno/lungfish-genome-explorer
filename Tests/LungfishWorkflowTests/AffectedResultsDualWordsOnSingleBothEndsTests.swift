// AffectedResultsDualWordsOnSingleBothEndsTests.swift - The check row's words name a single-index run at Both Ends
// (AFFECTED-DUAL-WORDS-ON-SINGLE-BOTH-ENDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane X4-1 row 3 (AFFECTED-DUAL-WORDS-ON-SINGLE-BOTH-ENDS, review AFF3:77). A single-index run at Both Ends writes linked
/// lines, which record no `ambiguousReadsEnds`, so with one Distance at 0 it takes the case of DEMUX-OFFSET-AHEAD-AT-A-ZERO-END.
/// That fault reached linked lines too (c579cd0a9: "Only a dual or linked run with one Distance at 0 and the other above 0 can
/// change"), so the row stays, and its words name the single-index case beside the dual one.
final class AffectedResultsDualWordsOnSingleBothEndsTests: XCTestCase {
    private let check = "DEMUX-CHECK-PLACED-READS"

    /// A Cutadapt demultiplex record of Preview 2026.11.23 with the keys `FastqCommand` writes, and `extra` on top.
    private func demux(
        kit: String, location: String = "bothends", fivePrime: Int, threePrime: Int, _ extra: [String: ParameterValue] = [:]
    ) -> ProvenanceEnvelope {
        var explicit: [String: ParameterValue] = [
            "kit": .string(kit), "engine": .string("cutadapt"), "location": .string(location),
            "resolvedLocation": .string(location), "maxDistanceFrom5Prime": .integer(fivePrime),
            "maxDistanceFrom3Prime": .integer(threePrime), "errorRate": .number(0.15),
        ]
        explicit.merge(extra) { _, new in new }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = AffectedResults.RecordName.fastqDemultiplex
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.23 (15288)")
        envelope.options = ProvenanceOptions(explicit: explicit)
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [AffectedResultRow] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind)
    }

    func testASingleIndexRunAtBothEndsWithOneDistanceAt0ReadsWordsThatNameIt() throws {
        for (five, three) in [(3, 0), (0, 2)] {
            let single = demux(kit: BarcodeKitRegistry.truseqSingleA.id, fivePrime: five, threePrime: three, [
                "ambiguousReads": .integer(0),
            ])
            let row = try XCTUnwrap(shown(single).first { $0.backlogID == check }, "\(five)/\(three)")
            XCTAssertTrue(row.sentence.contains("one barcode per sample at Both Ends"), row.sentence)
        }
    }

    func testADualRunWithOneDistanceAt0StillShowsTheRowWithItsDualWords() throws {
        let dual = demux(kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 3, threePrime: 0, ["ambiguousReads": .integer(0)])
        let row = try XCTUnwrap(shown(dual).first { $0.backlogID == check })
        XCTAssertTrue(row.sentence.contains("one Distance at 0 and the other above 0 while it searched dual indexes"), row.sentence)
    }

    func testASingleIndexRunAtBothEndsOfNoCaseShowsNoCheckRow() {
        let clean: [(String, ProvenanceEnvelope)] = [
            ("two Distances above 0 that set none aside", demux(
                kit: BarcodeKitRegistry.truseqSingleA.id, fivePrime: 2, threePrime: 2, ["ambiguousReads": .integer(0)]
            )),
            ("two Distances at 0, which the check did not read", demux(
                kit: BarcodeKitRegistry.truseqSingleA.id, fivePrime: 0, threePrime: 0
            )),
        ]
        for (name, envelope) in clean {
            XCTAssertFalse(shown(envelope).contains { $0.backlogID == check }, name)
        }
    }
}
