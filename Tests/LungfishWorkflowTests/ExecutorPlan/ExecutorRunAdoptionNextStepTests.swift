// ExecutorRunAdoptionNextStepTests.swift - A refusal that a damaged or edited copy of a returned folder causes ends with
// the next step (backlog zero, lane W1-7, row ADOPT-REFUSALS-NO-NEXT-STEP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionNextStepTests: XCTestCase {
    private typealias Fixture = SchemaTwoReturnedFolder
    private var root: URL!

    static let nextStep =
        "Copy the result folder again from the machine that ran the plan without changing it, or write the plan again and run it again."

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionNextStep")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// Builds the folder of `plan` with `edit` applied to its record, and checks that the adopt's refusal ends with the
    /// next step and that the reason still ends with the words that say nothing was imported.
    private func assertEndsWithNextStep(
        _ name: String, plan: ExecutionPlan = Fixture.plan(), line: UInt = #line, edit: (inout Fixture) -> Void = { _ in }
    ) throws {
        var returned = try Fixture.make(root: root, name: name, plan: plan)
        edit(&returned)
        try returned.write()
        let refusal = schemaTwoCountsRefusal(returned.folder, line: line)
        XCTAssertTrue(refusal?.cause.hasSuffix(Self.nextStep) == true, "\(name): \(refusal?.cause ?? "adopted")", line: line)
        XCTAssertEqual(refusal?.reason, refusal.map { $0.cause + " Nothing was imported." }, name, line: line)
    }

    /// The three refusals of the output check that name the record's value and the plan's.
    func testTheOutputRefusalsEndWithTheNextStep() throws {
        try assertEndsWithNextStep("policy") { $0.record.steps[0].outputs[2].policy = .stays }
        try assertEndsWithNextStep("no-output") { $0.record.steps[1].outputs.removeLast() }
        try assertEndsWithNextStep("extra-output") {
            $0.record.steps[1].outputs.append(
                ExecutorStepRecord.Output(path: "quant/extra.txt", bytes: 1, sha256: Fixture.digest, policy: .home))
        }
    }

    /// The refusals of the argv checks: Trim Galore with the other poly-G flag and with none, and salmon with and without
    /// --errorModel against the plan's alignmentScoring.
    func testTheArgvRefusalsEndWithTheNextStep() throws {
        try assertEndsWithNextStep(
            "poly-g-other", plan: Fixture.plan(steps: [Fixture.trimStep(polyG: "--poly_g"), Fixture.quantStep()]))
        try assertEndsWithNextStep(
            "poly-g-none", plan: Fixture.plan(steps: [Fixture.trimStep(polyG: nil), Fixture.quantStep()]))
        try assertEndsWithNextStep(
            "error-model-missing", plan: Fixture.plan(pipeline: Fixture.pipeline(alignmentScoring: "errorModel")))
        try assertEndsWithNextStep(
            "error-model-extra",
            plan: Fixture.plan(
                pipeline: Fixture.pipeline(alignmentScoring: "none"), steps: [Fixture.trimStep(), Fixture.quantStep(errorModel: true)]))
    }

    /// The refusals that rows 2 to 4 of this lane add: an alignmentScoring that is none of the values, a payload that
    /// disagrees with the steps and a step tool that is not the plan's pin.
    func testTheRefusalsOfTheNewChecksEndWithTheNextStep() throws {
        try assertEndsWithNextStep("scoring", plan: Fixture.plan(pipeline: Fixture.pipeline(alignmentScoring: "x")))
        try assertEndsWithNextStep("payload-extra") {
            $0.record.payloads.append(ExecutorPayloadRecord(relativePath: "quant/extra.sf", sha256: Fixture.digest, size: 1))
        }
        try assertEndsWithNextStep("payload-left-out") { $0.record.payloads.removeLast() }
        try assertEndsWithNextStep("tool") { $0.record.steps[1].tool?.version = "1.10.4" }
    }
}
