// AffectedResultsGFF3BEDEndPastTests.swift - The affected row of GFF3 and BED imports that cut an end past a circular record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane C-CLIP-AFF, review C-CLIP ruling R2 (GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED). Up to Preview 2026.11.25 (18076) a
/// GFF3 import cut a feature whose end ran past a circular record's length at the last base, and a bundle built with a BED
/// file did the same (`NativeBundleBuilder.clipBEDCoordinates`), with no words. C-CLIP's `60035495f` (build 18141, with its
/// review fold B1) fixed the import route, and the row's fix commit is the attach route's, C-CLIP-ROUTES' `ba05ea02b`
/// (build 18196), the last route this row names to stop cutting (C-CLIP-AFF review SF-2). A record cannot show whether a feature ran past the end or whether its record is circular, so the
/// row is broad by kind and its first sentence carries the condition. The GFF3 and GTF kind is `annotationTrackImport`. The
/// kind of `annotationBEDTrackOneLine` belongs to another fix (ANNOTATION-BED-CRLF-ONE-LINE, a BED track whose database holds
/// a carriage return), so a bundle built with a BED file names a kind of its own, `annotationBEDBundleBuild`. The tests name
/// that kind by its raw value, so they build at the lane's base, where the kind does not exist.
final class AffectedResultsGFF3BEDEndPastTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private let rowID = "GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED"
    private let published = "Lungfish 2026.11.25 (18076)"

    private func bedKind() throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: "annotationBEDBundleBuild"), "the kind of a bundle built with a BED file")
    }

    private func theRow() throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, "the row of \(rowID)")
    }

    private func record(
        _ workflow: String, app: String = "Lungfish 2026.11.25 (18076)", argv: [String] = [], inputs: [String] = []
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = argv
        envelope.files = inputs.map {
            ProvenanceFileDescriptor(
                path: $0, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: .input
            )
        }
        return envelope
    }

    /// The backlog ids of the rows a record shows, as the Inspector asks for the kind the record names.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesItsKindsBuildsFixAndWords() throws {
        let row = try theRow()
        XCTAssertEqual(row.kinds, [.annotationTrackImport, try bedKind()])
        XCTAssertFalse(row.kinds.contains(.annotationBEDTrackOneLine), "that kind is a BED track kept as one line, another fix")
        XCTAssertNil(row.firstBuild, "no build is measured as the first to cut an end at the last base, so it is unsettled")
        XCTAssertEqual(row.lastBuild, 18076, "Preview 2026.11.25 is the newest build without the fix")
        XCTAssertEqual(row.fixCommit, "ba05ea02b", "lane C-CLIP-ROUTES, the last route this row names to stop cutting")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["ba05ea02b"], 18196, "git rev-list --count ba05ea02b")
        XCTAssertTrue(row.sentence.hasPrefix(
            "A GFF3 or BED file imported by an earlier build can hold a feature whose end runs past the end of a circular sequence"
        ), "the first sentence carries the condition")
        XCTAssertEqual(
            row.sentence,
            "A GFF3 or BED file imported by an earlier build can hold a feature whose end runs past the end of a circular "
                + "sequence, such as a gene across the origin, and that build cut the feature at the sequence's last base and "
                + "said nothing, so its bases after the origin are missing from the annotation track and from every "
                + "extraction of it."
        )
        XCTAssertEqual(
            row.whatToDo,
            "If a feature in your file ran past the end, import the sequence again from its GenBank record with the file, "
                + "and if none did, nothing changed."
        )
        // The words name one route (C-CLIP-AFF review R2): attaching the file again adds a track beside the cut one.
        XCTAssertFalse(row.words.lowercased().contains("attach"))
    }

    /// A track a GFF3 or GTF import wrote, and a bundle built with a GFF3 file, name the import kind and show the row.
    func testAGFF3OrGTFImportShowsTheRowAtPreview20261125AndBefore() {
        let records: [(String, ProvenanceEnvelope)] = [
            ("a GFF3 track", record(Name.annotationTrackImport, inputs: ["/data/genes.gff3"])),
            ("a gzipped GTF track", record(Name.annotationTrackImport, inputs: ["/data/genes.gtf.gz"])),
            ("a bundle built with a GFF file", record(Name.nativeBundleBuild, inputs: ["/data/ref.fa", "/data/genes.gff"])),
            ("a GFF3 track of Preview 2026.11.16", record(
                Name.annotationTrackImport, app: "Lungfish 2026.11.16 (14223)", inputs: ["/data/genes.gff3"]
            )),
        ]
        for (name, envelope) in records {
            XCTAssertEqual(AffectedResults.kind(of: envelope), .annotationTrackImport, name)
            XCTAssertTrue(shown(envelope).contains(rowID), name)
        }
        XCTAssertEqual(shown(records[0].1), [rowID], "the older annotation rows end at 15288, so Preview 2026.11.25 shows this one")
    }

    /// A bundle built with a BED file clipped each end at the record's last base, which `annotationBEDTrackOneLine` does not name.
    func testABundleBuiltWithABEDFileNamesItsOwnKindAndShowsTheRow() throws {
        let bed = try bedKind()
        let built = record(Name.nativeBundleBuild, inputs: ["/data/ref.fa", "/data/sites.bed"])
        XCTAssertEqual(AffectedResults.kind(of: built), bed)
        XCTAssertEqual(shown(built), [rowID])
        XCTAssertEqual(
            AffectedResults.rows(forAppVersion: published, kind: .annotationBEDTrackOneLine).map(\.backlogID), [],
            "the BED line-end row ended at 15288 and is another fix"
        )
        // `lungfish import fasta --annotations x.bed` built the bundle with NativeBundleBuilder before 51b7d6a96 (build 9161),
        // and attached the track after it, which stores a BED end as it stands.
        let argv = ["lungfish-cli", "import", "fasta", "/data/ref.fa", "--annotations", "/data/sites.bed"]
        let before = record(Name.importFasta, app: "Lungfish 2026.10.18 (9035)", argv: argv, inputs: ["/data/ref.fa"])
        XCTAssertEqual(AffectedResults.kind(of: before), bed, "built by NativeBundleBuilder")
        XCTAssertEqual(shown(before), [rowID])
        let after = record(Name.importFasta, app: "Lungfish 2026.10.20 (9488)", argv: argv, inputs: ["/data/ref.fa"])
        XCTAssertNil(AffectedResults.kind(of: after), "attached with createFromBED, which clips no end")
        let plain = record(
            Name.importFasta, app: "Lungfish 2026.10.18 (9035)", argv: Array(argv.dropLast(2)), inputs: ["/data/ref.fa"]
        )
        XCTAssertNil(AffectedResults.kind(of: plain), "no annotation file named")
    }

    /// A record of another kind shows no row, and the kinds that do not name it are not read.
    func testARecordOfAnotherKindShowsNoRow() throws {
        XCTAssertNil(
            AffectedResults.kind(of: record(Name.annotationTrackImport, inputs: ["/data/primers.bed"])),
            "a BED file attached to a bundle is stored as it stands, with no cut"
        )
        XCTAssertNil(AffectedResults.kind(of: record(Name.nativeBundleBuild, inputs: ["/data/ref.fa"])), "no annotation file")
        XCTAssertNil(AffectedResults.kind(of: record(Name.nativeBundleBuild, inputs: ["/data/ref.fa", "/data/genes.gb"])))
        XCTAssertEqual(shown(record("Geneious Import")), [], "a Geneious import has its own row")
        let kinds = try theRow().kinds
        for kind in AffectedResultKind.allCases where !kinds.contains(kind) {
            let ids = AffectedResults.rows(forAppVersion: published, kind: kind).map(\.backlogID)
            XCTAssertFalse(ids.contains(rowID), "\(kind)")
        }
    }

    /// The row holds every build up to Preview 2026.11.25, and a candidate packaged before the fix, but not the fix.
    func testTheRowHoldsPreview20261125AndACandidateBeforeTheFixButNotTheFix() throws {
        let row = try theRow()
        XCTAssertTrue(row.holds(build: 18076))
        XCTAssertTrue(row.holds(build: 54), "no first build is settled")
        XCTAssertFalse(row.holds(build: 18077), "the first build after Preview 2026.11.25")
        XCTAssertTrue(row.mayHold(build: 18076))
        XCTAssertTrue(row.mayHold(build: 18195), "a candidate before ba05ea02b")
        XCTAssertFalse(row.mayHold(build: 18196), "ba05ea02b")
    }
}
