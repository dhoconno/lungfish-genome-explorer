// SalmonQuantRecordTrimVersionTests.swift - A trim line with no Trim Galore version names none
// (backlog-zero 2026-11-29 lane W3-2, SALMON-RECORD-DEFAULT-TRIM-VERSION)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// A caller with no Trim Galore version recorded 2.3.0, a version no run had read. The line says the version was not
/// recorded, and a known version reads as before.
final class SalmonQuantRecordTrimVersionTests: XCTestCase {
    func testATrimLineWithNoVersionNamesNoVersion() {
        let on = SalmonQuantRecordLines.trimming(.trimGalore(polyG: true), version: nil)
        XCTAssertFalse(on.contains("2.3.0"), on)
        XCTAssertEqual(on, "Poly-G trimming: on (chosen), Trim Galore (version not recorded) --poly_g")
        let adapter = SalmonQuantRecordLines.adapter(.trimGalore(polyG: false), version: nil)
        XCTAssertEqual(adapter, "Adapter: chosen by Trim Galore (version not recorded) from read 1 (auto-detection)")
    }

    func testATrimLineWithAVersionNamesIt() {
        XCTAssertEqual(SalmonQuantRecordLines.trimming(.trimGalore(polyG: true), version: "2.3.0"),
                       "Poly-G trimming: on (chosen), Trim Galore 2.3.0 --poly_g")
        XCTAssertEqual(SalmonQuantRecordLines.adapter(.trimGalore(polyG: true), version: "2.3.0"),
                       "Adapter: chosen by Trim Galore 2.3.0 from read 1 (auto-detection)")
    }
}
