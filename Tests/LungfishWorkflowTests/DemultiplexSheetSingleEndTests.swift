// DemultiplexSheetSingleEndTests.swift - A sample sheet on a single-index short-read kit splits what the kit run splits
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W10-1, row DEMUX-ASSIGNMENTS-LINKED-LATENT (ruling BIO-a L3). The single-end sample-sheet arm of
// `createAdapterConfiguration` wrote `linkedSpec`, `X...rc(X)`, for a short-read kit that does not read reverse
// complements, so it would place only reads that also carry the barcode's reverse complement later in the read. No caller
// passes rows for such a kit today (the dialog passes nil and the app's encoder refuses rows), so the arm now writes the
// anchored lines the kit run writes, and the encoder's refusal is pinned in `DemultiplexSheetEncoderRefusalPinTests`.

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexSheetSingleEndTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-sheet-single-end")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// The lines `createAdapterConfiguration` hands to Cutadapt for `config`, each with the name of the header above it.
    private func adapterLines(_ config: DemultiplexConfig) async throws -> (flag: String, lines: [(name: String, text: String)]) {
        let work = root.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let adapters = try await DemultiplexingPipeline().createAdapterConfiguration(for: config, workDirectory: work)
        var name = ""
        var lines: [(name: String, text: String)] = []
        for line in try String(contentsOf: adapters.adapterFASTA, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix(">") { name = String(line.dropFirst()) } else { lines.append((name, String(line))) }
        }
        return (adapters.adapterFlag, lines)
    }

    private let kit = BarcodeKitDefinition(
        id: "custom-single-index",
        displayName: "Custom single index",
        vendor: "custom",
        kitType: .custom,
        isDualIndexed: false,
        pairingMode: .singleEnd,
        barcodes: [
            BarcodeEntry(id: "BC01", i7Sequence: "ACGTACGTAC"),
            BarcodeEntry(id: "BC02", i7Sequence: "TGCATGCATG"),
        ]
    )

    private func config(location: BarcodeLocation, fivePrime: Int, threePrime: Int, sheet: Bool) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: root.appendingPathComponent("reads.fastq"),
            barcodeKit: kit,
            outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            barcodeLocation: location,
            maxDistanceFrom5Prime: fivePrime,
            maxDistanceFrom3Prime: threePrime,
            sampleAssignments: sheet
                ? [
                    FASTQSampleBarcodeAssignment(sampleID: "S1", forwardBarcodeID: "BC01"),
                    FASTQSampleBarcodeAssignment(sampleID: "S2", forwardBarcodeID: "BC02"),
                ]
                : []
        )
    }

    func testSingleEndAssignmentsOnACustomShortReadKitSplitWhatTheKitRunSplits() async throws {
        XCTAssertFalse(kit.platform.readsCanBeReverseComplemented, "the kit is read on one strand")
        for (location, fivePrime, threePrime) in [(BarcodeLocation.bothEnds, 0, 0), (.fivePrime, 2, 0), (.threePrime, 0, 1)] {
            let kitAdapters = try await adapterLines(config(location: location, fivePrime: fivePrime, threePrime: threePrime, sheet: false))
            let sheetAdapters = try await adapterLines(config(location: location, fivePrime: fivePrime, threePrime: threePrime, sheet: true))
            let (kitRun, sheetRun) = (kitAdapters.lines, sheetAdapters.lines)
            let label = "\(location) at \(fivePrime)/\(threePrime)"
            XCTAssertEqual(sheetAdapters.flag, kitAdapters.flag, "\(label): the sheet passes the lines with the kit run's flag")
            XCTAssertEqual(
                sheetRun.map(\.text), kitRun.map(\.text),
                "\(label): the sheet searches the lines the kit run searches, got \(sheetRun.map(\.text))"
            )
            XCTAssertEqual(
                sheetRun.map(\.name), kitRun.map { $0.name == "BC01" ? "S1" : "S2" },
                "\(label): each line is named by the sample of its barcode"
            )
            XCTAssertFalse(sheetRun.contains { $0.text.contains("...") }, "\(label): no linked line, got \(sheetRun.map(\.text))")
        }
    }
}
