// DemultiplexExactBareUnreadCaptionTests.swift - The caption under Keep Unchecked Samples says when no read name was read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-2, row DEMUX-EXACTBARE-CAPTION-UNREADABLE-INPUT (tsv:320). With Exact Bare Barcode the box shows for an
// input whose read names the dialog could not read, such as a virtual bundle whose reads are made at run time
// (DemultiplexExactBareUnreadableInputBoxTests). Its caption began "The read names carry this kit's barcodes", which the
// dialog never found out. `FASTQDialogExactBareKeepUncheckedTests` holds the control, an input whose names do carry them.

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow

@MainActor
final class DemultiplexExactBareUnreadCaptionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "exact-bare-unread-caption")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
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

    /// The box shows for the virtual bundle, and its caption does not say the names carry the kit's barcodes. It says the
    /// names could not be read, and still names the two ways on, the engine Read Names and Keep Unchecked Samples.
    func testAnInputWhoseNamesWereNotReadGetsACaptionThatSaysSo() async throws {
        let bundle = try makeVirtualBundle()
        XCTAssertNil(FASTQBundle.resolvePrimaryFASTQURL(for: bundle), "the fixture holds no FASTQ the dialog can read")
        let state = FASTQOperationDialogState(initialCategory: .demultiplexing, selectedInputURLs: [bundle])
        state.selectTool(.demultiplexBarcodes)
        state.demultiplexBarcodeSource = .builtinKit
        state.demultiplexKitID = BarcodeKitRegistry.fluidigmAccessArray.id
        state.demultiplexEngine = .exactBareBarcode
        await state.refreshDemultiplexChanceCheck()
        XCTAssertTrue(state.showsDemultiplexKeepUncheckedSamples, "the box is missing for an input whose names were not read")

        let caption = state.demultiplexKeepUncheckedSamplesCaptionForEngine

        XCTAssertNotEqual(
            caption, FASTQOperationDialogState.demultiplexExactBareKeepUncheckedSamplesCaption,
            "the caption speaks of names it never read: \(caption)"
        )
        XCTAssertTrue(caption.contains("could not read"), caption)
        XCTAssertTrue(caption.contains("choose the engine Read Names"), caption)
        XCTAssertTrue(caption.contains("Choose Keep Unchecked Samples only if"), caption)
        XCTAssertEqual(
            caption,
            "Lungfish could not read this input's read names before the run. If they carry this kit's barcodes, Exact Bare Barcode would find them in read sequences only by chance and the run is refused. To split reads by name, choose the engine Read Names. Choose Keep Unchecked Samples only if the read sequences carry these barcodes too, then check each sample against your sample sheet.",
            "the words UX confirmed for an input whose names were not read changed"
        )
    }
}
