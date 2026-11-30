// DemultiplexSingleOffsetShiftTests+RevcompGuard.swift - A single-index run that searches both strands is not checked on one
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W6-1, DEMUX-SINGLE-GUARD-NO-REVCOMP (S3, BIO). The check of placed reads fits each read on the strand
/// it is given. When `searchReverseComplement` is set, `buildCutadaptArguments` adds `--revcomp`, Cutadapt places a read by
/// the lines on either strand, and a check of the forward strand alone would send a read it placed by the reverse
/// complement to Unassigned or to another row. The gate `searchesSingleBarcodesAtAnOffset` stopped only a platform that
/// reads both strands, so a short-read single-index run with the value set to true passed it. No route sets the value
/// on a run of that kind today, since `DemultiplexConfig` takes it from the platform unless a caller passes it, so the test
/// calls the gate at its seam. It runs no tool.
extension DemultiplexSingleOffsetShiftTests {
    private func revcompConfig(
        _ kit: BarcodeKitDefinition, _ location: BarcodeLocation, fivePrime: Int, threePrime: Int, searchReverseComplement: Bool?
    ) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: dir.appendingPathComponent("in.fastq"), barcodeKit: kit,
            outputDirectory: dir.appendingPathComponent("out"), barcodeLocation: location, errorRate: 0.15,
            maxDistanceFrom5Prime: fivePrime, maxDistanceFrom3Prime: threePrime, trimBarcodes: true,
            searchReverseComplement: searchReverseComplement, threads: 1, engine: .cutadapt
        )
    }

    /// At each end a distance of 1 is searched by the lines the check reads. With the reverse complement searched too, the
    /// run is not checked, and with the platform's own value, false for a short-read kit, it is, as before. Base: red,
    /// the gate is open for the run that searches both strands.
    func testASingleIndexRunThatSearchesTheReverseComplementIsNotChecked() throws {
        let pipeline = DemultiplexingPipeline()
        let custom = try customKit([("TGGGCGAA", "TGGGCGAA"), ("AGTGGGCG", "AGTGGGCG")])
        for kit in [BarcodeKitRegistry.truseqSingleA, BarcodeKitRegistry.truseqSingleB, custom] {
            for (location, fivePrime, threePrime) in [(BarcodeLocation.fivePrime, 1, 0), (.bothEnds, 1, 0), (.threePrime, 0, 1)] {
                let label = "\(kit.id) at \(location) \(fivePrime)/\(threePrime)"
                let both = revcompConfig(kit, location, fivePrime: fivePrime, threePrime: threePrime, searchReverseComplement: true)
                XCTAssertTrue(both.searchReverseComplement, "\(label): a short-read kit keeps the value a caller passes")
                XCTAssertFalse(pipeline.searchesSingleBarcodesAtAnOffset(both), "\(label) with the reverse complement searched")
                XCTAssertFalse(pipeline.checksPlacedReadsByFewestErrors(both), "\(label) with the reverse complement searched")
                let own = revcompConfig(kit, location, fivePrime: fivePrime, threePrime: threePrime, searchReverseComplement: nil)
                XCTAssertFalse(own.searchReverseComplement, "\(label): a short-read kit searches one strand by default")
                XCTAssertTrue(pipeline.searchesSingleBarcodesAtAnOffset(own), "\(label) with its own value")
                XCTAssertTrue(pipeline.checksPlacedReadsByFewestErrors(own), "\(label) with its own value")
            }
        }
    }
}
