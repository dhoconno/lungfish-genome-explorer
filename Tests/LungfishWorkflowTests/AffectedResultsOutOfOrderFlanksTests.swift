// AffectedResultsOutOfOrderFlanksTests.swift - The affected row of a flank on a feature whose parts go back along its strand
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF7 row E (review EMS N2, `meeting/DECISION-N.md`), EXTRACT-OUT-OF-ORDER-FLANKS-BOX. Up to 15288 a one-strand feature
/// whose parts go back along its strand, joined with Concatenate Exons and taken with a flank, took the flank at the edge of
/// its box. The command keeps the parts in their stored order (`SequenceExtractionPipeline.swift:325`), so the row shows when a
/// later part starts before an earlier one, and on a minus `--strand` when the parts are also not descending. A minus feature
/// of two parts cannot be told from the usual `complement(join(...))` form, so it shows none (review EMS-N section 6).
final class AffectedResultsOutOfOrderFlanksTests: XCTestCase {
    private let rowID = "EXTRACT-OUT-OF-ORDER-FLANKS-BOX"

    private func extraction(
        region: String, words: [String] = ["--concatenate-exons", "--flank-3", "20"],
        feature: [String] = ["--feature-name=x", "--feature-type", "gene"], app: String = "Lungfish 2026.11.23 (15288)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish extract sequence"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: [
            "operation": .string("sequence-extraction"),
            "source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref")),
            "concatenate_exons": .boolean(words.contains("--concatenate-exons")),
        ])
        envelope.argv = ["/Applications/Lungfish.app/Contents/Resources/lungfish-cli", "extract", "sequence",
                         "/p/Source.lungfishref", region, "--bundle"] + feature + words
            + ["--output", "/p/x.lungfishref", "--next-free-name", "--format", "json"]
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        AffectedResults.rows(for: envelope, kind: .sequenceExtractionBundle).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["sequenceExtractionOutOfOrderFlanks"])
        XCTAssertEqual(row.firstBuild, 121, "bb4d1bba8, which brought the box and its flanks in, as row B")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks ae578972c")
        XCTAssertEqual(row.fixCommit, "ae578972c", "lane EMS, N2")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["ae578972c"], 17246)
        XCTAssertEqual(row.sentence, "If this bundle holds a feature whose parts go back along its strand, taken with a 5' or 3' "
            + "flank, the version that made it took the flank from the edge of the box around all the parts, not from the "
            + "feature's own end, so the flank bases could be wrong.")
        XCTAssertEqual(row.whatToDo, "Extract the feature again with this version, which refuses flanks on such a feature, so "
            + "set both flanks to 0 or extract each part on its own with its flanks.")
    }

    func testAFlankedJoinedFeatureWhosePartsGoBackShowsTheRow() {
        XCTAssertTrue(shown(extraction(region: "chr1:30-40,10-20")).contains(rowID), "plus, the app's form")
        XCTAssertTrue(shown(extraction(region: "chr1:30-40,10-20", words: ["--concatenate-exons", "--flank-5", "5", "--strand",
                                                                           "+"])).contains(rowID), "--strand +")
        XCTAssertTrue(shown(extraction(region: "chr1:41-45,1-5,21-25", feature: ["--feature-name", "x"])).contains(rowID),
                      "a later part back, the command's form")
        XCTAssertTrue(shown(extraction(region: "chr1:30-40,10-20,40-50", words: ["--concatenate-exons", "--flank-3", "20",
                                                                                 "--strand", "-"])).contains(rowID),
                      "minus, three parts, the last goes back up")
    }

    func testPartsInOrderAMinusFeatureNoJoinNoFlankOrAFixedBuildShowsNone() {
        XCTAssertFalse(shown(extraction(region: "chr1:10-20,30-40")).contains(rowID), "parts in order")
        XCTAssertFalse(shown(extraction(region: "chr1:11-20,31-40", words: ["--concatenate-exons", "--flank-3", "20", "--strand",
                                                                            "-"])).contains(rowID),
                       "join(complement(10..20),complement(30..40)) reads as complement(join(10..20,30..40))")
        XCTAssertFalse(shown(extraction(region: "chr1:31-40,11-20", words: ["--concatenate-exons", "--flank-3", "20", "--strand",
                                                                            "-"])).contains(rowID), "a minus feature in order")
        XCTAssertFalse(shown(extraction(region: "chr1:41-50,21-30,1-10", words: ["--concatenate-exons", "--flank-3", "20",
                                                                                 "--strand", "-"])).contains(rowID),
                       "a minus feature of three parts in order")
        XCTAssertFalse(shown(extraction(region: "chr1:30-40,10-20", words: ["--flank-3", "20"])).contains(rowID), "not joined")
        XCTAssertFalse(shown(extraction(region: "chr1:30-40,10-20", words: ["--concatenate-exons"])).contains(rowID), "no flank")
        XCTAssertFalse(shown(extraction(region: "chr1:30-40,10-20", feature: [])).contains(rowID), "no feature")
        XCTAssertFalse(shown(extraction(region: "chr1:30-40,10-20", app: "Lungfish 2026.12.1 (99999)")).contains(rowID),
                       "a build after lastBuild and after the fix")
    }
}
