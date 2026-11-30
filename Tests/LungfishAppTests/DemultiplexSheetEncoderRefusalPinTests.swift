// DemultiplexSheetEncoderRefusalPinTests.swift - The app's encoder writes no command for a demultiplex with sample rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W10-1, row DEMUX-ASSIGNMENTS-LINKED-LATENT (ruling BIO-a L3). No short-read run reaches the
// pipeline's sample-sheet arms today, because the dialog passes no rows and the encoder refuses a request that carries
// them (`FASTQOperationCLIInvocationBuilder`, "sampleAssignments are not encodable"). This pins the refusal, so the lane
// that first wires rows into a short-read run meets this test and the anchored lines together.

import XCTest
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

final class DemultiplexSheetEncoderRefusalPinTests: XCTestCase {
    private func request(sampleAssignments: [FASTQSampleBarcodeAssignment]?) -> FASTQOperationLaunchRequest {
        .derivative(
            request: .demultiplex(
                kitID: "truseq-single-a",
                customCSVPath: nil,
                location: "bothends",
                symmetryMode: nil,
                maxDistanceFrom5Prime: 0,
                maxDistanceFrom3Prime: 0,
                errorRate: 0.15,
                engine: .cutadapt,
                trimBarcodes: true,
                sampleAssignments: sampleAssignments,
                kitOverride: nil
            ),
            inputURLs: [URL(fileURLWithPath: "/tmp/reads.lungfishfastq")],
            outputMode: .groupedResult
        )
    }

    func testTheEncoderRefusesADemultiplexThatCarriesSampleRows() throws {
        let rows = [FASTQSampleBarcodeAssignment(sampleID: "S1", forwardBarcodeID: "D701")]
        XCTAssertThrowsError(try FASTQOperationCLIInvocationBuilder().buildInvocation(for: request(sampleAssignments: rows))) { error in
            guard case FASTQOperationExecutionError.unsupportedDemultiplex(let reason) = error else {
                return XCTFail("expected unsupportedDemultiplex, got \(error)")
            }
            XCTAssertEqual(reason, "sampleAssignments are not encodable")
        }
        XCTAssertNoThrow(try FASTQOperationCLIInvocationBuilder().buildInvocation(for: request(sampleAssignments: [])),
                         "an empty sheet is no sheet")
        XCTAssertNoThrow(try FASTQOperationCLIInvocationBuilder().buildInvocation(for: request(sampleAssignments: nil)))
    }
}
