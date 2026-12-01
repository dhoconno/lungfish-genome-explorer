// BuildDbTaxTriageLooseMatchTests.swift - A row of an organism report counts no read that another row's list holds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X2-2, row TT-LOOSE-MATCH-SHARED-LIST. `taxTriageStrainGroups` gives each gcfmap strain to one
// row (TT-STRAIN-GROUP). A row that no gcfmap organism names falls back to the first gcfmap organism whose name begins
// its own or begins with it, and when another row already holds that organism it was given that row's list, so both rows
// counted the same reads. In a Kraken top report that is a genus row over a species row, whose clade count holds the
// species' reads, and the TT-m2 review keeps it. In an organism report every row is one organism that TaxTriage summed
// apart from the rest, so a read belongs to one row. Both tests stage a folder and read it through the command's parse
// and count seams with no samtools, and weigh each reference by the reads a BAM would hold on it.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO

final class BuildDbTaxTriageLooseMatchTests: XCTestCase {
    private typealias Subcommand = BuildDbCommand.TaxTriageSubcommand

    private static let sample = "sample1"

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "BuildDbTaxTriageLooseMatch")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// Red at the base, where `Human mastadenovirus`, which no gcfmap organism names, was given the list of
    /// `Human mastadenovirus C`, so the 5 reads on ACC1 and ACC2 counted in both rows, 10 in all, and the second row
    /// held ACC1 as its primary accession.
    func testOrganismReportRowWithNoStrainOfItsOwnCountsNoReadOfAnotherRow() throws {
        let result = try stage(gcfmap: [("ACC1", "Human mastadenovirus C"), ("ACC2", "Human mastadenovirus C")])
        let report = result.appendingPathComponent("report/\(Self.sample).odr.txt")
        try Self.write([
            ["Detected Organism", "Specimen ID", "# Reads Aligned", "Taxonomic ID #", "Status", "Breadth %", "TASS Score", "TASS Threshold"],
            ["Human mastadenovirus C", Self.sample, "5", "129951", "established", "1.0", "90", "70"],
            ["Human mastadenovirus", Self.sample, "5", "10508", "established", "1.0", "90", "70"],
        ], to: report)

        let parsed = try Subcommand.parse([result.path]).parseOrganismReports(at: [report], resultURL: result)
        let lists = Subcommand.organismAccessions(rows: parsed.rows, accessionMap: parsed.accessionMap)
        let reads = ["ACC1": 4, "ACC2": 1]
        var counted = 0
        for row in parsed.rows {
            guard let primary = row.primaryAccession else { continue }
            counted += lists(Self.sample, primary).reduce(0) { $0 + (reads[$1] ?? 0) }
        }

        XCTAssertEqual(counted, 5, "the 4 reads on ACC1 and the 1 on ACC2 count in one row only")
        let species = try XCTUnwrap(parsed.rows.first { $0.organism == "Human mastadenovirus C" })
        XCTAssertEqual(lists(Self.sample, try XCTUnwrap(species.primaryAccession)), ["ACC1", "ACC2"], "the row that holds the strain keeps both references")
        let other = try XCTUnwrap(parsed.rows.first { $0.organism == "Human mastadenovirus" })
        XCTAssertNil(other.primaryAccession, "the other row has no reference of its own, so it takes none from the species row")
    }

    /// Red before the X2-2 fold-in. The count pass recomputed the groups with sharing on, so a row that the tax-ID
    /// route linked to its own reference ACC3 still counted the species row's ACC1 and ACC2, 10 reads in all.
    func testTaxIDLinkedRowCountsItsOwnReferenceAndNotTheLooseMatchList() throws {
        let result = try stage(gcfmap: [
            ("ACC1", "Human mastadenovirus C"), ("ACC2", "Human mastadenovirus C"), ("ACC3", "Mastadenovirus hominis"),
        ])
        try FileManager.default.createDirectory(at: result.appendingPathComponent("map"), withIntermediateDirectories: true)
        try Self.write([
            ["Acc", "Assembly", "Organism_Name", "Description", "Mapped_Value"],
            ["ACC1", "GCF_000000000.1", "Human mastadenovirus C", "segment", "129951"],
            ["ACC2", "GCF_000000000.1", "Human mastadenovirus C", "segment", "129951"],
            ["ACC3", "GCF_000000000.1", "Mastadenovirus hominis", "segment", "10508"],
        ], to: result.appendingPathComponent("map/\(Self.sample).merged.taxid.tsv"))
        let report = result.appendingPathComponent("report/\(Self.sample).odr.txt")
        try Self.write([
            ["Detected Organism", "Specimen ID", "# Reads Aligned", "Taxonomic ID #", "Status", "Breadth %", "TASS Score", "TASS Threshold"],
            ["Human mastadenovirus C", Self.sample, "5", "129951", "established", "1.0", "90", "70"],
            ["Human mastadenovirus", Self.sample, "5", "10508", "established", "1.0", "90", "70"],
        ], to: report)

        let parsed = try Subcommand.parse([result.path]).parseOrganismReports(at: [report], resultURL: result)
        let lists = Subcommand.organismAccessions(rows: parsed.rows, accessionMap: parsed.accessionMap)
        let other = try XCTUnwrap(parsed.rows.first { $0.organism == "Human mastadenovirus" })
        XCTAssertEqual(other.primaryAccession, "ACC3", "the tax-ID route links the row to its own reference")
        XCTAssertEqual(lists(Self.sample, "ACC3"), ["ACC3"], "the row counts its own reference, not the species row's list")
        let reads = ["ACC1": 4, "ACC2": 1, "ACC3": 2]
        var counted = 0
        for row in parsed.rows {
            guard let primary = row.primaryAccession else { continue }
            counted += lists(Self.sample, primary).reduce(0) { $0 + (reads[$1] ?? 0) }
        }
        XCTAssertEqual(counted, 7, "the 5 reads of the species row and the 2 on ACC3 count once each")
    }

    /// Green at the base too. A genus row of a Kraken top report counts its clade, which holds its species' reads, so
    /// it keeps the species' list (TT-m2 BIO review, check 2).
    func testTopReportGenusRowKeepsItsSpeciesList() throws {
        let result = try stage(gcfmap: [("ACC1", "Orthohantavirus hantanense"), ("ACC2", "Orthohantavirus hantanense")])
        let top = result.appendingPathComponent("top/\(Self.sample).top_report.tsv")
        try FileManager.default.createDirectory(at: top.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.write([
            ["abundance", "clade_fragments_covered", "number_fragments_assigned", "rank", "taxid", "name"],
            ["0.5", "10.0", "3.0", "G", "1980442", "Orthohantavirus"],
            ["0.4", "7.0", "7.0", "S", "1980443", "Orthohantavirus hantanense"],
        ], to: top)

        let parsed = try Subcommand.parse([result.path]).parseTopReportTSVs(at: [top], resultURL: result)
        let lists = Subcommand.organismAccessions(rows: parsed.rows, accessionMap: parsed.accessionMap)

        for organism in ["Orthohantavirus", "Orthohantavirus hantanense"] {
            let row = try XCTUnwrap(parsed.rows.first { $0.organism == organism }, organism)
            XCTAssertEqual(row.primaryAccession, "ACC1", organism)
            XCTAssertEqual(lists(Self.sample, try XCTUnwrap(row.primaryAccession)), ["ACC1", "ACC2"], organism)
        }
    }

    // MARK: - Fixture

    /// A result folder with `report/`, and `combine/<sample>.combined.gcfmap.tsv` that lists `gcfmap`.
    private func stage(gcfmap: [(accession: String, organism: String)]) throws -> URL {
        let result = root.appendingPathComponent("taxtriage-loose-match", isDirectory: true)
        for folder in ["report", "combine"] {
            try FileManager.default.createDirectory(at: result.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Self.write(
            gcfmap.map { [$0.accession, "GCF_000000000.1", $0.organism, "\($0.organism) segment"] },
            to: result.appendingPathComponent("combine/\(Self.sample).combined.gcfmap.tsv")
        )
        return result
    }

    private static func write(_ rows: [[String]], to url: URL) throws {
        try Data((rows.map { $0.joined(separator: "\t") }.joined(separator: "\n") + "\n").utf8).write(to: url)
    }
}
