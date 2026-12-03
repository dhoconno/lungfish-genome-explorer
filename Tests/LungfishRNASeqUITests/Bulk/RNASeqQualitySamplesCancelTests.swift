// RNASeqQualitySamplesCancelTests.swift - The quality table and the correlation look at the cancel between samples (RNASEQ-BULK-QUALITY-PASS-NO-CANCEL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `RNASeqBulkQualityCancelTests` pins that a pass is told to stop and that it looks between its steps. The two steps that take
// the time loop over the samples, so each looks at the cancel at the head of a sample's turn and a pass that was told to stop
// ends within a sample. The CLI runs no task that is cancelled, so it never feels the look.

import Foundation
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqQualitySamplesCancelTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-samples-cancel") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    func testTheQualityTableAndTheCorrelationEndAtTheHeadOfASamplesTurnWhenToldToStop() async throws {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        guard case .loaded(let result) = RNASeqResultSurface.read(url) else { return XCTFail("the fixture did not load") }
        let ended = await Task.detached { () -> [Bool] in
            withUnsafeCurrentTask { $0?.cancel() }
            func endsWithTheCancel(_ work: () throws -> Void) -> Bool {
                do {
                    try work()
                    return false
                } catch is CancellationError {
                    return true
                } catch {
                    return false
                }
            }
            return [
                endsWithTheCancel { _ = try RNASeqQualitySummary(result: result, label: "named") },
                endsWithTheCancel { _ = try RNASeqSampleCorrelation(result: result, label: "named") },
            ]
        }.value
        XCTAssertEqual(ended, [true, true], "the quality table and the correlation each end with the cancel, in that order")
    }
}
