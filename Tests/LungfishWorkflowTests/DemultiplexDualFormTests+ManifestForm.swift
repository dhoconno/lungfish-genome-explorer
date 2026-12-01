// DemultiplexDualFormTests+ManifestForm.swift - The manifest's barcode rows hold the form the run searched
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X3-1 (DEMUX-MANIFEST-FORM-NOT-RECORDED, BIO review of DEMUX-DUAL-FORM section 5 item 3). A Both Ends run of a custom
// dual definition with no sample sheet reads the secondary sequence of each row as written, or reverse complemented when
// the column is the i5 primer's barcode (`secondaryForm`). Each barcode row of `demux-manifest.json` holds the bases the
// run searched, so a run that turned the column writes rc(column) as the row's `reverseSequence` and a run that read the
// column as written writes the column. Each test runs Cutadapt, as the tests of this class do.

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

extension DemultiplexDualFormTests {
    /// The form of the run's choice and the manifest's barcode rows, for a Both Ends run of `rows` on `reads` at 0/0.
    func manifestRows(_ rows: [Row], _ reads: [Read]) async throws -> (form: String, barcodes: [BarcodeResult]) {
        let output = dir.appendingPathComponent("demux-\(UUID().uuidString)", isDirectory: true)
        let result = try await DemultiplexingPipeline().run(
            config: config(try kit(rows), try writeFASTQ(reads), output, distance: 0, errorRate: 0.15),
            progress: { _, _ in }
        )
        return (Self.chosenForm(result), result.manifest.barcodes)
    }

    /// The reads carry the column reverse complemented, as the i5 primer's barcode, so the run turns it, searches
    /// rc(column) and its manifest says the same in each row.
    func testManifestRowsHoldTheSearchedFormWhenTheRunTurnsTheSecondarySequence() async throws {
        let (form, barcodes) = try await manifestRows(Self.threePairs, Self.reads(Self.threePairs, primer: true))
        XCTAssertTrue(form.hasPrefix("reverse-complemented "), form)
        XCTAssertEqual(barcodes.map(\.barcodeID).sorted(), Self.threePairs.map(\.name).sorted())
        for row in Self.threePairs {
            let barcode = try XCTUnwrap(barcodes.first { $0.barcodeID == row.name }, row.name)
            XCTAssertEqual(barcode.forwardSequence, row.first, "\(row.name) first barcode")
            XCTAssertEqual(barcode.reverseSequence, Self.rc(row.second), "\(row.name) secondary sequence as searched")
        }
    }

    /// The reads carry the column as written, so the run reads it as written and its manifest keeps the column.
    func testManifestRowsKeepTheColumnWhenTheRunReadsTheSecondarySequenceAsWritten() async throws {
        let (form, barcodes) = try await manifestRows(Self.threePairs, Self.reads(Self.threePairs, primer: false))
        XCTAssertTrue(form.hasPrefix("as-written "), form)
        XCTAssertEqual(barcodes.map(\.barcodeID).sorted(), Self.threePairs.map(\.name).sorted())
        for row in Self.threePairs {
            let barcode = try XCTUnwrap(barcodes.first { $0.barcodeID == row.name }, row.name)
            XCTAssertEqual(barcode.forwardSequence, row.first, "\(row.name) first barcode")
            XCTAssertEqual(barcode.reverseSequence, row.second, "\(row.name) secondary sequence as written")
        }
    }
}
