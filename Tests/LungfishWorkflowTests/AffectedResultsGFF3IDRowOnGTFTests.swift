// AffectedResultsGFF3IDRowOnGTFTests.swift - The placeholder ID row shows on GFF3 tracks only (AFFECTED-GFF3-ID-DOT-ROW-ON-GTF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane X4-1 row 2 (AFFECTED-GFF3-ID-DOT-ROW-ON-GTF, review AFF2:64). The import joined GFF3 lines whose `ID=` was "." or
/// empty. A GTF line names its feature by `gene_id` and `transcript_id` and carries no `ID=`, so an import or a bundle build
/// that read a GTF file and no GFF3 file shows no placeholder row. The same-site row speaks of GFF3 and GTF files and stays.
final class AffectedResultsGFF3IDRowOnGTFTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private let placeholder = "MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES"
    private let sameSite = "ANNOT-IMPORT-SAME-SITE-DEDUP"

    private func record(
        _ workflow: String, app: String = "Lungfish 2026.11.23 (15288)", format: String? = nil, inputs: [String]
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: format.map { ["format": .string($0)] } ?? [:])
        envelope.files = inputs.map {
            ProvenanceFileDescriptor(
                path: $0, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: .input
            )
        }
        return envelope
    }

    /// The rows the record shows under the kind it names, as the Inspector asks for them.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testAGTFTrackShowsNoPlaceholderIDRow() {
        let gtf: [(String, ProvenanceEnvelope)] = [
            ("a GTF import", record(Name.annotationTrackImport, inputs: ["/data/genes.gtf"])),
            ("a gzipped GTF import", record(Name.annotationTrackImport, inputs: ["/data/genes.GTF.gz"])),
            ("a GTF import named by its format", record(Name.annotationTrackImport, format: "gtf", inputs: [])),
            ("a bundle built with a GTF file", record(Name.nativeBundleBuild, inputs: ["/data/ref.fa", "/data/genes.gtf"])),
        ]
        for (name, envelope) in gtf {
            XCTAssertEqual(AffectedResults.kind(of: envelope), .annotationTrackImport, name)
            XCTAssertFalse(shown(envelope).contains(placeholder), name)
        }
    }

    func testAGFF3TrackStillShowsThePlaceholderIDRow() {
        let gff3: [(String, ProvenanceEnvelope)] = [
            ("a GFF3 import", record(Name.annotationTrackImport, inputs: ["/data/genes.gff3"])),
            ("a gzipped .gff import", record(Name.annotationTrackImport, inputs: ["/data/genes.gff.gz"])),
            ("a GFF3 import named by its format", record(Name.annotationTrackImport, format: "gff3", inputs: [])),
            ("a bundle built with a GFF3 file", record(Name.nativeBundleBuild, inputs: ["/data/ref.fa", "/data/genes.gff3"])),
            ("a bundle built with a GTF and a GFF3 file", record(
                Name.nativeBundleBuild, inputs: ["/data/ref.fa", "/data/a.gtf", "/data/b.gff3"]
            )),
        ]
        for (name, envelope) in gff3 {
            XCTAssertTrue(shown(envelope).contains(placeholder), name)
        }
    }

    func testAGTFTrackOfPreview20261116KeepsTheSameSiteRow() {
        let gtf = record(Name.annotationTrackImport, app: "Lungfish 2026.11.16 (14223)", inputs: ["/data/genes.gtf"])
        // GXI's row (landing 47b) reads GFF3 and GTF tracks of that build too.
        let exonChildren = "GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID"
        XCTAssertEqual(shown(gtf), [sameSite, exonChildren, "GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED"], "the same-site row speaks of GFF3 and GTF files")
        let gff3 = record(Name.annotationTrackImport, app: "Lungfish 2026.11.16 (14223)", inputs: ["/data/genes.gff3"])
        XCTAssertEqual(shown(gff3), [sameSite, exonChildren, placeholder, "GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED"])
    }
}
