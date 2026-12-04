// AffectedResultsNewBundlePartsTests.swift - The affected row of a New Bundle made of a feature of several parts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF7 row F (review EMS N1, `meeting/DECISION-N.md`), NEW-BUNDLE-MIXED-STRAND-PARTS-ONE-STRAND. From 3194c5a07 (9104) to
/// 15288 the app's New Bundle passed a feature's parts with one `--strand`, so a feature whose parts lie on both strands came
/// back with every part on one strand. The record names no part's strand, so the row shows on a record of the app's route,
/// whose command names the feature as one word `--feature-name=x`, with a region of more than one part, and its words start
/// with "If". A typed `--feature-name x` cannot name parts on two strands, and the window's own route keeps no parts.
final class AffectedResultsNewBundlePartsTests: XCTestCase {
    private let rowID = "NEW-BUNDLE-MIXED-STRAND-PARTS-ONE-STRAND"

    private func extraction(
        region: String, feature: [String] = ["--feature-name=x", "--feature-type", "CDS"], app: String = "Lungfish 2026.11.23 (15288)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish extract sequence"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: [
            "operation": .string("sequence-extraction"),
            "source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref")),
            "concatenate_exons": .boolean(true),
        ])
        envelope.argv = ["/Applications/Lungfish.app/Contents/Resources/lungfish-cli", "extract", "sequence",
                         "/p/Source.lungfishref", region, "--bundle"] + feature
            + ["--concatenate-exons", "--output", "/p/x.lungfishref", "--next-free-name", "--format", "json"]
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        AffectedResults.rows(for: envelope, kind: .sequenceExtractionBundle).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["sequenceExtractionNewBundleParts"])
        XCTAssertEqual(row.firstBuild, 9104, "3194c5a07 brought in the parts and the one --strand the app passes")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks 729b6fa63")
        XCTAssertEqual(row.fixCommit, "729b6fa63", "lane EMS, N1")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["729b6fa63"], 17146)
        XCTAssertEqual(row.sentence, "If this bundle came from New Bundle on a feature whose parts lie on both strands, the "
            + "version that made it put every part on one strand, so some parts hold the wrong bases.")
        XCTAssertEqual(row.whatToDo, "Make the bundle again with this version, which refuses such a feature, and extract each "
            + "part on its own instead.")
    }

    func testANewBundleOfAFeatureOfSeveralPartsShowsTheRow() {
        XCTAssertTrue(shown(extraction(region: "chr1:1-10,20-30")).contains(rowID), "the app's form")
    }

    func testOnePartATypedFeatureTheWindowsRouteOrAFixedBuildShowsNone() {
        XCTAssertFalse(shown(extraction(region: "chr1:1-30")).contains(rowID), "a feature of one part")
        XCTAssertFalse(shown(extraction(region: "chr1:1-10,20-30", feature: ["--feature-name", "x"])).contains(rowID),
                       "a typed feature takes one --strand for all its parts")
        XCTAssertFalse(shown(extraction(region: "chr1:1-10,20-30", app: "Lungfish 2026.12.1 (99999)")).contains(rowID),
                       "a build after lastBuild and after the fix")
        var window = extraction(region: "chr1:1-10,20-30")
        window.workflowName = "lungfish gui sequence extraction"
        window.argv = ["Lungfish", "sequence", "extract-bundle", "--source-bundle", "/p/Source.lungfishref", "--chromosome",
                       "chr1", "--start", "0", "--end", "30", "--concatenate-exons", "--output", "/p/x.lungfishref"]
        XCTAssertFalse(shown(window).contains(rowID), "the window's route keeps no parts")
    }
}
