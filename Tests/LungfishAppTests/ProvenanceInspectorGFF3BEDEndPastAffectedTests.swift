// ProvenanceInspectorGFF3BEDEndPastAffectedTests.swift - The Inspector shows the row of a GFF3 or BED end cut at a circular record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane C-CLIP-AFF, review C-CLIP ruling R2 (GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED). A reference bundle has the sidebar type
// `.referenceBundle`, which reads only the kinds the Inspector lists from the bundle's own record. A bundle built with a BED
// file names a kind of its own, `annotationBEDBundleBuild`, which the Inspector has to list, so the test names it by its raw value
// and builds at the lane's base, where the kind does not exist.

import XCTest
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorGFF3BEDEndPastAffectedTests: XCTestCase {
    private let rowID = "GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED"

    private func item(_ type: SidebarItemType?) -> ProvenanceInspectableItem {
        ProvenanceInspectableItem(
            url: URL(fileURLWithPath: "/tmp/affected-gff3-bed-end-past-test"), sidebarType: type, contentMode: .genomics,
            displayName: "Example"
        )
    }

    private func record(_ workflow: String, app: String = "Lungfish 2026.11.25 (18076)", inputs: [String]) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.files = inputs.map {
            ProvenanceFileDescriptor(
                path: $0, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: .input
            )
        }
        return envelope
    }

    private func kind(_ item: ProvenanceInspectableItem, _ envelope: ProvenanceEnvelope) -> String? {
        ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)?.rawValue
    }

    /// The backlog ids the Warnings of a lookup of `item` that found `envelope` show.
    private func shown(_ item: ProvenanceInspectableItem, _ envelope: ProvenanceEnvelope) -> [String] {
        let model = ProvenanceInspectorViewModel()
        model.resolvedEnvelope = envelope
        model.applyAffectedResults(kind: ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope))
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }
            .compactMap { warning in AffectedResults.rows.first { $0.words == warning.message }?.backlogID }
    }

    func testAReferenceBundleOfAGFF3ImportShowsTheRow() {
        let imported = record(AffectedResults.RecordName.annotationTrackImport, inputs: ["/data/genes.gff3"])
        XCTAssertEqual(kind(item(.referenceBundle), imported), "annotationTrackImport")
        XCTAssertEqual(shown(item(.referenceBundle), imported), [rowID], "Preview 2026.11.25")
    }

    func testAReferenceBundleBuiltWithABEDFileNamesItsKindAndShowsTheRow() {
        let built = record(AffectedResults.RecordName.nativeBundleBuild, inputs: ["/data/ref.fa", "/data/sites.bed"])
        XCTAssertEqual(kind(item(.referenceBundle), built), "annotationBEDBundleBuild")
        XCTAssertEqual(shown(item(.referenceBundle), built), [rowID])
    }

    func testABEDFileAttachedToABundleAndALaterBuildShowNoRow() {
        let attached = record(AffectedResults.RecordName.annotationTrackImport, inputs: ["/data/primers.bed"])
        XCTAssertNil(kind(item(.referenceBundle), attached), "an attached BED file is stored as it stands")
        XCTAssertEqual(shown(item(.referenceBundle), attached), [])
        let later = record(
            AffectedResults.RecordName.annotationTrackImport, app: "Lungfish 2026.11.25 (dev)", inputs: ["/data/genes.gff3"]
        )
        XCTAssertEqual(shown(item(.referenceBundle), later), [], "a dev build names no build")
    }
}
