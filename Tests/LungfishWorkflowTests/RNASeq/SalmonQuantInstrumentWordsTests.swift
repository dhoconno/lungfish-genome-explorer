// SalmonQuantInstrumentWordsTests.swift - The quant record's instrument line for a flow cell id in the first field (backlog zero lane X5-7)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RS-INSTRUMENT-FC-ID. SEQC's BGI runs name each read with `FC` and a flow cell id first (`FCC0AYTACXX:1:1101:1460:1869`),
// and the quant record's line took that first field for an instrument id. The line takes its words from
// `SequencerInstrument.summary`, as the import record's `instrumentSummary` does, so `SequencerInstrumentTests` holds the
// words and this test holds the line of the quant record.

import Foundation
import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

final class SalmonQuantInstrumentWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "quant-instrument-words") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// The reads of the sidecar are named as SRR896663 of GSE47774 names them, with the facts in the second token.
    private func payload(_ name: String, header: String) throws -> URL {
        let url = root.appendingPathComponent("\(name).fastq")
        try Data("@\(header)\nACGT\n+\nIIII\n".utf8).write(to: url)
        var metadata = PersistedFASTQMetadata()
        metadata.sequencerInstrument = try FASTQReadLayoutClassifier.scanMates(in: url).instrument
        FASTQMetadataStore.save(metadata, for: url)
        return url
    }

    func testTheQuantRecordNamesAFlowCellFirstFieldAndNeverAnInstrumentId() throws {
        let flowCell = try payload("flow-cell", header: "SRR896663.1 FCC0AYTACXX:1:1101:1460:1869 length=100")
        let line = SalmonQuantRecordLines.instrument(payloads: [flowCell])
        XCTAssertFalse(line.contains("instrument id"), line)
        XCTAssertEqual(
            line, "Instrument: Unknown (the read name's first field FCC0AYTACXX, likely a flow cell), inferred from read names")
    }

    /// A first field that is an instrument id keeps its words, listed or not.
    func testTheQuantRecordKeepsTheWordsOfARealInstrumentId() throws {
        let novaSeq = try payload("novaseq", header: "A00488:61:HMLGNDSXX:4:1101:1000:2000 1:N:0:ACGT")
        XCTAssertEqual(SalmonQuantRecordLines.instrument(payloads: [novaSeq]),
                       "Instrument: NovaSeq 6000 (inferred from instrument id A00488), inferred from read names")
        let unlisted = try payload("unlisted", header: "ZZ99999:1:1101:1460:1869 1:N:0:ACGT")
        XCTAssertEqual(SalmonQuantRecordLines.instrument(payloads: [unlisted]),
                       "Instrument: Unknown (instrument id ZZ99999), inferred from read names")
    }
}
