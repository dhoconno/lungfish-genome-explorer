// AffectedResultsAFF2Tests.swift - The affected rows of the GFF3 placeholder ID and the RNA-seq count table fixes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF2 of the backlog-zero sweep of 2026-11-29 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results).
///
/// - MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES (PROBE-S1 item 4, W8-5 review R6, S1): a GFF3 import joined every line
///   whose ID was `.` or empty into one feature of several parts, up to Preview 2026.11.23 (15288). The fix landed as 30a49128d.
/// - RNASEQ-IMPORT-TPM-AS-COUNTS (RNASEQ-S1, S1): `lungfish import rnaseq` took a table of TPM, CPM or FPKM values as counts,
///   from its first table import, 1954e0f07 (build 13236), up to Preview 2026.11.23. The refusal landed as 640fe77a8.
///
/// The tests read the table by backlog id and the new kind by its raw value, so they build at the lane's base, where neither
/// row nor kind exists.
final class AffectedResultsAFF2Tests: XCTestCase {
    private static let placeholderID = "MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES"
    private static let countTableID = "RNASEQ-IMPORT-TPM-AS-COUNTS"
    private static let countTableKind = "rnaSeqCountTableImport"

    private func record(
        _ workflow: String, app: String, explicit: [String: ParameterValue] = [:], inputs: [String] = []
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: explicit)
        envelope.files = inputs.map {
            ProvenanceFileDescriptor(
                path: $0, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: .input
            )
        }
        return envelope
    }

    private func ids(_ envelope: ProvenanceEnvelope, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    // MARK: - The GFF3 placeholder ID

    func testThePlaceholderIDRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.placeholderID })
        XCTAssertEqual(row.kinds, [.annotationTrackImport], "an annotation import and a bundle built with a GFF3 file")
        XCTAssertEqual(row.firstBuild, 116, "f65e155b1 merged same-ID CDS lines, so the placeholder ID joined from build 116 (AFF2 review SF1)")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 is the newest build without the fix")
        XCTAssertEqual(row.fixCommit, "30a49128d", "10b45d3d2 of lane W8-5 as it landed")
        XCTAssertEqual(
            row.sentence,
            "If this track came from a GFF3 file whose lines carried the placeholder ID \".\" or an empty ID, the version "
                + "that imported it could join those lines into one feature with several parts, so the feature count could "
                + "be too low and the joined feature could span unrelated regions."
        )
        XCTAssertEqual(
            row.whatToDo,
            "Import the GFF3 file again with this version, which keeps each such line as its own feature, then remove the "
                + "old track."
        )
    }

    func testAGFF3TrackOfPreview20261123ShowsThePlaceholderRowAndALaterBuildDoesNot() {
        let imported = record(
            AffectedResults.RecordName.annotationTrackImport, app: "Lungfish 2026.11.23 (15288)", inputs: ["/data/ph.gff3"]
        )
        XCTAssertTrue(ids(imported, .annotationTrackImport).contains(Self.placeholderID), "Preview 2026.11.23")
        let built = record(
            AffectedResults.RecordName.nativeBundleBuild, app: "Lungfish 2026.11.21 (15190)",
            inputs: ["/data/ref.fa", "/data/ph.gff3"]
        )
        XCTAssertEqual(AffectedResults.kind(of: built), .annotationTrackImport)
        XCTAssertTrue(ids(built, .annotationTrackImport).contains(Self.placeholderID), "bundle create --annotation")
        func held(_ build: Int) -> Bool {
            AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (\(build))", kind: .annotationTrackImport)
                .contains { $0.backlogID == Self.placeholderID }
        }
        XCTAssertTrue(held(15288))
        XCTAssertTrue(held(116), "f65e155b1, the first build that joined CDS lines by ID")
        XCTAssertFalse(held(115), "the build before it")
        XCTAssertFalse(held(15289), "the first build after Preview 2026.11.23")
        let bed = record(
            AffectedResults.RecordName.annotationTrackImport, app: "Lungfish 2026.11.23 (15288)", inputs: ["/data/p.bed"]
        )
        XCTAssertNil(AffectedResults.kind(of: bed), "a BED track has no GFF3 ID")
    }

    func testOnlyAnAnnotationImportShowsThePlaceholderRow() {
        for kind in AffectedResultKind.allCases where kind != .annotationTrackImport {
            let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (15288)", kind: kind).map(\.backlogID)
            XCTAssertFalse(ids.contains(Self.placeholderID), "\(kind)")
        }
    }

    // MARK: - The RNA-seq count table

    func testTheCountTableRowNamesItsKindBuildsFixAndWords() throws {
        let kind = try XCTUnwrap(AffectedResultKind(rawValue: Self.countTableKind), "the kind of a count table import")
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.countTableID })
        XCTAssertEqual(row.kinds, [kind])
        XCTAssertEqual(row.firstBuild, 13236, "1954e0f07, the first table import of lungfish import rnaseq")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 is the newest build without the refusal")
        XCTAssertEqual(row.fixCommit, "640fe77a8", "R2's refusal as it landed")
        XCTAssertEqual(
            row.sentence,
            "If this result was imported from a table of TPM, CPM or FPKM values, the version that imported it took "
                + "those values as counts with no warning, so DESeq2 and edgeR give false p-values on it."
        )
        XCTAssertEqual(
            row.whatToDo,
            "If so, import a table of counts, such as salmon's NumReads, or import the salmon folders themselves."
        )
    }

    func testAnRNASeqImportOfACountTableNamesTheKindAndOtherImportsDoNot() throws {
        let kind = try XCTUnwrap(AffectedResultKind(rawValue: Self.countTableKind), "the kind of a count table import")
        // `ImportRNASeqSubcommand.swift:96-100` records `unit` as text for a table and as null for salmon or single-cell folders.
        let table = record("RNA-seq import", app: "Lungfish 2026.11.23 (15288)", explicit: ["unit": .string("reads")])
        XCTAssertEqual(AffectedResults.kind(of: table), kind)
        XCTAssertEqual(ids(table, kind), [Self.countTableID])
        let estimated = record("RNA-seq import", app: "Lungfish 2026.11.21 (15190)", explicit: ["unit": .string("estimated")])
        XCTAssertEqual(ids(estimated, kind), [Self.countTableID], "salmon's NumReads in a table is a table too")
        let salmon = record("RNA-seq import", app: "Lungfish 2026.11.23 (15288)", explicit: ["unit": .null])
        XCTAssertNil(AffectedResults.kind(of: salmon), "salmon folders state their own unit")
        XCTAssertNil(AffectedResults.kind(of: record("RNA-seq import", app: "Lungfish 2026.11.23 (15288)")), "no unit")
        func held(_ build: Int) -> Bool {
            AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (\(build))", kind: kind)
                .contains { $0.backlogID == Self.countTableID }
        }
        XCTAssertTrue(held(13236))
        XCTAssertFalse(held(13235), "a build before the table import")
        XCTAssertFalse(held(15289), "the first build after Preview 2026.11.23")
    }

    func testOnlyACountTableImportShowsTheCountTableRow() {
        for kind in AffectedResultKind.allCases where kind.rawValue != Self.countTableKind {
            let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (15288)", kind: kind).map(\.backlogID)
            XCTAssertFalse(ids.contains(Self.countTableID), "\(kind)")
        }
    }
}
