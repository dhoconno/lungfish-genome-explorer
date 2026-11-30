// DemultiplexLongReadSideBasesTests.swift - Each side of a built-in long-read kit keeps 12 exact bases, three kits excepted
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W10-1, row DEMUX-SHEET-UNANCHORED (ruling BIO-a L3, BIO-DUAL-TESTS Q2, ruling W10-1-ROW3 (c)).
// Long-read lines stay unanchored, which is safe while every side keeps `k - floor(e x k) >= 12` exact bases at its
// shortest accepted match, with `k = min(side length, effectiveMinimumOverlap)` and `e = effectiveErrorRate`, at the
// run's defaults. Three kits fall short today and are held at their measured values as named exceptions, so any change
// to a kit, a context, the overlap or the error rate shows here. No long-read line changes (the lane's hard rule, the
// owner's byte-identical requirement for Fluidigm). The probe DEMUX-LONGREAD-END-PARTIAL measures what they place.

import Foundation
import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class DemultiplexLongReadSideBasesTests: XCTestCase {
    /// The kits below 12 exact bases, with their fewest exact bases at the defaults (ruling W10-1-ROW3 (c)).
    private static let namedExceptions: [String: Int] = [
        "fluidigm-access-array": 6,
        "pacbio-sequel-96-v2": 11,
        "pacbio-sequel-384-v1": 11,
    ]

    func testEachSideOfEveryBuiltInLongReadKitKeepsTwelveExactBasesBarTheNamedExceptions() {
        var fewest: [String: Int] = [:]
        for kit in BarcodeKitRegistry.builtinKits() where kit.platform.readsCanBeReverseComplemented {
            let config = DemultiplexConfig(
                inputURL: URL(fileURLWithPath: "/dev/null"), barcodeKit: kit, outputDirectory: URL(fileURLWithPath: "/dev/null")
            )
            let ctx = config.demuxAdapterContext
            let (e, overlap) = (config.effectiveErrorRate, config.effectiveMinimumOverlap)
            for barcode in kit.barcodes {
                for side in [ctx.fivePrimeSpec(barcodeSequence: barcode.i7Sequence),
                             ctx.threePrimeSpec(barcodeSequence: barcode.i5Sequence ?? barcode.i7Sequence)] {
                    let k = min(side.count, overlap)
                    let exact = k - Int((e * Double(k)).rounded(.down))
                    fewest[kit.id] = min(fewest[kit.id] ?? Int.max, exact)
                }
            }
        }
        XCTAssertGreaterThanOrEqual(fewest.count, 15, "every built-in long-read kit is measured")
        for (kit, exact) in fewest.sorted(by: { $0.key < $1.key }) {
            if let held = Self.namedExceptions[kit] {
                XCTAssertEqual(exact, held, "\(kit) is a named exception held at \(held) exact bases")
            } else {
                XCTAssertGreaterThanOrEqual(exact, 12, "\(kit) keeps at least 12 exact bases on each side")
            }
        }
        XCTAssertEqual(Set(Self.namedExceptions.keys).subtracting(fewest.keys), [], "each exception names a built-in long-read kit")
    }
}
