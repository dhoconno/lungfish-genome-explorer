// AffectedResultsAnnotationTableExportTests.swift - The affected row of an Annotations table exported under a dropped rule
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Fix ANNBAR, ruling BIOQ6 items 2 to 8 (ANNOTATION-BAR-DROPPED-RULE). Up to Preview 2026.11.24 (17377) the Annotations
/// filter bar dropped a region, start or end value it could not read, so with another rule after a `;` the table showed
/// rows from outside the region, and with no `;` it read only `key:` forms, so `chr=NC_045512` was a name search with 0
/// rows. `bundle export-annotation-table` wrote the rows the table showed, and its record keeps the bar text as `text=`.
/// The oracle is f7cfdf6c0's `parseAnnotationFilterText`: a `;` text cut at each `;` by the first operator of its list,
/// one with no `;` cut at its spaces, reading only `type:`, `chr:`, `chrom:`, `strand:`, `start:`, `end:` and `region:`.
final class AffectedResultsAnnotationTableExportTests: XCTestCase {
    private let rowID = "ANNOTATION-BAR-DROPPED-RULE"
    private let fixCommit = "2f92ac554"

    /// A `bundle export-annotation-table` record of `tab` whose query holds `text`, written by `app`.
    private func export(_ text: String?, tab: String = "annotations", app: String = "Lungfish 2026.11.24 (17377)") -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish bundle export-annotation-table"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "bundle", "export-annotation-table", "/p/b.lungfishref", "--tab", tab]
        let query = ["columnFilters=", "sort=database-default:ascending"] + (text.map { ["text=\($0)"] } ?? []) + ["types=gene"]
        envelope.options = ProvenanceOptions(
            explicit: ["tab": .string(tab), "outputFormat": .string("tsv")],
            resolvedDefaults: ["query": .array(query.map(ParameterValue.string)), "rowCount": .integer(0)]
        )
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private func row() throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
    }

    /// BIOQ6 item 8: texts f7cfdf6c0 read as no filter beside another rule, or as a name search with 0 rows.
    private let misread = [
        "type=gene; region=chr1", "type=gene; region=chr1:1,000-2,000", "chr=chr1; start=1,000", "chr=NC_045512",
        "region=NC_045512:1-100", "type=gene", "text=geneX", "region:chr1", "start:1,000",
        // Review ANNBAR SF2: f7cfdf6c0's `;` arm applied `!=` as `=` (the opposite set) and made `key:value` a name search,
        // and with no `;` it read `!=`, `chromosome:`, `text:`, `name:` and `id:` as name searches with 0 rows.
        "type!=gene; chr=NC_045512", "type!=gene;", "chr:NC_1; type=gene", "chromosome:NC_1", "text:geneX", "type!=gene",
        // BIOQ7 item 6: f7cfdf6c0's `;` arm applied every operator on a key it reads as `=`, so `end>2000` set end=2000.
        "end>2000; chr=NC_1", "type~gene; chr=NC_1",
        // Review ANNBAR2 SF1: with no `;`, f7cfdf6c0 read only `key:` and made any other operator a name search, 0 rows.
        "type~gene", "text~geneX", "end>2000",
        // ANNBAR3 ruling 1, widened to every other operator, and ruling 2: white space between a key and its operator or
        // value, which f7cfdf6c0 split into name words (ANNOTATION-BAR-SPACED-RULE).
        "type!~gene", "end<2000", "start>=1", "end<=2000", "chr^=NC_1", "chr$=NC_1", "chr~NC_045512",
        "type = gene", "text ~ geneX", "chr = NC_045512", "type= gene", "type : gene",
    ]

    /// BIOQ6 item 8: texts not this row's. A dropped rule alone showed every row (S2, words and no row), and the rest
    /// f7cfdf6c0 read as written. f7cfdf6c0 read `~` on text as a name search, as this version does (review ANNBAR SF2).
    private let notThisRow = [
        "region=chr1;", "region=chr1:1,000-2,000;", "type=gene; region=NC_045512:1-100", "chr:NC_045512", "geneX",
        "type:gene", "region:NC_045512:100-900", "text~geneX; type=gene",
    ]

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row()
        XCTAssertEqual(row.kinds.map(\.rawValue), ["annotationTableExportDroppedRule"])
        XCTAssertNil(row.firstBuild, "the bar read these forms so from before any build a row names")
        XCTAssertEqual(row.lastBuild, 17377, "Preview 2026.11.24")
        XCTAssertEqual(row.fixCommit, fixCommit, "the ANNBAR3 bar fix, 2f92ac5547805e83ddb2653740acc58477506044")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[fixCommit], 18054, "git rev-list --count 2f92ac554")
        XCTAssertEqual(row.sentence, "The version that wrote this table misread some filter rules, such as region=chr1 after a "
            + "semicolon or chr=NC_045512 on its own, as no filter or as no rows, so the table may hold annotations from outside "
            + "the region or none.")
        XCTAssertEqual(row.whatToDo, "Export the table again with this version.")
    }

    /// The oracle table. Each misread text shows the row on an Annotations export of 17377, and no other text does.
    func testTheOracleTableOfF7cfdf6c0() {
        for text in misread {
            XCTAssertEqual(shown(export(text)), [rowID], "f7cfdf6c0 misread \(text)")
        }
        for text in notThisRow {
            XCTAssertEqual(shown(export(text)), [], "\(text) is not this row's")
        }
    }

    /// Only an Annotations export: a Variants record is AFF11's, and a Samples record none.
    func testOnlyAnAnnotationsExportShowsTheRow() {
        XCTAssertFalse(shown(export("chr=NC_045512", tab: "variants")).contains(rowID), "a Variants record is AFF11's")
        XCTAssertFalse(shown(export("type=gene; region=chr1", tab: "variants")).contains(rowID))
        XCTAssertEqual(shown(export("chr=NC_045512", tab: "samples")), [], "a Samples export")
        XCTAssertEqual(shown(export(nil)), [], "a query with no text entry")
        XCTAssertEqual(shown(export("")), [], "an empty text")
    }

    /// The fix build shows none, and a candidate packaged before it does.
    func testTheFixBuildShowsNoneAndACandidateBeforeItShowsTheRow() throws {
        let row = try row()
        XCTAssertTrue(row.mayHold(build: 17377), "Preview 2026.11.24")
        XCTAssertTrue(row.mayHold(build: 18041), "a candidate packaged before aefe0376a")
        XCTAssertTrue(row.mayHold(build: 18053), "a candidate packaged before 2f92ac554")
        XCTAssertFalse(row.mayHold(build: 18054), "2f92ac554 is build 18054")
        XCTAssertEqual(shown(export("chr=NC_045512", app: "Lungfish 2026.11.25 (18054)")), [], "the fix build")
        XCTAssertEqual(shown(export("chr=NC_045512", app: "Lungfish 2026.11.21 (15190)")), [rowID], "Stable 2026.11.21")
    }
}
