// BlastUnplacedEValueTests.swift - A very short mate that misses the E-value says nothing beside a contradicting mate
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BLAST-UNPLACED-NO-EVALUE-TEST (lane W3A-4, review X3-5 B1). `fragmentRows` treats an Ambiguous mate with no tie that
// passes 90% identity and 80% coverage as a mate that cannot be placed, and such a mate beside a contradicting mate makes
// the pair read Ambiguous. That test had no E-value, so a very short mate whose whole length aligns but whose E-value
// misses the request's threshold also made the pair Ambiguous. Its alignment is weak, and the rule at
// `BlastService+Verdicts.swift` says a mate with a weak alignment says nothing, so the contradicting mate decides.

import XCTest
@testable import LungfishCore

final class BlastUnplacedEValueTests: XCTestCase {
    private let service = BlastService()
    private let taxonName = "Rotavirus A"

    /// A verified Bacillus subtilis mate: 76 of 76 bases at 100% identity and E 1e-30, outside the row's taxon.
    private var bacillusMate: BlastSearchResult {
        BlastSearchResult(queryId: "frag/2", queryLength: 76, hits: [
            BlastHit(
                accession: "AL009126.3", title: "Bacillus subtilis subsp. subtilis str. 168 complete genome",
                organism: "Bacillus subtilis", taxId: nil,
                hsps: [BlastHSP(bitScore: 140, evalue: 1e-30, identity: 76, alignLength: 76, queryFrom: 1, queryTo: 76)]
            ),
        ])
    }

    /// A very short mate whose best match is `organism`: all 24 bases align at 100% identity and 100% coverage, at
    /// E-value `evalue`.
    private func shortMate(_ organism: String, accession: String, evalue: Double) -> BlastSearchResult {
        BlastSearchResult(queryId: "frag/1", queryLength: 24, hits: [
            BlastHit(
                accession: accession, title: "\(organism), complete genome", organism: organism, taxId: nil,
                hsps: [BlastHSP(bitScore: 48.1, evalue: evalue, identity: 24, alignLength: 24, queryFrom: 1, queryTo: 24)]
            ),
        ])
    }

    /// The pair judged as a claim on an EsViritu row with no tax ID, through the request's E-value threshold of 1e-10.
    private func judgedPair(_ first: BlastSearchResult) throws -> BlastVerificationResult {
        try service.buildVerificationResult(
            request: BlastVerificationRequest(
                taxonName: taxonName, taxId: 0,
                sequences: [(id: "frag/1", sequence: String(repeating: "A", count: 24)),
                            (id: "frag/2", sequence: String(repeating: "C", count: 76))],
                database: "core_nt", eValueThreshold: 1e-10, acceptedTaxonNames: [taxonName]
            ),
            searchResults: [first, bacillusMate],
            rid: "R", submittedAt: Date(), completedAt: Date()
        )
    }

    /// The red test. The E. coli mate passes 90 and 80 but its E-value of 2e-3 misses 1e-10, so it is Ambiguous for its
    /// alignment alone and says nothing. The verified Bacillus mate decides, so the pair reads Contradicted.
    func testAnEValueWeakShortMateBesideAContradictingMateReadsContradicted() throws {
        let result = try judgedPair(shortMate("Escherichia coli", accession: "U00096.3", evalue: 2e-3))

        XCTAssertEqual(result.readResults.count, 1, "one molecule counts once")
        let fragment = try XCTUnwrap(result.readResults.first)
        XCTAssertEqual(fragment.verdict, .verified, "the contradicting mate decides, so the pair reads Contradicted")
        XCTAssertFalse(fragment.matchesQueriedTaxon)
        XCTAssertEqual(fragment.topHitOrganism, "Bacillus subtilis")
        XCTAssertEqual(result.contradictingCount, 1)
        XCTAssertEqual(result.supportingCount, 0)
        XCTAssertEqual(fragment.otherMates?.count, 1, "both mates stay in the row")
        XCTAssertEqual(fragment.otherMates?.first?.verdict, .ambiguous, "the short mate itself still reads Ambiguous")
        XCTAssertFalse(fragment.hasLCADisagreement, "a mate that says nothing is no disagreement")
    }

    /// Whatever the E-value-weak short mate's best match names, a first word of the row or the row itself, its alignment
    /// says nothing, as a weak-coverage mate's does (`BlastMateFirstWordTests.testTheOtherPairsKeepTheirRanking`).
    func testAnEValueWeakShortMateSaysNothingWhateverItsBestMatchNames() throws {
        for organism in ["Rotavirus C", "Rotavirus A strain X"] {
            let result = try judgedPair(shortMate(organism, accession: "KX362457.1", evalue: 2e-3))
            let fragment = try XCTUnwrap(result.readResults.first, organism)
            XCTAssertEqual(fragment.verdict, .verified, organism)
            XCTAssertFalse(fragment.matchesQueriedTaxon, organism)
            XCTAssertEqual(result.contradictingCount, 1, organism)
            XCTAssertEqual(result.supportingCount, 0, organism)
        }
    }

    /// Pin, green at the base. A short mate that meets the E-value exactly and whose best match shares only the first word
    /// of the row's name ("Rotavirus C" for "Rotavirus A") cannot be placed, so beside the Bacillus mate the pair still
    /// reads Ambiguous (BLAST-MATE-FIRSTWORD-CONTRADICTS).
    func testAShortFirstWordMateAtTheThresholdStillCannotBePlaced() throws {
        let result = try judgedPair(shortMate("Rotavirus C", accession: "KX362457.1", evalue: 1e-10))
        let fragment = try XCTUnwrap(result.readResults.first)

        XCTAssertEqual(fragment.verdict, .ambiguous, "one mate cannot be placed and the other disagrees")
        XCTAssertEqual(result.contradictingCount, 0)
        XCTAssertEqual(result.supportingCount, 0)
    }
}
