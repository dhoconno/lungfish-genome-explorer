// AffectedResultsX32ViralReconTests.swift - The single-end adapter row shows only where a sample ran single-end (VIRALRECON-SE-ADAPTER-ROW-ON-PAIRED-RESULTS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane X3-2, VIRALRECON-SE-ADAPTER-ROW-ON-PAIRED-RESULTS (tsv:45). VIRALRECON-SE-ADAPTER-GUESS began "A single-end Viral Recon
/// run" and showed on every Viral Recon result of builds 1618 to 13672, paired-only ones too. A record keeps one entry a
/// sample under `readPairing` (`RunSubcommand+NFCore.swift:688`), each with its `handling`. A record that lists samples and
/// runs none of them single-end is paired only, and a record that lists none, as the oldest do, cannot say.
final class AffectedResultsX32ViralReconTests: XCTestCase {
    private let row = "VIRALRECON-SE-ADAPTER-GUESS"

    private func viralRecon(handling: [String]?, app: String = "Lungfish 2026.11.7 (12972)") -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        if let handling {
            let samples = handling.enumerated().map { index, how in
                ParameterValue.dictionary(["sample": .string("S\(index)"), "readLayout": .string("x"), "handling": .string(how)])
            }
            envelope.options = ProvenanceOptions(explicit: ["readPairing": .array(samples)])
        }
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        AffectedResults.rows(for: envelope, kind: .viralRecon).map(\.backlogID)
    }

    func testAPairedOnlyRecordShowsNoSingleEndRow() {
        let paired = shown(viralRecon(handling: ["as_pairs", "split_to_r1_r2"]))
        XCTAssertFalse(paired.contains(row), "\(paired)")
        XCTAssertTrue(paired.contains("VIRALRECON-READ-ORDER"), "the row that speaks of every Viral Recon result stays")
    }

    func testARecordWithASingleEndSampleShowsTheRow() {
        XCTAssertTrue(shown(viralRecon(handling: ["as_pairs", "as_single"])).contains(row))
        XCTAssertTrue(shown(viralRecon(handling: ["as_single"], app: "Lungfish 2026.11.11 (13672)")).contains(row), "Preview 2026.11.11")
    }

    func testARecordThatListsNoSampleShowsTheRowSinceItCannotSay() {
        XCTAssertTrue(shown(viralRecon(handling: nil)).contains(row), "older records name no layout")
        XCTAssertTrue(shown(viralRecon(handling: [])).contains(row))
    }
}
