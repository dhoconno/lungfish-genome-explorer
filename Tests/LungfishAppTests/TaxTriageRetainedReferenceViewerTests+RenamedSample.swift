// TaxTriageRetainedReferenceViewerTests+RenamedSample.swift - A sample the pipeline renames keeps its reference in the viewer
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GH40 (GitHub issue 40), row GH40-RENAMED-SAMPLE-PROBE. The pipeline names a sample's reference FASTA with the name
// its samplesheet check gives the sample (`TaxTriageSample.pipelineName(of:)`), which can differ from the name a person
// typed. The viewer looks the FASTA up with the database row's sample, and the reports and so the database use the
// pipeline's name (`TaxTriageControlMatch.swift:10`). This case gives a typed name with a space, a dot and brackets and
// asserts that the viewer still finds the FASTA and that Extract Consensus is on.

import XCTest
@testable import LungfishWorkflow

extension TaxTriageRetainedReferenceViewerTests {
    func testASampleThePipelineRenamesStillDrawsItsReferenceBases() throws {
        let typed = "Patient 12.A (rep+1)"
        let pipelineName = TaxTriageSample.pipelineName(of: typed)
        XCTAssertEqual(pipelineName, "Patient_12.A_rep1", "the space becomes an underscore and the brackets and the plus go")

        let result = root.appendingPathComponent("taxtriage-renamed", isDirectory: true)
        let sample = try layOutSample(in: result, id: pipelineName)
        try TaxTriageResult(
            config: config(outputDirectory: result, typedName: typed), runtime: 1, exitCode: 0, outputDirectory: result,
            allOutputFiles: Self.retainedFiles(in: result)
        ).save()

        try assertViewerDrawsReference(resultURL: result, sample: sample)
    }
}
