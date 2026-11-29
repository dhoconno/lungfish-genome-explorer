// BlastNoTaxIdContainmentTests.swift - A hit with no tax ID whose name is broader than the row's counts neither way
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// BLAST-NOTAXID-CONTAINMENT (backlog zero, lane W8-7, BIO ruling BIO-c). With no tax ID on the hit, the name rule
/// judges it. Containment supports only when the hit's name holds the row's name, so it is as narrow or narrower. A hit
/// that the row's name holds is broader ("Rotavirus" for "Rotavirus A"), and it counts neither way, as a hit that
/// shares only the first word does (BLAST-ESVIRITU-FIRST-WORD).
final class BlastNoTaxIdContainmentTests: XCTestCase {
    private let service = BlastService()

    /// One read of 76 bases, all aligned at E 1e-50, so the alignment alone makes the verdict `.verified`.
    private func perfectHit(_ organism: String, accession: String) -> BlastHit {
        BlastHit(
            accession: accession,
            title: "\(organism), complete genome",
            organism: organism,
            taxId: nil,
            hsps: [BlastHSP(bitScore: 140, evalue: 1e-50, identity: 76, alignLength: 76, queryFrom: 1, queryTo: 76)]
        )
    }

    /// A row judged by names, so the name rule decides the first record.
    private func judgeByNames(_ hits: [BlastHit], names: [String] = ["Rotavirus A"]) -> BlastVerificationResult {
        let context = BlastTaxonomyContext(cladeNames: names, basis: .names)
        let rows = service.assignVerdicts(
            searchResults: [BlastSearchResult(queryId: "r1", queryLength: 76, hits: hits)],
            eValueThreshold: 1e-10,
            queriedTaxonName: "Rotavirus A",
            acceptedTaxIds: context.cladeTaxIds,
            acceptedTaxonNames: context.cladeNames
        )
        return BlastVerificationResult(
            taxonName: "Rotavirus A", taxId: 0, readResults: rows, submittedAt: Date(), completedAt: Date(),
            rid: "R", blastProgram: "blastn", database: "core_nt"
        )
    }

    /// "Rotavirus" with no tax ID names a broader group than the row "Rotavirus A", so the read cannot be placed.
    func testAHitWhoseNameTheRowsNameHoldsCountsNeitherWayWithNoTaxId() throws {
        for names in [["Rotavirus A"], []] {
            let result = judgeByNames([perfectHit("Rotavirus", accession: "KX000010.1")], names: names)
            let read = try XCTUnwrap(result.readResults.first)
            XCTAssertEqual(read.verdict, .ambiguous, "a broader name cannot say, names \(names)")
            XCTAssertFalse(read.matchesQueriedTaxon, "names \(names)")
            XCTAssertNil(read.topHitRelation, "no tax ID, so the name rule decided")
            XCTAssertEqual(result.supportingCount, 0, "names \(names)")
            XCTAssertEqual(result.contradictingCount, 0, "names \(names)")
        }
    }

    /// Green pin. A name that holds the row's name is as narrow or narrower, so it still supports.
    func testAHitThatHoldsTheRowsNameStillSupportsWithNoTaxId() throws {
        for organism in ["Rotavirus A strain X", "Rotavirus A", "Human rotavirus A", "Rotavirus A isolate RVA/Human-wt/USA/2009/G1P[8]", "Rotavirus A segment 4"] {
            let result = judgeByNames([perfectHit(organism, accession: "KX000011.1")], names: [])
            let read = try XCTUnwrap(result.readResults.first)
            XCTAssertEqual(read.verdict, .verified, organism)
            XCTAssertTrue(read.matchesQueriedTaxon, organism)
            XCTAssertEqual(result.supportingCount, 1, organism)
        }
    }

    /// `hitMatchesQueriedTaxon` follows the verdict rule, while `organismMatchesTaxon` keeps saying that one name holds
    /// the other.
    func testTheNameHelpersFollowTheVerdictRuleForABroaderHit() {
        XCTAssertFalse(BlastService.hitMatchesQueriedTaxon(
            hitOrganism: "Rotavirus", hitTaxId: nil, queriedTaxonName: "Rotavirus A",
            acceptedTaxIds: [], acceptedTaxonNames: []
        ))
        XCTAssertTrue(BlastService.hitMatchesQueriedTaxon(
            hitOrganism: "Rotavirus A strain X", hitTaxId: nil, queriedTaxonName: "Rotavirus A",
            acceptedTaxIds: [], acceptedTaxonNames: []
        ))
        XCTAssertTrue(BlastService.organismMatchesTaxon(hitOrganism: "Rotavirus", queriedTaxonName: "Rotavirus A"))
    }
}
