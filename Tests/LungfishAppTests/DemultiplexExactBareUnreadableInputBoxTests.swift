// DemultiplexExactBareUnreadableInputBoxTests.swift - Keep Unchecked Samples shows for an input whose names the dialog cannot read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W13-2, row DEMUX-EXACT-BARE-NAMES-BOX-UNREADABLE-INPUT (ruling UX-a). With Exact Bare Barcode the dialog
// shows Keep Unchecked Samples only when the first read names of a chosen input carry two or more of the kit's barcodes.
// A virtual bundle holds no FASTQ the dialog can read, since its reads are made at run time, so the dialog read no names
// and hid the box, while preflight reads the made file and may refuse the run. The box now shows then too, and it stays
// off by default, so no result changes.

import XCTest
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexExactBareUnreadableInputBoxTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("exact-bare-unreadable-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    /// The settings the dialog gives the check with Exact Bare Barcode and the Fluidigm Access Array kit, the one built-in
    /// kit that engine can match (`DemultiplexExactBareGuardTests`).
    private func settings(inputs: [URL]) -> FASTQDemultiplexChanceCheck.Settings {
        FASTQDemultiplexChanceCheck.Settings(
            engine: .exactBareBarcode, kitID: BarcodeKitRegistry.fluidigmAccessArray.id, definitionPath: nil,
            location: "bothends", errorRate: "0.15", maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
            inputPaths: inputs.map(\.path)
        )
    }

    /// A demultiplexed sample as a virtual bundle: its manifest and its read-ID list, and no FASTQ file.
    private func makeVirtualBundle() throws -> URL {
        let bundle = root.appendingPathComponent("FLD0001.\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try "r1\nr2\n".write(to: bundle.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8)
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt", toolVersion: nil)
        let manifest = FASTQDerivedBundleManifest(
            name: "FLD0001", parentBundleRelativePath: "../pool.lungfishfastq",
            rootBundleRelativePath: "../pool.lungfishfastq", rootFASTQFilename: "reads.fastq",
            payload: .demuxedVirtual(
                barcodeID: "FLD0001", readIDListFilename: "read-ids.txt", previewFilename: "preview.fastq",
                trimPositionsFilename: nil, orientMapFilename: nil
            ),
            lineage: [operation], operation: operation,
            cachedStatistics: .countsOnlyFixture(readCount: 2, baseCount: 120), pairingMode: nil
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: bundle)
        return bundle
    }

    /// Base: the dialog read no names from the bundle, found no barcode and answered that preflight cannot refuse, so the
    /// box stayed hidden.
    func testAVirtualBundleWithNoReadableFASTQCanBeRefused() async throws {
        let bundle = try makeVirtualBundle()
        XCTAssertNil(FASTQBundle.resolvePrimaryFASTQURL(for: bundle), "the fixture holds no FASTQ the dialog can read")

        let canRefuse = await FASTQDemultiplexChanceCheck.canRefuse(settings(inputs: [bundle]), inputs: [bundle])

        XCTAssertTrue(canRefuse, "an input whose names the dialog cannot read shows Keep Unchecked Samples")
    }

    /// The control: a FASTQ whose names the dialog reads and that carry no barcode still hides the box, as at the base.
    func testAReadableFASTQWhoseNamesCarryNoBarcodeCannotBeRefused() async throws {
        let fastq = root.appendingPathComponent("plain.fastq")
        let read = String(repeating: "ACGT", count: 15)
        let quality = String(repeating: "I", count: 60)
        try (1...20).map { "@read\($0)\n\(read)\n+\n\(quality)\n" }.joined()
            .write(to: fastq, atomically: true, encoding: .utf8)

        let canRefuse = await FASTQDemultiplexChanceCheck.canRefuse(settings(inputs: [fastq]), inputs: [fastq])

        XCTAssertFalse(canRefuse, "readable names with no barcode leave the box hidden")
    }

    /// The box stays off until the person ticks it, so a run of an unreadable input names no `--keep-unchecked-samples`.
    func testTheBoxIsOffByDefault() {
        XCTAssertFalse(FASTQDemultiplexChanceCheck().keepsUncheckedSamples)
    }
}
