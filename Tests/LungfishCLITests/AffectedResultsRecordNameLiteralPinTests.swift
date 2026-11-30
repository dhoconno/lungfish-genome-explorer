// AffectedResultsRecordNameLiteralPinTests.swift - The record names a row of the affected-results table waits for
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W6-4 (TT-LEGACY-LITERAL-UNPINNED and RECORDNAME-LITERALS-UNPINNED). A row of the table finds its
// results by the root name of their record, which `AffectedResults.RecordName` spells as a literal beside the writer's
// own. A rename on either side leaves every older test green and ends the row, since the row just stops matching.
// The TaxTriage name is held against the name the CLI writes. The other three are held against the literals their
// writers' own tests hold, namely `ImportCommandMetadataTests` and `SampleMetadataImportKeepsRunRecordTests` for the
// sample metadata import, `FullLengthONTMHCGenotypingPipelineTests` for the genotyping run and
// `FastqIngestKeepsExtractionRecordTests` for the extraction a merged ingest keeps (a record it builds by hand).
// Tests do run `lungfish extract taxa-collection`, for example `TaxaCollectionPairingTests`, but none reads the root
// record's name back, so the writer's literal at `ExtractTaxaCollectionCommand.swift:202,232` is held here only.

import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class AffectedResultsRecordNameLiteralPinTests: XCTestCase {
    /// The name the record of `lungfish build-db taxtriage` carries is `BuildDbProvenanceTool.workflowName`
    /// (`BuildDbCommand+Provenance.swift`), and the TT-LEGACY row reads a folder's root record by it.
    func testTheTaxTriageRootNameIsTheNameTheBuildDbCommandRecords() {
        XCTAssertEqual(BuildDbProvenanceTool.taxTriage.workflowName, AffectedResults.RecordName.buildDbTaxTriage)
        XCTAssertEqual(AffectedResults.RecordName.buildDbTaxTriage, "lungfish build-db taxtriage")
    }

    func testTheRootNamesOfAMetadataImportAnExtractionAndAGenotypingRunAreTheLiteralsTheirWritersRecord() {
        XCTAssertEqual(AffectedResults.RecordName.sampleMetadataImport, "Sample metadata import")
        XCTAssertEqual(AffectedResults.RecordName.extractTaxaCollection, "lungfish extract taxa-collection")
        XCTAssertEqual(
            AffectedResults.RecordName.fullLengthONTMHCGenotype, "lungfish fastq full-length-ont-mhc-genotype"
        )
    }
}
