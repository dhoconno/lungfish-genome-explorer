// AffectedTableBuildGapsProbeTests.swift - PROBE-T row 3 (AFFECTED-TABLE-BUILD-GAPS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// Preview 2026.11.1 (build 12518) holds 14c18d52c (build 12288) and not c7e9e3bb3 (build 12523, first published in
/// 2026.11.2, build 12591). So a 12518 TaxTriage result could read No for a negative control with a skipped step or with
/// a typed name the pipeline gave to another sample, while TAXTRIAGE-FAILED-CONTROL-READS-CLEAN ends at 12045
/// (`AffectedResults.swift:291`). Ruling BIO-a P2 and FIX row AFFECTED-TABLE-BUILD-GAPS.
final class AffectedTableBuildGapsProbeTests: XCTestCase {

    func testA12518TaxTriageResultIsNamedForTheControlsThatC7e9e3bb3Fixed() {
        let named = AffectedResults.rows(forBuilds: 12518...12518, kind: .taxTriage).filter {
            $0.fixCommit == "c7e9e3bb3"
        }
        XCTAssertEqual(
            named.count, 1,
            "a 12518 TaxTriage result shows no row for a skipped-step or shared-name control read as No: "
                + "\(AffectedResults.rows(forBuilds: 12518...12518, kind: .taxTriage).map(\.backlogID))"
        )
    }

    func testA12591TaxTriageResultIsNotNamedForThem() {
        let named = AffectedResults.rows(forBuilds: 12591...12591, kind: .taxTriage).filter {
            $0.fixCommit == "c7e9e3bb3"
        }
        XCTAssertTrue(named.isEmpty, "2026.11.2 holds the fix: \(named.map(\.backlogID))")
    }
}
