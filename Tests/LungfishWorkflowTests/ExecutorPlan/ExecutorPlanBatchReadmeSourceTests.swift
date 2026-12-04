// ExecutorPlanBatchReadmeSourceTests.swift - Step 1 of a batch README says where a source that does not start with / is
// (backlog-zero lane W3B-10, README-SOURCE-BELOW-PLAN-FOLDER)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// A made GTF's `source` in `staging-files.json` is a path inside the plan folder, such as `made/<key>/genes.gtf`, and every
/// other source is a full path on the Mac. Step 1 of the HTCondor route says to copy each source, so it says where a source
/// that does not start with / is. The text is read with its hard line breaks joined, so a new wrap does not move the pin.
final class ExecutorPlanBatchReadmeSourceTests: XCTestCase {
    private static let sentence = "A source that does not start with / is inside this folder."
    private static let layout = ExecutorPlanStagingLayout(folder: "/staging/groups/g/1/lge-test", batch: "batch-1")
    private static let image = ExecutorPlanImageFile(fileName: "lge-tools.sif", sha256: String(repeating: "d", count: 64), size: 100)

    private func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// Red first: step 1 of the schema 1 README, with and without staged reads, and of the schema 2 README, says where a
    /// source that does not start with / is, right after the sentence that says to copy each source.
    func testStepOneOfEachReadmeSaysWhereARelativeSourceIs() {
        let step = "copy or link that source to the file's stagingPath, below \(Self.layout.folder). " + Self.sentence
        for stagedReads in [false, true] {
            let text = flat(ExecutorPlanBatchReadme.text(layout: Self.layout, image: Self.image, maxJobs: 10, stagedReads: stagedReads))
            XCTAssertTrue(text.contains(step), "stagedReads \(stagedReads): \(text)")
        }
        let two = flat(ExecutorPlanBatchReadme.schemaTwoText(
            layout: Self.layout, image: Self.image, maxJobs: 10, home: [], staged: [], placements: []))
        XCTAssertTrue(two.contains(step), two)
    }
}
