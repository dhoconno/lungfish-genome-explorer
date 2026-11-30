// RNASeqCellMapComputeThreadsHelpTests.swift - The help of rnaseq cell-map compute says what its threads are (backlog-zero lane W4-3, row CELLMAP-COMPUTE-THREADS-HELP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `--threads` is the global option, whose help line says the default is auto. This leaf runs the route on 1 thread unless
// the option is given (5.5 C2), so the leaf's own paragraph of the help says so and the line above it no longer misleads.

import XCTest
@testable import LungfishCLI

final class RNASeqCellMapComputeThreadsHelpTests: XCTestCase {
    func testTheHelpSaysTheRouteRunsOnOneThreadUnlessThreadsIsGiven() {
        let help = RNASeqCellMapComputeSubcommand.helpMessage(columns: 80)
        let flat = help.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(flat.contains("The route runs on 1 thread unless --threads is given"), flat)
    }
}
