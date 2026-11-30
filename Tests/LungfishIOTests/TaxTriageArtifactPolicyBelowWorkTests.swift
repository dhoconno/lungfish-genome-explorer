// TaxTriageArtifactPolicyBelowWorkTests.swift - The kept reference FASTA is the one under the run's own download folder
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W9-1 (TT-ARTIFACT-POLICY-PARENT-ONLY). `TaxTriageOutputArtifactPolicy` keeps one file of the pruned
// `download/` folder, `<sample>.dwnld.references.fasta` (TAXTRIAGE-REF-FASTA). It checked only the folder that holds the
// file and ignored the output folder, so a FASTA in a `download/` folder below `work/` counted as a retained output too.
// The collector runs after `work/` is deleted, so no run reached that today, and nothing pinned it. The check now reads
// the path under the output folder, as `isPrunedIntermediatePath` does.

import XCTest
import LungfishTestSupport
@testable import LungfishIO

final class TaxTriageArtifactPolicyBelowWorkTests: XCTestCase {
    private typealias Policy = TaxTriageOutputArtifactPolicy

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "taxtriage-artifact-policy")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private let fastaName = "S1.dwnld.references.fasta"

    /// A FASTA that a process left in a `download/` folder inside `work/` or `workflow-source/` is an intermediate of the
    /// run, which the cleanup deletes, and is not the file the result keeps.
    func testAReferenceFASTAInADownloadFolderBelowWorkIsNotRetained() {
        let output = root.appendingPathComponent("run", isDirectory: true)
        let kept = output.appendingPathComponent("download/\(fastaName)")
        let belowWork = output.appendingPathComponent("work/ab/cd1234/download/\(fastaName)")
        let belowWorkflowSource = output.appendingPathComponent("workflow-source/taxtriage/download/\(fastaName)")

        XCTAssertTrue(Policy.isRetainedOutputFile(kept, outputDirectory: output), "the run's own FASTA is kept")
        XCTAssertFalse(
            Policy.isRetainedOutputFile(belowWork, outputDirectory: output),
            "a FASTA in a download/ folder below work/ is an intermediate, not the kept file"
        )
        XCTAssertFalse(
            Policy.isRetainedOutputFile(belowWorkflowSource, outputDirectory: output),
            "a FASTA in a download/ folder below workflow-source/ is an intermediate, not the kept file"
        )
        XCTAssertEqual(
            Policy.filterRetainedOutputFiles([kept, belowWork, belowWorkflowSource], outputDirectory: output), [kept]
        )
    }

    /// True at the base and after. A batch keeps each sample's FASTA at `<batch>/<sample>/download/`, a path with no
    /// output folder keeps the file as before, and the taxonomy dumps beside the FASTA are still pruned.
    func testTheBatchLayoutAndAPathWithNoOutputFolderStillKeepTheFASTA() {
        let batch = root.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let sampleFASTA = batch.appendingPathComponent("S1/download/\(fastaName)")

        XCTAssertTrue(Policy.isRetainedOutputFile(sampleFASTA, outputDirectory: batch), "a batch keeps each sample's FASTA")
        XCTAssertTrue(Policy.isRetainedOutputFile(sampleFASTA), "a path with no output folder keeps the file as before")
        XCTAssertFalse(
            Policy.isRetainedOutputFile(batch.appendingPathComponent("S1/download/names.dmp"), outputDirectory: batch),
            "the taxonomy dumps of download/ are pruned"
        )
        XCTAssertFalse(
            Policy.isRetainedOutputFile(batch.appendingPathComponent("S1/work/\(fastaName)"), outputDirectory: batch),
            "a file of work/ is pruned whatever its name"
        )
    }
}
