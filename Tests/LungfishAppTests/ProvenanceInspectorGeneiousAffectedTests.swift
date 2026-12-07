// ProvenanceInspectorGeneiousAffectedTests.swift - The Inspector names the kind of a decoded Geneious import
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFF of backlog zero (2026-11-29, GENEIOUS-XML-INTERVAL-PLUS-ONE). A reference bundle has the sidebar type
// `.referenceBundle`, which reads only the kinds the Inspector lists from the bundle's own record. A bundle a Geneious import
// decoded from a Geneious document names its kind there, and the kind is named by its raw value, so the test builds at the
// lane's base, where the kind does not exist.

import XCTest
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorGeneiousAffectedTests: XCTestCase {
    private let geneiousID = "GENEIOUS-XML-INTERVAL-PLUS-ONE"
    private let packedID = "GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE"

    private func item(_ type: SidebarItemType?) -> ProvenanceInspectableItem {
        ProvenanceInspectableItem(
            url: URL(fileURLWithPath: "/tmp/affected-geneious-test"), sidebarType: type, contentMode: .genomics,
            displayName: "Example"
        )
    }

    private func record(app: String = "Lungfish 2026.11.23 (15288)", sourceRelativePath: String) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture(workflowName: "Geneious Import", toolName: "Geneious Import")
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: ["source_relative_path": .string(sourceRelativePath)])
        return envelope
    }

    /// The backlog ids the Warnings of a lookup of `item` that found `envelope` show.
    private func shown(_ item: ProvenanceInspectableItem, _ envelope: ProvenanceEnvelope) -> [String] {
        let model = ProvenanceInspectorViewModel()
        model.resolvedEnvelope = envelope
        model.applyAffectedResults(kind: ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope))
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }
            .compactMap { warning in AffectedResults.rows.first { $0.words == warning.message }?.backlogID }
    }

    func testAReferenceBundleOfADecodedGeneiousDocumentShowsTheRow() {
        let decoded = record(sourceRelativePath: "Example.geneious")
        XCTAssertEqual(
            ProvenanceInspectorViewModel.affectedResultKind(for: item(.referenceBundle), envelope: decoded)?.rawValue,
            "geneiousReferenceImport"
        )
        XCTAssertEqual(shown(item(.referenceBundle), decoded), [geneiousID, packedID])
        XCTAssertEqual(shown(item(.referenceBundle), record(app: "Lungfish 2026.11.22 (15276)", sourceRelativePath: "a.xml")),
                       [geneiousID, packedID], "Preview 2026.11.22")
    }

    /// Lane C-CLIP-AFF, review C-GENEIOUS-2 ruling Q6. Preview 2026.11.25 lacks the fix of a feature across the origin of a
    /// circular sequence in a packed export, which the older XML row (it ended at 15288) no longer shows beside it.
    func testAReferenceBundleOfAGeneiousImportOfPreview20261125ShowsThePackedRowAlone() {
        let decoded = record(app: "Lungfish 2026.11.25 (18076)", sourceRelativePath: "Packed.geneious")
        XCTAssertEqual(shown(item(.referenceBundle), decoded), [packedID])
        XCTAssertEqual(shown(item(nil), decoded), [packedID], "a track source reads its own record the same way")
        XCTAssertEqual(
            shown(item(.referenceBundle), record(app: "Lungfish 2026.11.25 (18076)", sourceRelativePath: "refs/reference.fa")), [],
            "a standalone reference"
        )
    }

    func testAStandaloneReferenceOrALaterBuildShowsNoRow() {
        XCTAssertEqual(shown(item(.referenceBundle), record(sourceRelativePath: "refs/reference.fa")), [])
        XCTAssertEqual(shown(item(.referenceBundle), record(app: "Lungfish 2026.11.23 (dev)", sourceRelativePath: "E.geneious")),
                       [], "a dev build")
    }
}
