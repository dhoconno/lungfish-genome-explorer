// RNASeqExportMaskedOrderTests.swift - A masked table that lists its samples in another order is refused at export (backlog-zero lane X5-5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-EXPORT-MASKED-SAMPLE-ORDER (`RS-HANDOFF-BIO.md` section 5). `joinedMasked` labels the masked rows with the sample ids of
// the default table and never compared the masked table's own, and neither the writer nor the bundle reader checks the order, so a
// result whose two tables listed their samples apart would put the wrong sample on each column of counts.masked.tsv with no word.

import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class RNASeqExportMaskedOrderTests: RNASeqExportTestCase {
    /// The result as the reader returns it, with its masked table's samples listed in `order`.
    private func result(masked order: [String]?) throws -> RNASeqExportResult {
        let read = try RNASeqExportReader.read([try make(.init(name: "m", samples: ["S1", "S2", "S3"], masked: true))])[0]
        var held = read.result
        let at = try XCTUnwrap(held.counts.firstIndex { $0.entry.column == .masked })
        if let order { held.counts[at].table.sampleIDs = order }
        return RNASeqExportResult(url: read.url, result: held)
    }

    func testMaskedCountsThatListTheirSamplesInAnotherOrderAreRefused() throws {
        let other = try result(masked: ["S3", "S1", "S2"])
        XCTAssertThrowsError(try RNASeqExportJoin.make([other])) { error in
            let message = (error as? RNASeqExportRefusal)?.message ?? "\(error)"
            XCTAssertTrue(message.contains("The masked counts of m.lungfishrnaseq do not list the same samples in the same order as its gene counts"), message)
            XCTAssertTrue(message.contains("S3, S1, S2 against S1, S2, S3"), message)
            XCTAssertTrue(message.contains("counts.masked.tsv"), message)
            XCTAssertTrue(message.contains("Import the counts again"), message)
        }
    }

    /// The same order keeps the masked column as it was, labelled with the sample ids both tables hold.
    func testMaskedCountsInTheSameOrderAreJoinedAsBefore() throws {
        let join = try RNASeqExportJoin.make([try result(masked: nil)])
        XCTAssertEqual(join.counts.sampleIDs, ["S1", "S2", "S3"])
        XCTAssertEqual(join.masked?.sampleIDs, ["S1", "S2", "S3"])
        XCTAssertEqual(join.masked?.rows.map(\.id), ["G4"])
    }

    /// A masked table that lists other samples than the gene counts is not in the same order either.
    func testMaskedCountsThatListOtherSamplesAreRefused() throws {
        let other = try result(masked: ["S1", "S2", "S9"])
        XCTAssertThrowsError(try RNASeqExportJoin.make([other])) { error in
            XCTAssertTrue(((error as? RNASeqExportRefusal)?.message ?? "").contains("S1, S2, S9 against S1, S2, S3"), "\(error)")
        }
    }
}
