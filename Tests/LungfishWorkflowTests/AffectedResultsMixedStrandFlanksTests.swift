// AffectedResultsMixedStrandFlanksTests.swift - The affected row of a flank taken on a feature of several parts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF7 row B (lane EMS row 1, ruling BIO-D Q3, narrowed by review EMS section 6), EXTRACT-MIXED-STRAND-FLANKS-PLUS. Up
/// to 15288 a feature whose parts lie on both strands took its flanks at the edges of its box. The record names no part's
/// strand, so the row shows on an extraction bundle whose command names a feature, a region of more than one part and a
/// flank above 0, and its words start with "If". The window's own route records neither parts nor flanks, so it shows none.
final class AffectedResultsMixedStrandFlanksTests: XCTestCase {
    private let rowID = "EXTRACT-MIXED-STRAND-FLANKS-PLUS"

    /// The record `lungfish extract sequence --bundle` writes for the app's New Bundle
    /// (`SequenceExtractionPipeline.cliArguments`), with the region word after the input path.
    private func extraction(
        region: String, feature: [String] = ["--feature-name=x", "--feature-type", "gene"], flanks: [String] = ["--flank-5", "50"],
        workflow: String = "lungfish extract sequence", app: String = "Lungfish 2026.11.23 (15288)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: [
            "operation": .string("sequence-extraction"),
            "source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref")),
            "concatenate_exons": .boolean(true),
        ])
        envelope.argv = ["/Applications/Lungfish.app/Contents/Resources/lungfish-cli", "extract", "sequence",
                         "/p/Source.lungfishref", region, "--bundle"] + feature + ["--concatenate-exons"] + flanks
            + ["--output", "/p/x.lungfishref", "--next-free-name", "--format", "json"]
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        AffectedResults.rows(for: envelope, kind: .sequenceExtractionBundle).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["sequenceExtractionMixedStrandFlanks"])
        XCTAssertEqual(row.firstBuild, 121, "bb4d1bba8, which brought the box and its flanks in")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks d7489ea65")
        XCTAssertEqual(row.fixCommit, "d7489ea65", "lane EMS row 1")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["d7489ea65"], 17240)
        XCTAssertEqual(row.sentence, "If this bundle holds a feature whose parts lie on both strands, taken with a 5' or 3' "
            + "flank, the version that made it could add flank bases from the wrong side or leave them out with no warning.")
        XCTAssertEqual(row.whatToDo, "Extract the feature again with this version, with both flanks set to 0, or extract each "
            + "part on its own with its flanks.")
        XCTAssertFalse((row.sentence + row.whatToDo).lowercased().contains("clipboard"), "a copy leaves no record")
    }

    func testAFlankedFeatureOfSeveralPartsShowsTheRow() {
        XCTAssertTrue(shown(extraction(region: "chr1:1-10,20-30")).contains(rowID), "the app's form")
        XCTAssertTrue(shown(extraction(region: "chr1:1-10,20-30", feature: ["--feature-name", "x"], flanks: ["--flank", "5"]))
            .contains(rowID), "the command's two-word form and --flank")
        XCTAssertTrue(shown(extraction(region: "chr1:1-10,20-30", flanks: ["--flank-3=20"])).contains(rowID), "--flank-3=20")
    }

    func testARegionAFeatureOfOnePartNoFlankOrAFixedBuildShowsNone() {
        XCTAssertFalse(shown(extraction(region: "chr1:1-30")).contains(rowID), "a feature of one part")
        XCTAssertFalse(shown(extraction(region: "chr1:1-10,20-30", flanks: [])).contains(rowID), "no flank")
        XCTAssertFalse(shown(extraction(region: "chr1:1-10,20-30", flanks: ["--flank-5", "0", "--flank-3", "0"]))
            .contains(rowID), "flanks 0")
        XCTAssertFalse(shown(extraction(region: "chr1:1-10,20-30", feature: [])).contains(rowID), "a region, no feature")
        XCTAssertFalse(shown(extraction(region: "chr1:1-10,20-30", app: "Lungfish 2026.12.1 (99999)")).contains(rowID),
                       "a build after lastBuild and after the fix")
        var window = extraction(region: "chr1:1-10,20-30", workflow: "lungfish gui sequence extraction")
        window.argv = ["Lungfish", "sequence", "extract-bundle", "--source-bundle", "/p/Source.lungfishref", "--chromosome",
                       "chr1", "--start", "0", "--end", "30", "--concatenate-exons", "--output", "/p/x.lungfishref"]
        XCTAssertFalse(shown(window).contains(rowID), "the window's route records no parts and no flanks")
    }
}
