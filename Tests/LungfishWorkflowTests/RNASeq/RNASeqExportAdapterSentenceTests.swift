// RNASeqExportAdapterSentenceTests.swift - The export record names the adapter each source's trim used, and says so in one
// sentence when the sources differ (backlog zero, lane W9-5, row RNASEQ-EXPORT-JOIN-NO-ADAPTER-SENTENCE, ruling BIO-b)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The adapters are cut before counting, and a kit difference is a batch fact and not a difference in counting, so the join
// refuses nothing. The record of the export carried neither adapter, so a reader could not tell that the results joined held
// an Illumina-trimmed and a Nextera-trimmed batch.

import XCTest
import Foundation
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class RNASeqExportAdapterSentenceTests: RNASeqExportTestCase {
    typealias Fix = RNASeqExportFixture
    private let illuminaWords = "Trim Galore 2.3.0 auto-detected the Illumina adapter AGATCGGAAGAGC in read 1."
    private let nexteraWords = "Trim Galore 2.3.0 auto-detected the Nextera adapter CTGTCTCTTATA in read 1."

    /// One result written with the one writer as the fixture writes it, with `steps` in its record.
    private func result(_ name: String, samples: [String], steps: [ProvenanceStep]) throws -> URL {
        let scratch = analyses.deletingLastPathComponent().appendingPathComponent("inputs-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let genes = ["G1", "G2", "G3", "G4"]
        var genesText = "gene_id\tname\tbiotype\tcontig\tlength\tnot_host\tmask\tunreliable\n"
        for id in genes { genesText += "\(id)\t\(id)\tprotein_coding\tchr1\t1000\tfalse\t\t\n" }
        let genesURL = scratch.appendingPathComponent("genes.tsv")
        try genesText.write(to: genesURL, atomically: true, encoding: .utf8)
        var sources: [RNASeqResultWriter.SourceFile] = []
        for id in samples {
            let file = scratch.appendingPathComponent("quant-\(id).sf")
            try "Name\tLength\tNumReads\nT1\t1000\t\(id.count)\n".write(to: file, atomically: true, encoding: .utf8)
            sources.append(.init(url: file, relativePath: "quant.sf", sample: id, tool: Fix.salmonReads.tool))
        }
        let rows = genes.enumerated().map { gene, id in
            RNASeqCountTable.Row(id: id, counts: samples.indices.map { Double(10 * (gene + 1) + $0) })
        }
        let groups = ["TB", "HIV"]
        let request = RNASeqResultWriter.Request(
            name: name, modality: .bulk, origin: .init(kind: .quantified), route: Fix.salmonReads, referenceSet: Fix.humanSet,
            samples: samples.enumerated().map { RNASeqSampleRecord(id: $0.element, group: groups[$0.offset % 2], runs: [$0.element]) },
            genes: .referenceSetTable(url: genesURL, keeping: genes),
            counts: [.init(rows: .gene, column: .default, unit: .estimated, table: RNASeqCountTable(sampleIDs: samples, rows: rows))],
            sourceFiles: sources, notHost: [], quality: nil)
        let url = analyses.appendingPathComponent("\(name).lungfishrnaseq", isDirectory: true)
        var envelope = ProvenanceEnvelope(workflowName: "RNA-seq quantification", toolName: "lungfish-cli", toolVersion: "test")
        envelope.steps = steps
        try RNASeqResultWriter(provenanceWriter: ProvenanceWriter(signingProvider: nil)).write(request, to: url, envelope: envelope)
        return url
    }

    /// The trim steps of `samples`, one call each, trimmed with the saved report (Illumina) or its Nextera form.
    private func trims(_ samples: [String], nextera: Bool) throws -> [ProvenanceStep] {
        let report = nextera ? try TrimGaloreAdapterReportTests.nexteraReport() : try TrimGaloreAdapterReportTests.illuminaReport()
        let console = nextera ? TrimGaloreAdapterReportTests.nexteraLine : TrimGaloreAdapterReportTests.illuminaLine
        return samples.map { TrimGaloreAdapterReportTests.trimStep($0, report: report, console: console) }
    }

    private func exportRecord(_ results: [URL]) throws -> ProvenanceEnvelope {
        let out = root.appendingPathComponent("out", isDirectory: true)
        let settings = RNASeqExportSettings(design: ["group"], contrasts: [.init(factor: "group", numerator: "TB", denominator: "HIV")])
        try RNASeqExport.run(results: results, sheet: nil, settings: settings, output: out, argv: ["lungfish-cli", "rnaseq", "export"])
        return try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: out))
    }

    private func adapters(of record: ProvenanceEnvelope) -> [ParameterValue?] {
        guard case .array(let entries)? = record.options.resolvedDefaults["results"] else { return [] }
        return entries.map { entry in
            if case .dictionary(let fields) = entry { return fields["adapter"] } else { return nil }
        }
    }

    /// An export of an Illumina-trimmed result and a Nextera-trimmed result names both adapters in its `results` and holds
    /// the sentence for samples of different adapters. The join refuses nothing.
    func testAnExportJoiningAnIlluminaAndANexteraTrimmedResultNamesBoth() throws {
        let illumina = try result("illumina", samples: ["S1", "S2"], steps: try trims(["S1", "S2"], nextera: false))
        let nextera = try result("nextera", samples: ["U1", "U2"], steps: try trims(["U1", "U2"], nextera: true))
        let record = try exportRecord([illumina, nextera])
        XCTAssertEqual(adapters(of: record), [.string(illuminaWords), .string(nexteraWords)])
        XCTAssertEqual(
            record.options.resolvedDefaults["adapters"],
            .string("Trim Galore chose different adapters for the samples of this result, the Illumina adapter AGATCGGAAGAGC "
                + "for S1 and S2 and the Nextera adapter CTGTCTCTTATA for U1 and U2."))
    }

    /// Sources of one adapter carry its sentence each, and the record holds no sentence of different adapters.
    func testSourcesOfOneAdapterCarryItsSentenceAndTheRecordHoldsNoDifferenceSentence() throws {
        let first = try result("first", samples: ["S1", "S2"], steps: try trims(["S1", "S2"], nextera: false))
        let second = try result("second", samples: ["U1", "U2"], steps: try trims(["U1", "U2"], nextera: false))
        let record = try exportRecord([first, second])
        XCTAssertEqual(adapters(of: record), [.string(illuminaWords), .string(illuminaWords)])
        XCTAssertNil(record.options.resolvedDefaults["adapters"])
    }

    /// A source whose record holds no trim call, such as an import, reads Not recorded, and one adapter makes no difference.
    func testASourceWithNoTrimCallReadsNotRecorded() throws {
        let trimmed = try result("trimmed", samples: ["S1", "S2"], steps: try trims(["S1", "S2"], nextera: false))
        let imported = try result("imported", samples: ["U1", "U2"], steps: [])
        let record = try exportRecord([trimmed, imported])
        XCTAssertEqual(adapters(of: record), [.string(illuminaWords), .string("Not recorded")])
        XCTAssertNil(record.options.resolvedDefaults["adapters"])
    }
}
