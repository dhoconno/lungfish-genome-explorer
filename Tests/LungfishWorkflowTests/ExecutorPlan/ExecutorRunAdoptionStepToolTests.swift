// ExecutorRunAdoptionStepToolTests.swift - The adopt compares each step's recorded tool with the tool the plan pins
// (backlog zero, lane W1-7, row ADOPT-STEP-TOOL-NOT-COMPARED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionStepToolTests: XCTestCase {
    private typealias Fixture = SchemaTwoReturnedFolder
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionStepTool")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// The salmon step of `Fixture.plan()` is step 1, and the plan pins salmon 1.10.3 build h45fbf2d_4 for it.
    private func assertRefused(
        _ name: String, naming named: String, line: UInt = #line, edit: (inout ExecutorToolRecord?) -> Void
    ) throws {
        var returned = try Fixture.make(root: root, name: name)
        edit(&returned.record.steps[1].tool)
        try returned.write()
        let refusal = schemaTwoCountsRefusal(returned.folder, line: line)
        XCTAssertEqual(refusal?.field, "steps[1].tool", name, line: line)
        XCTAssertTrue(refusal?.cause.contains(named) == true, "\(name): \(refusal?.cause ?? "adopted")", line: line)
        XCTAssertTrue(
            refusal?.cause.contains("the plan pins salmon 1.10.3 build h45fbf2d_4") == true,
            "\(name): \(refusal?.cause ?? "adopted")", line: line)
    }

    /// A record that names another tool, version or build than the plan pins for a step is refused, and no tool at all is
    /// another tool. What the executor adds to the pin (the tool's path, where its version came from, its digest) is no
    /// part of the comparison, so a record that differs there only is adopted.
    func testARecordThatNamesAnotherToolThanThePlanPinsIsRefused() throws {
        try assertRefused("version", naming: "salmon 1.10.4 build h45fbf2d_4") { $0?.version = "1.10.4" }
        try assertRefused("build", naming: "salmon 1.10.3 build h000000_0") { $0?.build = "h000000_0" }
        try assertRefused("id", naming: "kallisto 1.10.3 build h45fbf2d_4") { $0?.id = "kallisto" }
        try assertRefused("none", naming: "no tool") { $0 = nil }

        var returned = try Fixture.make(root: root, name: "other-path")
        returned.record.steps[1].tool?.path = "/usr/local/bin/salmon"
        returned.record.steps[1].tool?.versionSource = .planPin
        returned.record.steps[1].tool?.sha256 = Fixture.digest
        try returned.write()
        XCTAssertNoThrow(try ExecutorRunAdoption.checkCounts(returned.folder, policy: .release))
    }

    /// `checkSteps` is the FASTQ adopt's check too. The executor's own Q20 and Q30 count names lungfish-executor at the
    /// plan's build where the plan pins no tool for the step, and the adopt takes it, so the comparison reads a step
    /// only when the plan pins one. A pinned tool that the record changed is refused there as well.
    func testTheFastqAdoptComparesAPinnedToolAndTakesTheExecutorsOwnCountStep() throws {
        var returned = try ExecutorReturnedFolder.make(root: root, clumping: .bbtools)
        let count = try XCTUnwrap(returned.plan.steps.firstIndex { $0.kind == .qualityCount })
        XCTAssertNil(returned.plan.steps[count].tool)
        let build = returned.plan.executor
        returned.record.steps[count].tool = ExecutorToolRecord(
            id: "lungfish-executor", version: build.lgeVersion, build: build.lgeCommit, path: "/proc/self/exe",
            versionSource: .planPin, sha256: Fixture.digest)
        try returned.write()
        XCTAssertNoThrow(try ExecutorRunAdoption.check(returned.folder, policy: .release))

        let pinned = try XCTUnwrap(returned.plan.steps.firstIndex { $0.tool != nil })
        returned.record.steps[pinned].tool?.version = "0.0.1"
        try returned.write()
        do {
            _ = try ExecutorRunAdoption.check(returned.folder, policy: .release)
            XCTFail("The FASTQ adopt took a record whose pinned tool changed")
        } catch {
            XCTAssertEqual(error.field, "steps[\(pinned)].tool")
        }
    }
}
