// ProvenanceInspectorCountTableAffectedTests.swift - The Inspector reads the kind of an RNA-seq count table import
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFF2, row RNASEQ-IMPORT-TPM-AS-COUNTS. An RNA-seq result is a registered kind with no sidebar type of its own, so its
// item is a `.registeredBundle` (`SidebarItem.swift:69-72`). `import rnaseq` writes its record with the result
// (`ImportRNASeqSubcommand.swift:123-124`), as the adopt of a plan run does, so the Inspector reads the kind from that record.

import XCTest
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorCountTableAffectedTests: XCTestCase {
    private func item(_ type: SidebarItemType?) -> ProvenanceInspectableItem {
        ProvenanceInspectableItem(
            url: URL(fileURLWithPath: "/tmp/affected-count-table-test"), sidebarType: type, contentMode: .genomics,
            displayName: "result"
        )
    }

    private func importRecord(unit: ParameterValue) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "RNA-seq import"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.23 (15288)")
        envelope.options = ProvenanceOptions(explicit: ["unit": unit])
        return envelope
    }

    private func kind(_ item: ProvenanceInspectableItem, _ envelope: ProvenanceEnvelope?) -> String? {
        ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)?.rawValue
    }

    func testARegisteredBundleTakesTheCountTableKindFromAnImportOfATable() {
        XCTAssertEqual(kind(item(.registeredBundle), importRecord(unit: .string("reads"))), "rnaSeqCountTableImport")
        XCTAssertNil(kind(item(.registeredBundle), importRecord(unit: .null)), "salmon folders")
        XCTAssertEqual(
            kind(item(.registeredBundle), ProvenanceEnvelope.fixture(workflowName: AffectedResults.RecordName.rnaSeqAdopt)),
            "rnaSeqPlanRun", "the adopt of a plan run keeps its kind"
        )
    }
}
