// ExecutorRunAdoptionPayloadsTests.swift - The adopt of a schema 2 run compares the record's payloads with its steps
// (backlog zero, lane W1-7, row ADOPT-RECORD-PAYLOADS-NOT-COMPARED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionPayloadsTests: XCTestCase {
    private typealias Fixture = SchemaTwoReturnedFolder
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionPayloads")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func refusal(
        _ name: String, line: UInt = #line, edit: (inout [ExecutorPayloadRecord]) -> Void
    ) throws -> ExecutorAdoptRefusal? {
        var returned = try Fixture.make(root: root, name: name)
        edit(&returned.record.payloads)
        try returned.write()
        return schemaTwoCountsRefusal(returned.folder, line: line)
    }

    /// The executor writes a schema 2 record's `payloads` as the `home` outputs of its tool steps, and the fixture does
    /// the same, so the record that agrees with its steps is adopted. A record whose payloads are another set of files
    /// than its steps return home is refused, whether it holds one more, one twice or one less.
    func testASchemaTwoRecordWhosePayloadsDisagreeWithItsStepsIsRefused() throws {
        let faithful = try Fixture.make(root: root)
        XCTAssertEqual(faithful.record.payloads.map(\.relativePath), [Fixture.trimReport] + Fixture.quantHome)
        XCTAssertNoThrow(try ExecutorRunAdoption.checkCounts(faithful.folder, policy: .release))

        let extra = try refusal("extra") {
            $0.append(ExecutorPayloadRecord(relativePath: "quant/extra.sf", sha256: Fixture.digest, size: 1))
        }
        XCTAssertEqual(extra?.field, "payloads[5]")
        XCTAssertTrue(extra?.cause.contains("quant/extra.sf") == true, extra?.cause ?? "adopted")

        let repeated = try refusal("repeated") { $0.append($0[0]) }
        XCTAssertEqual(repeated?.field, "payloads[5]")
        XCTAssertTrue(repeated?.cause.contains(Fixture.trimReport) == true, repeated?.cause ?? "adopted")

        let left = try refusal("left-out") { $0.removeLast() }
        XCTAssertEqual(left?.field, "payloads")
        XCTAssertTrue(left?.cause.contains("quant/aux_info/meta_info.json") == true, left?.cause ?? "adopted")
    }
}
