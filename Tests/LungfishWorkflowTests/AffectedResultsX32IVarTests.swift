// AffectedResultsX32IVarTests.swift - The older iVar merge row needs an annotation file (AFFECTED-IVAR-CODON-MERGE-OLD-ROW-NO-GFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane X3-2, AFFECTED-IVAR-CODON-MERGE-OLD-ROW-NO-GFF (tsv:338). The older IVAR-CODON-MERGE row had the broad
/// `variantCalls` kind, so builds 1728 to 12972 and Stable 2026.11.14 (13927) showed it on calls made with no annotation
/// file, where iVar merged no codons. AFF3 gave IVAR-CODON-MERGE-EDGES the kind of calls whose iVar step got `-g`, and the
/// older row takes the same kind.
final class AffectedResultsX32IVarTests: XCTestCase {
    private func ivarCalls(app: String, annotated: Bool) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = AffectedResults.RecordName.variantsCall
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        let argv = ["/tools/ivar", "variants", "-p", "p", "-q", "20", "-r", "ref.fa"] + (annotated ? ["-g", "genes.gff3"] : [])
        envelope.steps = [ProvenanceStep(
            toolName: "ivar", toolVersion: "1.4", argv: argv, inputs: [], outputs: [], exitStatus: 0, wallTimeSeconds: 1,
            stderr: nil, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )]
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private let builds = ["Lungfish 2026.11.7 (12972)", "Lungfish 2026.11.14 (13927)", "Lungfish 2026.11.3 (12803)"]

    func testCallsMadeWithNoAnnotationFileShowNoOlderMergeRow() {
        for app in builds {
            XCTAssertFalse(shown(ivarCalls(app: app, annotated: false)).contains("IVAR-CODON-MERGE"), "\(app) merged no codons")
        }
        XCTAssertEqual(
            shown(ivarCalls(app: "Lungfish 2026.11.7 (12972)", annotated: false)), ["ANNOT-EXPORT-MISSING-TRACK"],
            "the row of the left-out track stays"
        )
    }

    func testCallsMadeWithAnAnnotationFileStillShowIt() {
        for app in builds {
            XCTAssertTrue(shown(ivarCalls(app: app, annotated: true)).contains("IVAR-CODON-MERGE"), app)
        }
    }
}
