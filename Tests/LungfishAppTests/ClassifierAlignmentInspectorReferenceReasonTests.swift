// ClassifierAlignmentInspectorReferenceReasonTests.swift - The Inspector names why a classifier reference failed and the step
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row CLASSIFIER-REFERENCE-UNAVAILABLE-REASON-HIDDEN (lane W3B-12). A replaced FASTA, or one whose record length or M5
// does not match the BAM, made the Inspector say only "A validated reference sequence is required." The validator's reason
// sat unread in `.unavailable(String)`. The disabled words now hold that reason and the step.

import XCTest
@testable import LungfishApp
import LungfishKit

@MainActor
final class ClassifierAlignmentInspectorReferenceReasonTests: XCTestCase {
    private func capabilities(
        _ workflow: String, _ validation: ClassifierAlignmentInspectorCapabilities.ReferenceValidation
    ) -> ClassifierAlignmentInspectorCapabilities {
        .detachedEvidence(
            workflow: workflow, result: "result", sample: "S1", contig: "virus", bamPath: "/results/final.bam",
            indexPath: "/results/final.bam.bai", referenceValidation: validation, readGroups: [],
            status: .available(referenceStrength: "unavailable", reason: nil)
        )
    }

    /// Each of the validator's three reasons reaches both controls that need a reference, with the step after it.
    func testAnUnavailableReferenceSaysItsReasonAndTheStep() {
        let reasons = [
            "The FASTA record length does not match the selected BAM contig.",
            "The FASTA record M5 checksum does not match the BAM header.",
            "The requested FASTA record is unavailable.",
        ]
        for workflow in ["EsViritu", "TaxTriage", "NVD"] {
            for reason in reasons {
                let words = "A validated reference sequence is required. " + reason
                    + " Put back the FASTA the run used, or run the classification again."
                let shown = capabilities(workflow, .unavailable(reason))
                XCTAssertEqual(shown.availability(of: .consensus), .disabled(words), "\(workflow): \(reason)")
                XCTAssertEqual(shown.availability(of: .referenceMismatch), .disabled(words), "\(workflow): \(reason)")
                XCTAssertEqual(shown.referenceMismatchExplanation, words, "\(workflow): \(reason)")
            }
        }
    }

    /// Pin: a reference that is not provided keeps its words, and a validated one stays on.
    func testAnAbsentOrValidatedReferenceKeepsItsWords() {
        XCTAssertEqual(
            capabilities("EsViritu", .absent).availability(of: .consensus),
            .disabled("A validated reference sequence is required.")
        )
        XCTAssertEqual(capabilities("EsViritu", .structural).availability(of: .consensus), .available)
        XCTAssertEqual(capabilities("EsViritu", .md5).availability(of: .consensus), .available)
    }
}
