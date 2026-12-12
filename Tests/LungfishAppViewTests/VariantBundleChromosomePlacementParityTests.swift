// VariantBundleChromosomePlacementParityTests.swift - The extraction and the viewer place variant chromosomes alike
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-VARIANT-ZERO-CALL-ALIAS (EXTRACTVAR review, SF-2). Extract Sequence copies the calls of the variant chromosome
// `VariantDatabase.viewerPlacement` names, and the viewer draws the calls of the variant chromosome its alias map names,
// so the two must agree. These tests pin three inputs the other tests of the row leave out. They are pins and not
// red-first tests, since `viewerPlacement` does not exist before the row. The numbers are counted by hand from the VCF
// lines and the bundle lengths below, not by LGE.

import XCTest
import os.log
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO

final class VariantBundleChromosomePlacementParityTests: XCTestCase {

    private let logger = Logger(subsystem: "com.lungfish.tests", category: "VariantBundleChromosomePlacementParityTests")
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VariantBundleChromosomePlacementParityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A `##contig` line of the VCF. A nil length writes no line.
    private struct Contig {
        let name: String
        let length: Int?
    }

    /// One A to G call of the VCF, at a 1-based position.
    private struct Call {
        let chromosome: String
        let position: Int
    }

    /// A reference bundle of one chromosome of 100 bases.
    private static let singleChromosomeBundle = [
        ChromosomeInfo(name: "chr1", length: 100, offset: 6, lineBases: 100, lineWidth: 101)
    ]

    /// A reference bundle of two segments, of 100 and 200 bases.
    private static let twoSegmentBundle = [
        ChromosomeInfo(name: "segA", length: 100, offset: 6, lineBases: 100, lineWidth: 101),
        ChromosomeInfo(name: "segB", length: 200, offset: 113, lineBases: 200, lineWidth: 201),
    ]

    /// A variant database of a VCF with the given `##contig` lines and calls.
    private func makeDatabase(contigs: [Contig], calls: [Call]) throws -> VariantDatabase {
        let vcfURL = directory.appendingPathComponent("\(UUID().uuidString).vcf")
        let dbURL = directory.appendingPathComponent("\(UUID().uuidString).db")
        let contigLines = contigs.compactMap { contig in
            contig.length.map { "##contig=<ID=\(contig.name),length=\($0)>" }
        }
        let callLines = calls.map { "\($0.chromosome)\t\($0.position)\t.\tA\tG\t.\tPASS\t." }
        let vcf = (["##fileformat=VCFv4.2"] + contigLines + ["#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO"] + callLines)
            .joined(separator: "\n") + "\n"
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        return try VariantDatabase(url: dbURL)
    }

    /// `x1` has no `##contig` line and calls at 1-based 5 and 95, so its furthest call ends at 95.
    private func makeNearDatabase() throws -> VariantDatabase {
        try makeDatabase(contigs: [Contig(name: "x1", length: nil)], calls: [Call(chromosome: "x1", position: 5), Call(chromosome: "x1", position: 95)])
    }

    /// `x2` has no `##contig` line and calls at 1-based 5 and 50, so its furthest call ends at 50.
    private func makeFarDatabase() throws -> VariantDatabase {
        try makeDatabase(contigs: [Contig(name: "x2", length: nil)], calls: [Call(chromosome: "x2", position: 5), Call(chromosome: "x2", position: 50)])
    }

    /// One VCF of three chromosomes, `ctgA` of 100, `ctgB` of 200 and `ctgZ` of 900, with one call on each. No name rule
    /// relates `ctgA` to `segA`, `ctgB` to `segB` or `ctgZ` to either.
    private func makeMultiChromosomeDatabase() throws -> VariantDatabase {
        try makeDatabase(
            contigs: [Contig(name: "ctgA", length: 100), Contig(name: "ctgB", length: 200), Contig(name: "ctgZ", length: 900)],
            calls: [Call(chromosome: "ctgA", position: 10), Call(chromosome: "ctgB", position: 20), Call(chromosome: "ctgZ", position: 30)]
        )
    }

    /// A chromosome with no `##contig` line stands on its furthest call, as it did before the row. On a bundle chromosome
    /// of 100 bases the proportional tolerance is 100 / 5 = 20 bases. The furthest call of `x1` ends at 95, a gap of 5,
    /// so `x1` is shown on `chr1`. The furthest call of `x2` ends at 50, a gap of 50, so `x2` is shown on nothing and is
    /// listed as unplaced.
    func testAChromosomeWithNoContigLineIsPlacedByItsFurthestCall() throws {
        let near = try makeNearDatabase().viewerPlacement(
            ofBundleChromosome: "chr1", bundleChromosomes: Self.singleChromosomeBundle
        )
        XCTAssertEqual(near.shownChromosome, "x1", "a gap of 5 is inside the tolerance of 20")
        XCTAssertEqual(near.unplacedChromosomes, [], "nothing is left unplaced")

        let far = try makeFarDatabase().viewerPlacement(
            ofBundleChromosome: "chr1", bundleChromosomes: Self.singleChromosomeBundle
        )
        XCTAssertNil(far.shownChromosome, "a gap of 50 is outside the tolerance of 20")
        XCTAssertEqual(far.unplacedChromosomes, ["x2"], "the chromosome no rule placed is listed")
    }

    /// A VCF of three chromosomes is placed jointly. `ctgA` has the length of `segA` and `ctgB` the length of `segB`, both
    /// within 10 bases, so each goes to its own bundle chromosome. `ctgZ` of 900 is longer than both, so the proportional
    /// pass skips it, and it is listed as unplaced whichever bundle chromosome is asked for.
    func testEachChromosomeOfAMultiChromosomeVCFGoesToItsOwnBundleChromosome() throws {
        let database = try makeMultiChromosomeDatabase()

        let onA = database.viewerPlacement(ofBundleChromosome: "segA", bundleChromosomes: Self.twoSegmentBundle)
        let onB = database.viewerPlacement(ofBundleChromosome: "segB", bundleChromosomes: Self.twoSegmentBundle)

        XCTAssertEqual(onA.shownChromosome, "ctgA", "the 100 bases of ctgA sit on segA")
        XCTAssertEqual(onB.shownChromosome, "ctgB", "the 200 bases of ctgB sit on segB")
        XCTAssertEqual(onA.unplacedChromosomes, ["ctgZ"], "ctgZ is longer than both segments")
        XCTAssertEqual(onB.unplacedChromosomes, ["ctgZ"], "the list does not depend on the chromosome asked for")
    }

    /// The viewer's alias map and the placement the extraction reads name the same variant chromosome for every bundle
    /// chromosome of the three databases above. A bundle chromosome the map has no entry for has no shown chromosome.
    func testTheViewersAliasMapIsThePlacementTheExtractionReads() throws {
        let cases: [(label: String, database: VariantDatabase, bundle: [ChromosomeInfo])] = [
            ("furthest call inside the tolerance", try makeNearDatabase(), Self.singleChromosomeBundle),
            ("furthest call outside the tolerance", try makeFarDatabase(), Self.singleChromosomeBundle),
            ("three chromosomes in one VCF", try makeMultiChromosomeDatabase(), Self.twoSegmentBundle),
        ]
        for testCase in cases {
            let aliasMap = SequenceViewerView.buildVariantChromosomeAliasMap(
                bundleChromosomes: testCase.bundle,
                variantDB: testCase.database,
                sequenceViewerLogger: logger,
                includeMaxPositionFallback: true
            )
            for chromosome in testCase.bundle {
                let placement = testCase.database.viewerPlacement(
                    ofBundleChromosome: chromosome.name, bundleChromosomes: testCase.bundle
                )
                XCTAssertEqual(
                    aliasMap[chromosome.name], placement.shownChromosome,
                    "\(testCase.label), bundle chromosome \(chromosome.name)"
                )
            }
        }
    }
}
