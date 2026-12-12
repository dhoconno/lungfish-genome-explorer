// ProvenanceInspectorAcrossOriginOrderAffectedTests.swift - The Inspector shows the rows of GFF3 parts across a circular origin
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFF1 item 1 (GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS and GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART). A
// reference bundle has the sidebar type `.referenceBundle`, which reads only the kinds the Inspector lists from the bundle's
// own record. A GenBank download whose NCBI GFF3 track was built names a kind of its own, `genBankDownloadGFF3Track`, which
// the Inspector has to list, so the test names it by its raw value and builds at the lane's base.

import XCTest
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorAcrossOriginOrderAffectedTests: XCTestCase {
    private let rowIDs = ["GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS", "GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART"]

    private let bundle = ProvenanceInspectableItem(
        url: URL(fileURLWithPath: "/tmp/affected-across-origin-order-test"), sidebarType: .referenceBundle, contentMode: .genomics,
        displayName: "Example"
    )

    private func file(_ path: String, _ role: FileRole) -> ProvenanceFileDescriptor {
        ProvenanceFileDescriptor(path: path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: role)
    }

    /// The backlog ids the Warnings of a lookup of the bundle that found `envelope` show.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        let model = ProvenanceInspectorViewModel()
        model.resolvedEnvelope = envelope
        model.applyAffectedResults(kind: ProvenanceInspectorViewModel.affectedResultKind(for: bundle, envelope: envelope))
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }
            .compactMap { warning in AffectedResults.rows.first { $0.words == warning.message }?.backlogID }
    }

    func testAGenBankDownloadWithItsNCBIGFF3TrackShowsBothRows() {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "gui-genbank-download"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.27 (18228)")
        envelope.steps = [ProvenanceStep(
            toolName: "AnnotationDatabase.createFromGFF3", inputs: [file("/tmp/x/record.gff3", .input)],
            outputs: [file("/tmp/affected-across-origin-order-test/annotations/ncbi_gff3_annotations.db", .output)], exitStatus: 0
        )]
        XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(for: bundle, envelope: envelope)?.rawValue,
                       "genBankDownloadGFF3Track")
        XCTAssertEqual(shown(envelope), rowIDs, "Stable 2026.11.27")
    }

    func testAReferenceBundleOfAGFF3ImportShowsBothRows() {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = AffectedResults.RecordName.annotationTrackImport
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.26 (18222)")
        envelope.files = [file("/data/genes.gff3", .input)]
        XCTAssertEqual(shown(envelope), rowIDs, "Preview 2026.11.26")
    }
}
