// ExtractAnnotationsSplicedProbeTests.swift - Probe V row EXTRACT-ANNOTATIONS-UNSPLICED
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe V (backlog-zero 2026-11-29), row EXTRACT-ANNOTATIONS-UNSPLICED (S1?). `bundle extract-annotations` fetches
// `start..<end` of each record (`BundleExtractAnnotationsSubcommand.swift:196`), so a CDS on two exons comes out with
// its intron. The BIO ruling (SCR2 rulings/BIO-c.md, L10): a record with blocks writes the blocks' bases joined in
// order, reverse-complemented as one sequence on the minus strand, as gffread `-x` writes a CDS on a `join()`.
//
// The fixture: 100 C, then exon 1 of 100 A, an intron of 100 G, exon 2 of 100 T, and 5 C. Red at the base, where each
// extracted sequence is 300 bases and holds the 100 G of the intron.

import ArgumentParser
import XCTest
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

final class ExtractAnnotationsSplicedProbeTests: XCTestCase {
    private var root: URL!

    private static let exon1 = String(repeating: "A", count: 100)
    private static let intron = String(repeating: "G", count: 100)
    private static let exon2 = String(repeating: "T", count: 100)
    private static let sequence = String(repeating: "C", count: 100) + exon1 + intron + exon2 + "CCCCC"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtractAnnotationsSplicedProbe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testACDSOnTwoExonsIsExtractedAsTheJoinedExons() async throws {
        let source = try makeSplicedBundle()
        let output = root.appendingPathComponent("CDS.lungfishref", isDirectory: true)

        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "CDS",
            "--output-bundle", output.path, "--quiet",
        ])
        try await command.run()

        let extracted = try await ReferenceBundle(url: output)
        let chromosomes = try XCTUnwrap(extracted.manifest.genome?.chromosomes)
        let lengths = Dictionary(uniqueKeysWithValues: chromosomes.map { ($0.name, Int($0.length)) })
        XCTAssertEqual(lengths["plusCDS"], 200, "two exons of 100 bases join to 200, and 300 holds the intron")
        XCTAssertEqual(lengths["minusCDS"], 200, "the same on the minus strand")

        let plus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "plusCDS", start: 0, end: 200))
        XCTAssertEqual(plus, Self.exon1 + Self.exon2, "the + strand CDS is exon 1 then exon 2, with no intron")
        XCTAssertFalse(plus.contains("G"), "no base of the intron is in the CDS")
        // The reverse complement of the join A(100)T(100) is A(100)T(100).
        let minus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "minusCDS", start: 0, end: 200))
        XCTAssertEqual(minus, Self.exon1 + Self.exon2, "the - strand CDS is the reverse complement of the join")
    }

    /// Lane V1: exons that are not their own reverse complement, so a minus-strand CDS that is not reverse-complemented,
    /// or is joined in the wrong order, reads differently from the right one. The header names each block, counted from 1.
    func testAMinusStrandJoinIsReverseComplementedOnceAndTheHeaderListsTheBlocks() async throws {
        let exon1 = String(repeating: "A", count: 70) + String(repeating: "C", count: 30)
        let exon2 = String(repeating: "T", count: 80) + String(repeating: "G", count: 20)
        let intron = String(repeating: "N", count: 100)
        let source = try makeSplicedBundle(sequence: String(repeating: "C", count: 100) + exon1 + intron + exon2 + "CCCCC")
        let output = root.appendingPathComponent("CDS-asymmetric.lungfishref", isDirectory: true)

        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "CDS",
            "--output-bundle", output.path, "--quiet",
        ])
        try await command.run()

        let extracted = try await ReferenceBundle(url: output)
        let chromosomes = try XCTUnwrap(extracted.manifest.genome?.chromosomes)
        let byName = Dictionary(uniqueKeysWithValues: chromosomes.map { ($0.name, $0) })
        XCTAssertEqual(byName["plusCDS"]?.length, 200)
        XCTAssertEqual(byName["minusCDS"]?.length, 200)
        XCTAssertEqual(byName["plusCDS"]?.fastaDescription, "source=chr1:101-200,301-400 strand=+")
        XCTAssertEqual(byName["minusCDS"]?.fastaDescription, "source=chr1:101-200,301-400 strand=-")

        let plus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "plusCDS", start: 0, end: 200))
        XCTAssertEqual(plus, exon1 + exon2, "the + strand CDS is exon 1 then exon 2")
        // The reverse complement of A(70)C(30)T(80)G(20) is C(20)A(80)G(30)T(70).
        let minus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "minusCDS", start: 0, end: 200))
        XCTAssertEqual(
            minus,
            String(repeating: "C", count: 20) + String(repeating: "A", count: 80)
                + String(repeating: "G", count: 30) + String(repeating: "T", count: 70),
            "the - strand CDS is the join in genomic order, reverse-complemented once"
        )
    }

    /// Lane V1 review (BIO) SF-3: a record of one block is its whole span and header, as before the fix.
    func testARecordOfOneBlockKeepsItsWholeSpanAndHeader() async throws {
        let source = try makeSplicedBundle(rows: [
            ["chr1", "100", "400", "plusGene", "0", "+", "100", "400", "0", "1", "300,", "0,", "gene", "ID=plusGene"],
            ["chr1", "100", "400", "minusGene", "0", "-", "100", "400", "0", "1", "300,", "0,", "gene", "ID=minusGene"],
        ])
        let output = root.appendingPathComponent("genes.lungfishref", isDirectory: true)

        let command = try BundleExtractAnnotationsSubcommand.parse([
            "--bundle", source.path, "--track", "genes", "--feature-type", "gene",
            "--output-bundle", output.path, "--quiet",
        ])
        try await command.run()

        let extracted = try await ReferenceBundle(url: output)
        let chromosomes = try XCTUnwrap(extracted.manifest.genome?.chromosomes)
        let byName = Dictionary(uniqueKeysWithValues: chromosomes.map { ($0.name, $0) })
        XCTAssertEqual(byName["plusGene"]?.length, 300)
        XCTAssertEqual(byName["minusGene"]?.length, 300)
        XCTAssertEqual(byName["plusGene"]?.fastaDescription, "source=chr1:101-400 strand=+")
        XCTAssertEqual(byName["minusGene"]?.fastaDescription, "source=chr1:101-400 strand=-")
        let plus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "plusGene", start: 0, end: 300))
        XCTAssertEqual(plus, Self.exon1 + Self.intron + Self.exon2, "a record of one block is its whole span")
        let minus = try await extracted.fetchSequence(region: GenomicRegion(chromosome: "minusGene", start: 0, end: 300))
        // The reverse complement of A(100)G(100)T(100) is A(100)C(100)T(100).
        XCTAssertEqual(minus, Self.exon1 + String(repeating: "C", count: 100) + Self.exon2)
    }

    /// `spliced.lungfishref`: one chromosome and a track with one CDS on two exons on each strand, or the BED12 `rows` given.
    private func makeSplicedBundle(sequence: String = ExtractAnnotationsSplicedProbeTests.sequence, rows: [[String]]? = nil) throws -> URL {
        let bundleURL = root.appendingPathComponent("spliced.lungfishref", isDirectory: true)
        let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genomeDir, withIntermediateDirectories: true)
        try ">chr1\n\(sequence)\n".write(to: genomeDir.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        let offset = ">chr1\n".utf8.count
        try "chr1\t\(sequence.count)\t\(offset)\t\(sequence.count)\t\(sequence.count + 1)\n"
            .write(to: genomeDir.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            formatVersion: "1.0",
            name: "Spliced Reference",
            identifier: "org.lungfish.tests.extract-annotations-spliced",
            source: SourceInfo(organism: "Test organism", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(sequence.count),
                chromosomes: [
                    ChromosomeInfo(
                        name: "chr1",
                        length: Int64(sequence.count),
                        offset: Int64(offset),
                        lineBases: sequence.count,
                        lineWidth: sequence.count + 1
                    ),
                ]
            )
        ).save(to: bundleURL)

        let annotationsDir = bundleURL.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotationsDir, withIntermediateDirectories: true)
        let bedURL = annotationsDir.appendingPathComponent("genes.bed")
        let dbURL = annotationsDir.appendingPathComponent("genes.db")
        // BED12 + type + attributes: blocks [100,200) and [300,400), sizes 100,100 and starts 0,200 from 100.
        let lines = rows ?? [
            ["chr1", "100", "400", "plusCDS", "0", "+", "100", "400", "0", "2", "100,100", "0,200", "CDS", "ID=plusCDS"],
            ["chr1", "100", "400", "minusCDS", "0", "-", "100", "400", "0", "2", "100,100", "0,200", "CDS", "ID=minusCDS"],
        ]
        try lines.map { $0.joined(separator: "\t") }.joined(separator: "\n").appending("\n")
            .write(to: bedURL, atomically: true, encoding: .utf8)
        let featureCount = try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: dbURL)
        let manifest = try BundleManifest.load(from: bundleURL)
        try manifest.addingAnnotationTrack(AnnotationTrackInfo(
            id: "genes",
            name: "Genes",
            path: "annotations/genes.bed",
            databasePath: "annotations/genes.db",
            annotationType: .gene,
            featureCount: featureCount
        )).save(to: bundleURL)
        return bundleURL
    }
}
