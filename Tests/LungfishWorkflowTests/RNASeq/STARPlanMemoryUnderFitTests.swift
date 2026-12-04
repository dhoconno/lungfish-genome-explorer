// STARPlanMemoryUnderFitTests.swift - A STAR memory request under the fit carries words (backlog-zero lane X6-1, STAR-PLAN-REQUEST-MEMORY-UNDER-FIT)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishPortable
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension STARPlanTests {
    /// STAR-PLAN-REQUEST-MEMORY-UNDER-FIT. A `--request-memory-mib` under STAR's own peak at the job's pairs (23,699 MiB for 50 M
    /// pairs on Macaca_fascicularis_6.0) is taken with words that name the peak, as salmon's plan does. One at the peak or over it
    /// carries none, nor does the rule's own figure, a genome with no fit, or an index of another sparseness, whose suffix array
    /// the fit does not describe.
    func testAMemoryRequestUnderSTARsFitIsTakenWithWordsThatNameThePeak() async throws {
        let (set, made) = try await self.made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1))
        var macaque = set.manifest
        macaque.assembly.name = "Macaca_fascicularis_6.0"
        let under = try STARPlanSubmit.figures(for: macaque, made: made, millionPairs: 50, memoryMiB: 4096)
        XCTAssertEqual(under.memoryMiB, 4096, "the person's figure stands")
        XCTAssertEqual(under.warning, "The job asks for 4096 MiB of memory, and STAR peaked at 23,699 MiB on Macaca_fascicularis_6.0 for "
            + "reads of this size, so the job may be held for using more memory than it asked. LGE took your figure.")
        XCTAssertNotNil(try STARPlanSubmit.figures(for: macaque, made: made, millionPairs: 50, memoryMiB: 23_698).warning)
        XCTAssertNil(try STARPlanSubmit.figures(for: macaque, made: made, millionPairs: 50, memoryMiB: 23_699).warning, "23,699 MiB holds the peak")
        XCTAssertNil(try STARPlanSubmit.figures(for: macaque, made: made, millionPairs: 50).warning, "the rule asks 29,696 MiB")
        XCTAssertNil(try STARPlanSubmit.figures(for: set.manifest, made: made, memoryMiB: 1, cpus: 8, diskGiB: 1).warning,
                     "a genome with no fit has nothing to warn of")
        var dense = made
        dense.index.genomeSAsparseD = 1
        XCTAssertNil(try STARPlanSubmit.figures(for: macaque, made: dense, memoryMiB: 4096, cpus: 8, diskGiB: 80).warning,
                     "an index of another sparseness has no fit to hold a figure against")
    }
}
