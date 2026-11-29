// TaxonTreeBlastCatchAllTests.swift - A "... sp." species roots no clade in the Kraken 2 tree
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishIO

/// BLAST-KRAKEN-CATCHALL (backlog zero, lane W8-7, BIO ruling BIO-c). A species whose name ends in " sp." is NCBI's
/// catch-all for records whose species nobody named, and the dump's clade already roots none at it
/// (`NCBITaxonomyLineage`, BLAST-CATCHALL-SPECIES). The tree's clade takes the same rule. A claim below it is judged at the
/// claimed taxon and its own descendants, and a claim on it keeps none of its children.
final class TaxonTreeBlastCatchAllTests: XCTestCase {
    private static let genus = 12059
    private static let catchAll = 463676
    private static let isolateA = 900001
    private static let cloneOfA = 900011
    private static let isolateB = 900002
    private static let ordinarySpecies = 12064
    private static let ordinaryChild = 12065

    /// "Human rhinovirus sp." over two isolates that need not be one species, with an ordinary species beside it.
    private let report = """
      0.00\t0\t0\tU\t0\tunclassified
    100.00\t100\t0\tR\t1\troot
    100.00\t100\t0\tD\t10239\t  Viruses
    100.00\t100\t5\tG\t12059\t    Enterovirus
     60.00\t60\t10\tS\t463676\t      Human rhinovirus sp.
     25.00\t25\t15\tS1\t900001\t        Human rhinovirus A isolate 1
     10.00\t10\t10\tS2\t900011\t          Human rhinovirus A isolate 1 clone a
     25.00\t25\t25\tS1\t900002\t        Human rhinovirus B isolate 2
     35.00\t35\t20\tS\t12064\t      Rhinovirus A
     15.00\t15\t15\tS1\t12065\t        Rhinovirus A isolate 3

    """

    func testAClaimBelowACatchAllIsJudgedAtTheClaimedTaxonAndItsDescendants() throws {
        let tree = try KreportParser.parse(text: report)

        let context = tree.blastTaxonomyContext(for: Self.isolateA)

        XCTAssertEqual(context.cladeTaxIds, [Self.isolateA, Self.cloneOfA], "A and its descendants")
        XCTAssertFalse(context.cladeTaxIds.contains(Self.isolateB), "B is not A's species")
        XCTAssertFalse(context.cladeTaxIds.contains(Self.catchAll), "the catch-all roots no clade")
        XCTAssertEqual(context.cladeNames, ["Human rhinovirus A isolate 1", "Human rhinovirus A isolate 1 clone a"])
        XCTAssertTrue(
            context.relatedTaxIds.isSuperset(of: [Self.isolateB, Self.catchAll, Self.ordinarySpecies]),
            "what the clade leaves out in the genus stays a relative"
        )
        XCTAssertEqual(
            BlastTaxonMatching.relation(
                hitOrganism: "Human rhinovirus B isolate 2", hitTaxId: Self.isolateB,
                queriedTaxonName: "Human rhinovirus A isolate 1", context: context
            ),
            .relative,
            "a hit on B does not support a claim on A"
        )
    }

    func testAClaimOnTheCatchAllKeepsNoneOfItsChildren() throws {
        let tree = try KreportParser.parse(text: report)

        let context = tree.blastTaxonomyContext(for: Self.catchAll)

        XCTAssertEqual(context.cladeTaxIds, [Self.catchAll])
        XCTAssertEqual(context.cladeNames, ["Human rhinovirus sp."])
        XCTAssertTrue(context.relatedTaxIds.isSuperset(of: [Self.isolateA, Self.isolateB, Self.cloneOfA]))
    }

    /// Green pin. A species that is no catch-all keeps its whole clade, and a claim below it is judged at it.
    func testAnOrdinarySpeciesKeepsItsWholeCladeAndRootsItsChildrensClaims() throws {
        let tree = try KreportParser.parse(text: report)

        XCTAssertEqual(tree.blastTaxonomyContext(for: Self.ordinarySpecies).cladeTaxIds, [Self.ordinarySpecies, Self.ordinaryChild])
        XCTAssertEqual(tree.blastTaxonomyContext(for: Self.ordinaryChild).cladeTaxIds, [Self.ordinarySpecies, Self.ordinaryChild])
    }
}
