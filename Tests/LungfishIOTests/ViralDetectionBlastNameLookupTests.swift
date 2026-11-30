// ViralDetectionBlastNameLookupTests.swift - An EsViritu row with no tax ID is judged by the one ID its name has
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BLAST-NAMES-ROW-NO-VERDICT (lane X3-5, UX-BLAST-NOTAX backlog 2). A row whose accession the database table files under
// another species, as the `[tax adj: …]` rows of EsViritu are, has no tax ID, so it read Not judged even with NCBI Taxonomy
// installed. A name that NCBI Taxonomy files under exactly one ID now stands for the row. Every test reads a fixture in a
// temporary directory, never the installed databases.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport

final class ViralDetectionBlastNameLookupTests: XCTestCase {
    private var scratch: URL!
    private var database: URL!

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "esviritu-blast-name-lookup")
        database = scratch.appendingPathComponent("v3.2.4", isDirectory: true)
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(scratch)
    }

    private static let tableHeader = "Accession\tdescription\tName\tSegment\tkingdom\tphylum\ttclass\torder\tfamily\tgenus\tspecies\tsubspecies\tLength\tTaxID\tAssembly\tAsm_length\n"
    /// The table files the reference under its own species, while the result row says `s__Cripavirus` (the adjusted taxonomy).
    private static let rondaniRow = "NC_900001.1\tRondani's wasp virus 1, complete genome\tRondani's wasp virus 1\t\tk__Viruses\tp__Pisuviricota\tc__Pisoniviricetes\to__Picornavirales\tf__Dicistroviridae\tg__Cripavirus\ts__Rondani's wasp virus 1\t\t9000\t101\tGCF_900001.1\t9000\n"

    private func writeTable(_ text: String) throws {
        try text.write(
            to: database.appendingPathComponent("virus_pathogen_database.all_metadata.tsv"), atomically: true, encoding: .utf8
        )
    }

    /// Cripavirus (100) holds the species Rondani's wasp virus 1 (101) with one isolate (102), and two species that NCBI
    /// Taxonomy gives one name (201 and 202), as a name it files under more than one ID.
    private func writeTaxonomy() throws -> URL {
        let taxonomy = scratch.appendingPathComponent("ncbi-taxonomy", isDirectory: true)
        try FileManager.default.createDirectory(at: taxonomy, withIntermediateDirectories: true)
        let nodes: [(id: Int, parent: Int, rank: String)] = [
            (100, 1, "genus"), (101, 100, "species"), (102, 101, "no rank"), (201, 100, "species"), (202, 100, "species"),
        ]
        try nodes.map { "\($0.id)\t|\t\($0.parent)\t|\t\($0.rank)\t|\t\t|\t9\t|\t1\t|\t1\t|\t1\t|\t0\t|\t1\t|\t1\t|\t0\t|\t\t|\n" }
            .joined().write(to: taxonomy.appendingPathComponent("nodes.dmp"), atomically: true, encoding: .utf8)
        let names: [(id: Int, name: String)] = [
            (100, "Cripavirus"), (101, "Rondani's wasp virus 1"), (102, "Rondani's wasp virus 1 isolate X"),
            (201, "Twin virus 1"), (202, "Twin virus 1"),
        ]
        try names.map { "\($0.id)\t|\t\($0.name)\t|\t\t|\tscientific name\t|\n" }
            .joined().write(to: taxonomy.appendingPathComponent("names.dmp"), atomically: true, encoding: .utf8)
        return taxonomy
    }

    /// The walk's row, as EsViritu's result table writes it: the name carries the note, and the species is the adjusted one.
    private func detection(name: String) -> ViralDetection {
        ViralDetection(
            sampleId: "SRR1", name: name, description: "Rondani's wasp virus 1, complete genome",
            length: 9_000, segment: nil, accession: "NC_900001.1", assembly: "GCF_900001.1", assemblyLength: 9_000,
            kingdom: "k__Viruses", phylum: "p__Pisuviricota", tclass: "c__Pisoniviricetes", order: "o__Picornavirales",
            family: "f__Dicistroviridae", genus: "g__Cripavirus", species: "s__Cripavirus", subspecies: nil,
            rpkmf: 10, readCount: 2, coveredBases: 100, meanCoverage: 1, avgReadIdentity: 99, pi: 0,
            filteredReadsInSample: 1_000_000
        )
    }

    /// The red test of the lane. The table refuses the row's accession (another species), the row's name without its note is a
    /// scientific name of NCBI Taxonomy that no other ID holds, so that ID's species judges the row.
    func testARowWithNoTaxIdIsJudgedByTheOneIdItsNameHas() throws {
        try writeTable(Self.tableHeader + Self.rondaniRow)
        let taxonomy = try writeTaxonomy()
        let row = detection(name: "Rondani's wasp virus 1 [tax adj: Cripavirus]")
        XCTAssertNil(
            EsVirituDatabaseTaxonomy.taxId(accession: row.accession, species: row.species, databaseDirectory: database),
            "the fixture's row has no tax ID, as the walk's row does"
        )

        let context = row.blastTaxonomyContext(databaseDirectory: database, taxonomyDirectory: taxonomy)

        XCTAssertEqual(context.basis, .species, "a name that NCBI Taxonomy files under one ID gives the row a verdict")
        XCTAssertEqual(context.cladeTaxIds, [101, 102])
        XCTAssertEqual(context.cladeNames, ["Rondani's wasp virus 1"], "the name bare of the note, as no record carries it")
        XCTAssertEqual(context.relatedNames, [], "the adjusted species cell already names the genus")
    }

    /// Pins, green at the base. A name that no ID holds, a name filed under two IDs and an install with no table keep the
    /// names-only reading, which gives no verdict.
    func testARowWhoseNameHasNoOneIdKeepsTheNamesOnlyReading() throws {
        try writeTable(Self.tableHeader + Self.rondaniRow)
        let taxonomy = try writeTaxonomy()

        for name in ["Unknown virus 7 [tax adj: Cripavirus]", "Twin virus 1 [tax adj: Cripavirus]"] {
            let row = detection(name: name)
            let context = row.blastTaxonomyContext(databaseDirectory: database, taxonomyDirectory: taxonomy)
            XCTAssertEqual(context, row.blastTaxonomyContext, name)
            XCTAssertEqual(context.basis, .names, name)
        }

        let empty = scratch.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let row = detection(name: "Rondani's wasp virus 1 [tax adj: Cripavirus]")
        XCTAssertEqual(
            row.blastTaxonomyContext(databaseDirectory: empty, taxonomyDirectory: taxonomy), row.blastTaxonomyContext,
            "a database folder with no table says nothing about the row's tax ID"
        )
        XCTAssertEqual(
            row.blastTaxonomyContext(databaseDirectory: database, taxonomyDirectory: nil), row.blastTaxonomyContext,
            "no NCBI Taxonomy"
        )
    }
}
