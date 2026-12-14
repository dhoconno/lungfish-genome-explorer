// AmpliconDownsampleInspectorRowsTests.swift - The Inspector rows of a Downsample per Amplicon child
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishApp

final class AmpliconDownsampleInspectorRowsTests: XCTestCase {
    private func parameters(unit: FASTQAmpliconDownsampleParameters.Unit) -> FASTQAmpliconDownsampleParameters {
        FASTQAmpliconDownsampleParameters(
            cap: 1000, unit: unit, platform: "illumina", route: "primer-bed", floor: "quality", minMeanQuality: 20,
            keyName: "amplicon-unit-key-v1", inputUnits: 120_000, keptUnits: 61_000, amplicons: 96, ampliconsUnderCap: 12
        )
    }

    func testAPairedChildShowsItsCapInReadPairsItsAmpliconsAndItsSeed() throws {
        let operation = FASTQDerivativeOperation.ampliconDownsample(
            parameters(unit: .pair), seed: 7, toolVersion: "2.31.0", toolCommand: nil
        )
        let rows = try XCTUnwrap(AmpliconDownsampleInspectorRows.rows(for: operation))
        XCTAssertEqual(rows.map(\.label), ["Reads per amplicon", "Amplicons", "Seed"])
        XCTAssertEqual(rows.map(\.value), ["1,000 read pairs", "96", "7"])
    }

    func testASingleReadChildSaysReads() throws {
        let operation = FASTQDerivativeOperation.ampliconDownsample(
            parameters(unit: .read), seed: 1, toolVersion: nil, toolCommand: nil
        )
        XCTAssertEqual(try XCTUnwrap(AmpliconDownsampleInspectorRows.rows(for: operation)).first?.value, "1,000 reads")
    }

    func testAnOlderRecordSaysNotRecordedAndNeverADefault() throws {
        let older = FASTQDerivativeOperation(kind: .ampliconDownsample)
        let rows = try XCTUnwrap(AmpliconDownsampleInspectorRows.rows(for: older))
        XCTAssertEqual(rows.map(\.value), ["Not recorded", "Not recorded", "Not recorded"])
    }

    func testAnotherKindHasNoRows() {
        XCTAssertNil(AmpliconDownsampleInspectorRows.rows(for: FASTQDerivativeOperation(kind: .subsampleCount)))
    }
}
