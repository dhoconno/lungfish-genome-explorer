// AffectedResultsFeatureNamedLikeASequenceTests.swift - A bundle of a whole sequence saved under a feature's name shows its row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// EXTRACTBUNDLE2 (SF1 of review EXTRACTBUNDLE). From 755ac803b (build 3727) to the fix bdb747778, Save as Bundle of a
/// feature on a loose FASTA document ran `extract contigs --contigs <file> --contig <the first word of the feature's
/// name> --bundle --bundle-name <the feature's name>`. When that word named a sequence of the file, the bundle held the
/// whole sequence with no words. The record names the kind by its own words, so the test names no kind of its own.
final class AffectedResultsFeatureNamedLikeASequenceTests: XCTestCase {
    private static let rowID = "EXTRACT-BUNDLE-FEATURE-NAMED-LIKE-SEQUENCE"

    /// The record `lungfish extract contigs` wrote for the app's Save as Bundle (`ExtractContigsCommand.swift:151-197`).
    private func record(
        contigs: String = "/Users/u/T.lungfish/contigs.fa", contig: String = "NC_045512.2",
        bundleName: String? = "NC_045512.2", bundle: Bool = true, app: String = "Lungfish 2026.11.27 (18228)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish extract contigs"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: [
            "source": .file(URL(fileURLWithPath: contigs)), "selectedContigs": .array([.string(contig)]),
            "bundle": .boolean(bundle), "bundleName": bundleName.map(ParameterValue.string) ?? .null,
        ])
        envelope.argv = ["lungfish", "extract", "contigs", "--contigs", contigs, "--contig", contig]
            + (bundle ? ["--bundle"] : []) + (bundleName.map { ["--bundle-name", $0] } ?? [])
            + ["--project-root", "/Users/u/T.lungfish"]
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testABundleNamedForAFeatureThatNamesASequenceOfALooseFASTAShowsTheRow() throws {
        let envelope = record()
        let kind = try XCTUnwrap(AffectedResults.kind(of: envelope), "the record names a kind")
        XCTAssertTrue(AffectedResults.referenceBundleKinds.contains(kind), "a reference bundle names the kind in the Inspector")
        XCTAssertEqual(shown(envelope), [Self.rowID])
        XCTAssertEqual(shown(record(bundleName: "NC_045512.2 spike")), [Self.rowID], "the first word of the name is the sequence")
        XCTAssertEqual(shown(record(app: "Lungfish 2026.8.4 (4213)")), [Self.rowID], "the first published build with the route")
    }

    func testTheRowSaysWhatHappenedAndThatAWholeSequenceIsRight() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.rowID })
        XCTAssertEqual(row.firstBuild, 3727, "git rev-list --count 755ac803b")
        XCTAssertEqual(row.lastBuild, 18228)
        XCTAssertEqual(
            row.sentence,
            "The version that made this bundle saved a whole sequence under a feature's name, with no warning, when Save as "
                + "Bundle was given a feature on a FASTA file and the feature's name began with the name of that file's sequence."
        )
        XCTAssertEqual(
            row.whatToDo, "Make the bundle again from the feature with this version, unless it came from a whole sequence, whose bases are right."
        )
        for words in [row.sentence, row.whatToDo] {
            XCTAssertFalse(words.contains("\u{2014}") || words.contains(";"), words)
        }
    }

    func testTheRowNamesTheLandedFixCommitAndItsBuild() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.rowID })
        XCTAssertEqual(row.fixCommit, "98a379abc", "the landed bdb747778")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["98a379abc"], 18365, "git rev-list --count 98a379abc7")
        XCTAssertNil(AffectedResults.fixCommitBuilds["bdb747778"], "the lane's hash is not in the landed history")
        XCTAssertTrue(row.mayHold(build: 18364), "a candidate packaged before the fix")
        XCTAssertFalse(row.mayHold(build: 18365), "98a379abc")
    }

    func testOtherRecordsShowNoRow() {
        // Every published release holds the route (2026.8.1 is build 4192), so only a newer version names no held build.
        XCTAssertEqual(shown(record(app: "Lungfish 2026.12.1 (18400)")), [], "a version newer than every published release")
        XCTAssertEqual(shown(record(bundleName: "spike")), [], "a name that names no selected sequence")
        XCTAssertEqual(shown(record(bundle: false)), [], "a FASTA file, not a bundle")
        XCTAssertEqual(
            shown(record(contigs: "/Users/u/T.lungfish/Reference Sequences/r.lungfishref/genome/sequence.fa")), [],
            "the genome FASTA of a reference bundle, which only a whole sequence reads"
        )
        XCTAssertEqual(shown(record(bundleName: nil)), [], "no bundle name")
    }
}
