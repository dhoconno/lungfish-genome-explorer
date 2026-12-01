// DemultiplexExactBareFluidigmClauseTests.swift - The Fluidigm clause of the Exact Bare refusal names only a kit that holds FLD0018
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2 lane X5-1, row EXACT-BARE-FLUIDIGM-CLAUSE-OTHER-KIT. Preflight refuses an Exact Bare Barcode run on
// reads that carry the Fluidigm CS1 or CS2 tag when the kit holds the sequence of FLD0018 or its reverse complement. The
// words said the tags and the insert hold Fluidigm barcodes by chance and that "this kit holds FLD0018", which does not
// fit a kit of the person's own barcodes that holds the same ten bases under another name. Such a kit is refused in words
// that name its own barcode, and a kit that holds FLD0018 keeps the words it had.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexExactBareFluidigmClauseTests: XCTestCase {
    /// The red test. The kit is the person's own, and its barcode bc02 has the sequence of FLD0018.
    func testAKitThatIsNotFluidigmIsRefusedInWordsThatNameItsOwnBarcode() async throws {
        let root = try TestTempDirectory.make(prefix: "demux-exactbare-fluidigm-clause")
        defer { TestTempDirectory.cleanup(root) }
        let kit = try BarcodeKitRegistry.loadCustomKit(text: "bc01,ACGGTCATAC\nbc02,CATGTCGTCA\nbc03,TGACCATGTT\n", name: "Own barcodes")
        let tag = ONTFluidigmAmpliconMaterializer.defaultForwardPrimer
        let read = "GATTACAGATTACAGATTACAGATTACAGATTACA" + tag + "CCGTAGGATCCGATAGGCTATTCAGGAT"
        let input = root.appendingPathComponent("tagged.fastq")
        try (0..<20).map { "@r\($0)\n\(read)\n+\n\(String(repeating: "I", count: read.count))\n" }.joined()
            .write(to: input, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: kit, outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            threads: 1, engine: .exactBareBarcode
        )
        do {
            try await DemultiplexingPipeline().preflight(config: config)
            XCTFail("Exact Bare passed reads that carry the Fluidigm tag")
        } catch let error as DemultiplexError {
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("20 of the first 20 reads carry the Fluidigm CS1 or CS2 tag"), words)
            XCTAssertTrue(words.contains("bc02"), words)
            XCTAssertFalse(words.contains("FLD0018"), words)
            XCTAssertFalse(words.contains("hold Fluidigm barcodes by chance"), words)
            for step in ["nothing was run", "ONT Fluidigm Sample Split", "--engine header-index"] {
                XCTAssertTrue(words.contains(step), "\(step): \(words)")
            }
        }
    }

    /// A kit that holds FLD0018 is a Fluidigm kit, and its words keep the clause and the barcode's name.
    func testAKitThatHoldsFLD0018KeepsTheFluidigmWords() {
        let words = DemultiplexError.exactBareFluidigmTags(tagged: 20, read: 20).localizedDescription
        XCTAssertTrue(words.contains("hold Fluidigm barcodes by chance"), words)
        XCTAssertTrue(words.contains("FLD0018"), words)
    }
}
