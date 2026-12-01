// UMIPlanSparsenessFitTests.swift - A UMI plan on an index of another sparseness takes no measured figure (backlog-zero lane X6-1, UMI-PLAN-SPARSENESS-FIT)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishPortable
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension UMIPlanTests {
    /// UMI-PLAN-SPARSENESS-FIT. The STAR peak that sizes a UMI job was measured on an index of `--genomeSAsparseD 2`. An index of
    /// another sparseness holds a suffix array of another size, so the plan asks for the person's memory and disk as a STAR
    /// plan does, and the person's figures win. An index of the default sparseness keeps the fit.
    func testAnIndexOfAnotherSparsenessTakesNoMeasuredUMIFigure() async throws {
        let owner = ReferenceSetOwner(
            storageRoot: storageRoot, deriver: StandInTranscriptDeriver(), provenanceWriter: ProvenanceWriter(signingProvider: nil))
        let set = try await owner.build(ReferenceSetMitoFixture.request(.lge))
        let made = try UMIPlan.make(UMIPlanRequest(
            setFolder: set.url, sample: c9Sample(), kit: "quartz-seq2-x910", pins: pins, index: try pinnedIndex(set)))
        var macaque = set.manifest
        macaque.assembly.name = "Macaca_fascicularis_6.0"
        var dense = made
        dense.index.genomeSAsparseD = 3
        func words(_ body: () throws -> Void) -> String {
            do { try body(); return "no refusal" } catch { return error.localizedDescription }
        }
        let refused = words { _ = try UMIPlanSubmit.figures(for: macaque, made: dense, millionPairs: 50) }
        XCTAssertTrue(refused.hasPrefix("LGE has no measured figures for STAR on an index built with --genomeSAsparseD 3, since its "
            + "measured jobs read an index built with --genomeSAsparseD 2"), refused)
        XCTAssertTrue(refused.contains("so it cannot size a UMI job.") && refused.contains("8,000,000,000 bytes (--limitBAMsortRAM)"), refused)
        XCTAssertTrue(refused.hasSuffix("Give --request-memory-mib, --request-disk-gib."), refused)
        let memoryOnly = words { _ = try UMIPlanSubmit.figures(for: macaque, made: dense, millionPairs: 50, memoryMiB: 65_536) }
        XCTAssertTrue(memoryOnly.hasSuffix("Give --request-disk-gib."), memoryOnly)
        XCTAssertEqual(try UMIPlanSubmit.figures(for: macaque, made: dense, memoryMiB: 65_536, cpus: 8, diskGiB: 80),
                       SalmonPlanSubmit.Figures(memoryMiB: 65_536, cpus: 8, diskGiB: 80))
        XCTAssertEqual(try UMIPlanSubmit.figures(for: macaque, made: made, millionPairs: 50),
                       SalmonPlanSubmit.Figures(memoryMiB: 47_104, cpus: 8, diskGiB: 60))
    }
}
