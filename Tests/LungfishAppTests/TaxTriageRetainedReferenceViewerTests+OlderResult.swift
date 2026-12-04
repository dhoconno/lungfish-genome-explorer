// TaxTriageRetainedReferenceViewerTests+OlderResult.swift - The Inspector's words for a TaxTriage result with no kept reference
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GH40 (GitHub issue 40), row GH40-OLDER-RESULT-STEP. A result that an earlier version made holds no `download/`
// folder, because that version's cleanup deleted it, so the viewer finds no reference for its accessions. The Inspector's
// Extract Consensus is off for such a result, and its words name the step that lane W7-5 gave the viewer's "No reference"
// badge. Every other workflow and every other reason keeps its one sentence.

import XCTest
@testable import LungfishApp
import LungfishKit
@testable import LungfishWorkflow

extension TaxTriageRetainedReferenceViewerTests {
    /// What the Inspector says for a TaxTriage result whose reference is not provided.
    static let olderResultWords =
        "A validated reference sequence is required. An earlier version of Lungfish may have deleted this result's " +
        "references after the run. Run TaxTriage again on its samples in this version, which keeps them."

    func testAnOlderResultWithNoKeptReferenceSaysWhatToDoInTheInspector() throws {
        let result = root.appendingPathComponent("taxtriage-older", isDirectory: true)
        let sample = try layOutSample(in: result)
        // The cleanup of an earlier version deleted the whole `download/` folder, and no record names the FASTA.
        try FileManager.default.removeItem(at: sample.fasta.deletingLastPathComponent())
        try TaxTriageResult(
            config: config(outputDirectory: result), runtime: 1, exitCode: 0, outputDirectory: result,
            allOutputFiles: Self.retainedFiles(in: result)
        ).save()

        let provider = try openViewer(resultURL: result, sample: sample)

        let capabilities = try XCTUnwrap(provider.inspectorCapabilities, "\(provider.status)")
        XCTAssertEqual(capabilities.referenceValidation, .absent, "\(provider.status)")
        XCTAssertEqual(capabilities.availability(of: .consensus), .disabled(Self.olderResultWords))
    }

    func testOnlyATaxTriageResultWithNoReferenceGetsTheNextStep() {
        func capabilities(
            _ workflow: String, _ validation: ClassifierAlignmentInspectorCapabilities.ReferenceValidation
        ) -> ClassifierAlignmentInspectorCapabilities {
            .detachedEvidence(
                workflow: workflow, result: "result", sample: "S1", contig: "virus", bamPath: "/results/final.bam",
                indexPath: "/results/final.bam.bai", referenceValidation: validation, readGroups: []
            )
        }
        let required = "A validated reference sequence is required."

        // A TaxTriage result with no reference gets the step, on both controls that need a reference.
        let older = capabilities("TaxTriage", .absent)
        XCTAssertEqual(older.availability(of: .consensus), .disabled(Self.olderResultWords))
        XCTAssertEqual(older.availability(of: .referenceMismatch), .disabled(Self.olderResultWords))
        XCTAssertEqual(older.referenceMismatchExplanation, Self.olderResultWords)

        // Every other workflow and every other reason keeps its one sentence, and a validated reference stays on.
        for workflow in ["EsViritu", "NVD"] {
            XCTAssertEqual(capabilities(workflow, .absent).availability(of: .consensus), .disabled(required), workflow)
        }
        // An unavailable reference gives its own reason and step (CLASSIFIER-REFERENCE-UNAVAILABLE-REASON-HIDDEN), not this one.
        let unreadable = capabilities("TaxTriage", .unavailable("The requested FASTA record is unavailable."))
        XCTAssertEqual(unreadable.availability(of: .consensus), .disabled(
            required + " The requested FASTA record is unavailable. Put back the FASTA the run used, or run the classification again."
        ))
        XCTAssertEqual(capabilities("TaxTriage", .structural).availability(of: .consensus), .available)
        XCTAssertEqual(capabilities("TaxTriage", .md5).availability(of: .consensus), .available)

        // The step is the one the viewer's "No reference" badge gives.
        let step = "Run TaxTriage again on its samples in this version, which keeps them."
        XCTAssertTrue(ReadTrackRenderer.noReferenceBadgeTooltip.hasSuffix(step))
        XCTAssertTrue(Self.olderResultWords.hasSuffix(step))
    }
}
