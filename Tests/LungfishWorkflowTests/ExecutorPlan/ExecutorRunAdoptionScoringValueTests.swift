// ExecutorRunAdoptionScoringValueTests.swift - The adopt refuses an alignmentScoring that is none of the values a plan states
// (backlog zero, lane W1-7, row ADOPT-ALIGNMENT-SCORING-READ-AS-NONE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

/// The refusal of the adopt of counts for a returned folder of a schema 2 plan, or nil and a failure when it takes the
/// folder. The tests of lane W1-7 share it.
func schemaTwoCountsRefusal(_ folder: URL, file: StaticString = #filePath, line: UInt = #line) -> ExecutorAdoptRefusal? {
    do {
        _ = try ExecutorRunAdoption.checkCounts(folder, policy: .release)
        XCTFail("The adopt of counts took the folder", file: file, line: line)
        return nil
    } catch {
        return error
    }
}

final class ExecutorRunAdoptionScoringValueTests: XCTestCase {
    private typealias Fixture = SchemaTwoReturnedFolder
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionScoringValue")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A plan whose route states another alignmentScoring than none or errorModel was read as none. The record of such a
    /// plan agrees with it, since the plan's digest binds the two, so only the value itself can refuse it.
    func testAnAlignmentScoringThatIsNoneOfTheValuesAPlanStatesIsRefused() throws {
        for (index, value) in ["x", "errormodel"].enumerated() {
            let plan = Fixture.plan(pipeline: Fixture.pipeline(alignmentScoring: value))
            let returned = try Fixture.make(root: root, name: "scoring-\(index)", plan: plan)
            let refusal = schemaTwoCountsRefusal(returned.folder)
            XCTAssertEqual(refusal?.field, "pipeline.route.settings", value)
            XCTAssertTrue(refusal?.cause.contains("alignmentScoring as \(value)") == true, refusal?.cause ?? "adopted")
        }
    }
}
