// GeneiousOriginRuleParityTests.swift - the Geneious origin rule places a feature as C-CLIP's rule does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// `intervalsOnTheSequence` (0-based, inclusive intervals) and `AnnotationDatabase.partsAcrossOrigin` (0-based, end
/// exclusive) are one rule written twice. Where C-CLIP's rule places the parts, the helper gives the same parts, and where
/// it gives none, the helper keeps the intervals as written.
final class GeneiousOriginRuleParityTests: XCTestCase {
    func testTheGeneiousHelperPlacesEveryFeatureAsCCLIPsRuleDoes() {
        let length = 5000
        let cases: [[(Int, Int)]] = [
            [(4989, 5009)],                // one interval across the origin
            [(4989, 4999), (5000, 5009)],  // two parts that meet at the origin
            [(4899, 4949), (4989, 5009)],  // three parts that meet
            [(5000, 5009)],                // wholly past the end
            [(4899, 4949), (5010, 5019)],  // the origin inside an intron: the parts do not meet
            [(4000, 4499), (5000, 5009)],  // the moved part starts at base 1, the staying part stops short of the last base
            [(0, 9), (4990, 5009)],        // the moved bases touch the part that stays
            [(10, 5200)],                  // longer than the sequence
        ]
        for inclusive in cases {
            let intervals = inclusive.map {
                GeneiousDecodedAnnotationInterval(minimumIndex: $0.0, maximumIndex: $0.1, direction: "leftToRight")
            }
            let placed = GeneiousImportCollectionService.intervalsOnTheSequence(intervals, length: length, isCircular: true)
            let expected = AnnotationDatabase.partsAcrossOrigin(inclusive.map { (start: $0.0, end: $0.1 + 1) }, length: length)
            if let expected {
                let parts = placed.map { (start: min($0.minimumIndex, $0.maximumIndex), end: max($0.minimumIndex, $0.maximumIndex) + 1) }
                    .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
                XCTAssertEqual(parts.map { [$0.start, $0.end] }, expected.map { [$0.start, $0.end] }, "\(inclusive)")
            } else {
                XCTAssertEqual(placed, intervals, "\(inclusive) has no reading across the origin, so it is kept as written")
            }
        }
    }
}
