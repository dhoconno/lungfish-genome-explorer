// DemultiplexSheetOffsetsReachTests.swift - Which sample-sheet branch each pairing mode reaches when the symmetry is not named
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X14-4, row DEMUX-SHEET-OFFSETS-BRANCH-REACH (S4, review DEMUX-CAP-2-BIO ruling 3). A pin, and no code
// changes. `createAdapterConfiguration` takes a single-index kit's sheet through its first arm, which writes the single-end
// lines, and takes a sheet of a short-read kit of any other pairing through the linked writer, which writes `X...Y` lines
// through the offsets arrays. The symmetry a config gets when none is named follows the kit's pairing mode
// (`DemultiplexConfig.init`), so this is the reach of a built-in kit or of any call site that names no symmetry.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexSheetOffsetsReachTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-sheet-offsets-reach")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// A short-read kit of one barcode with the pairing mode `pairing`, and a one-row sheet that names its two sequences.
    private func config(_ pairing: BarcodePairingMode) -> DemultiplexConfig {
        let kit = BarcodeKitDefinition(
            id: "custom-reach", displayName: "Reach", vendor: "custom", kitType: .custom,
            isDualIndexed: pairing != .singleEnd, pairingMode: pairing,
            barcodes: [BarcodeEntry(id: "P01", i7Sequence: "ACGTACGTAC", i5Sequence: "TTGGCCAAGG")]
        )
        let sheet = [FASTQSampleBarcodeAssignment(sampleID: "S1", forwardSequence: "ACGTACGTAC", reverseSequence: "TTGGCCAAGG")]
        return DemultiplexConfig(
            inputURL: root.appendingPathComponent("reads.fastq"),
            barcodeKit: kit,
            outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            barcodeLocation: .bothEnds,
            maxDistanceFrom5Prime: 1,
            maxDistanceFrom3Prime: 1,
            sampleAssignments: sheet
        )
    }

    /// The search lines the sheet's arm wrote, with the names left out.
    private func lines(_ config: DemultiplexConfig) async throws -> [String] {
        let work = root.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let adapters = try await DemultiplexingPipeline().createAdapterConfiguration(for: config, workDirectory: work)
        let text = try String(contentsOf: adapters.adapterFASTA, encoding: .utf8)
        return text.split(separator: "\n").filter { !$0.hasPrefix(">") }.map(String.init)
    }

    /// `DemultiplexConfig.swift`'s rule for the symmetry that none names.
    func testTheSymmetryNoOneNamesFollowsThePairingMode() {
        XCTAssertEqual(config(.singleEnd).symmetryMode, .singleEnd)
        XCTAssertEqual(config(.symmetric).symmetryMode, .symmetric)
        XCTAssertEqual(config(.fixedDual).symmetryMode, .asymmetric)
        XCTAssertEqual(config(.combinatorialDual).symmetryMode, .asymmetric)
    }

    /// A single-index kit with a sheet takes the first arm, which writes single-end lines, and never the linked writer.
    func testASingleIndexKitsSheetTakesTheSingleEndArmAndNotTheLinkedWriter() async throws {
        let written = try await lines(config(.singleEnd))
        XCTAssertFalse(written.isEmpty)
        XCTAssertTrue(written.allSatisfy { !$0.contains("...") }, "a single-index sheet wrote linked lines: \(written)")
    }

    /// A short-read kit of symmetric pairing reaches the linked writer, through its offsets arrays: a line for each pair of
    /// a 5' and a 3' offset, from 0 to 1, on each of the two strands.
    func testAShortReadSymmetricKitsSheetReachesTheLinkedWriterThroughTheOffsetsArrays() async throws {
        let written = try await lines(config(.symmetric))
        XCTAssertEqual(written.count, 8, "\(written)")
        XCTAssertTrue(written.allSatisfy { $0.contains("...") }, "\(written)")
        XCTAssertTrue(written.contains("^ACGTACGTAC...CCTTGGCCAA$"), "\(written)")
        XCTAssertTrue(written.contains("^N{1}ACGTACGTAC...CCTTGGCCAAN{1}$"), "\(written)")
    }

    /// The dual pairings of a short-read kit reach the same writer, so the symmetric pairing is not the only way to it.
    func testAShortReadDualKitsSheetReachesTheSameLinkedWriter() async throws {
        let symmetric = try await lines(config(.symmetric))
        let fixed = try await lines(config(.fixedDual))
        let combinatorial = try await lines(config(.combinatorialDual))
        XCTAssertEqual(Set(fixed), Set(symmetric))
        XCTAssertEqual(Set(combinatorial), Set(symmetric))
    }
}
