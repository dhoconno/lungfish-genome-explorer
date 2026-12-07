// GeneiousOriginRuleCasesTests.swift - where the Geneious origin rule places a feature and where it keeps it as written
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// Review C-GENEIOUS-2 SF-3 asks for `GeneiousOriginRuleParityTests`, which compares `intervalsOnTheSequence` with C-CLIP's
/// `AnnotationDatabase.partsAcrossOrigin` on eight cases. That function is not in this lane's base, so the parity file
/// cannot build here. This pins the same eight cases by the placements C-CLIP's rule gives them, its meeting rule (its
/// review B1) included, so the helper's side of the rule is pinned until the parity file joins the two at the landing.
final class GeneiousOriginRuleCasesTests: XCTestCase {
    func testTheHelperPlacesAFeatureAcrossTheOriginOnlyWhereItsPartsMeetThere() {
        let length = 5000
        // Each case: its intervals (0-based, inclusive) and the parts placed, ascending, or nil when the helper keeps the
        // intervals as written because they have no reading across the origin.
        let cases: [(intervals: [(Int, Int)], placed: [[Int]]?, why: String)] = [
            ([(4989, 5009)], [[0, 9], [4989, 4999]], "one interval across the origin"),
            ([(4989, 4999), (5000, 5009)], [[0, 9], [4989, 4999]], "two parts that meet at the origin"),
            ([(4899, 4949), (4989, 5009)], [[0, 9], [4899, 4949], [4989, 4999]], "three parts that meet"),
            ([(5000, 5009)], [[0, 9]], "wholly past the end"),
            ([(4899, 4949), (5010, 5019)], nil, "the origin inside an intron: the parts do not meet"),
            ([(4000, 4499), (5000, 5009)], nil, "the moved part starts at base 1, the staying part stops short of the last base"),
            ([(0, 9), (4990, 5009)], nil, "the moved bases touch the part that stays"),
            ([(10, 5200)], nil, "longer than the sequence"),
        ]
        for (inclusive, placed, why) in cases {
            let intervals = inclusive.map {
                GeneiousDecodedAnnotationInterval(minimumIndex: $0.0, maximumIndex: $0.1, direction: "leftToRight")
            }
            let result = GeneiousImportCollectionService.intervalsOnTheSequence(intervals, length: length, isCircular: true)
            let parts = result.map { [min($0.minimumIndex, $0.maximumIndex), max($0.minimumIndex, $0.maximumIndex)] }
            if let placed {
                XCTAssertEqual(parts.sorted { $0.lexicographicallyPrecedes($1) }, placed, "\(inclusive): \(why)")
            } else {
                XCTAssertEqual(parts, inclusive.map { [$0.0, $0.1] }, "\(inclusive) is kept as written, \(why)")
            }
        }
    }
}
