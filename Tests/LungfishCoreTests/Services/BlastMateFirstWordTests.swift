// BlastMateFirstWordTests.swift - A pair with one mate that cannot be placed and one that contradicts the row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BLAST-MATE-FIRSTWORD-CONTRADICTS (lane X3-5, BLAST-FIRSTWORD-BIO ruling 2a). Before BLAST-ESVIRITU-FIRST-WORD the mate whose
// best match shares only the first word of the row's name counted as supporting, so the two mates disagreed and the pair read
// Ambiguous. That mate is now Ambiguous at weight 2, so the contradicting mate at weight 3 decided and the pair read
// Contradicted. A mate that cannot be placed is still no more than a mate that disagrees, so the pair reads Ambiguous again.

import XCTest
@testable import LungfishCore

final class BlastMateFirstWordTests: XCTestCase {
    private let service = BlastService()

    /// One mate of 76 bases, all aligned at E 1e-50, so the alignment alone makes it `.verified`.
    private func perfect(_ organism: String, accession: String) -> BlastHit {
        BlastHit(
            accession: accession, title: "\(organism), complete genome", organism: organism, taxId: nil,
            hsps: [BlastHSP(bitScore: 140, evalue: 1e-50, identity: 76, alignLength: 76, queryFrom: 1, queryTo: 76)]
        )
    }

    /// A hit of 28 of 76 bases, which is under the coverage threshold, so the mate is Ambiguous for its alignment alone.
    private func weak(_ organism: String) -> BlastHit {
        BlastHit(
            accession: "WEAK1", title: organism, organism: organism, taxId: nil,
            hsps: [BlastHSP(bitScore: 52.8, evalue: 1e-4, identity: 28, alignLength: 28, queryFrom: 1, queryTo: 28)]
        )
    }

    /// The pair `frag/1` and `frag/2` of an EsViritu row with no tax ID, judged by names: the first mate's best match is
    /// `first` and the second mate's is `second`.
    private func pair(_ first: BlastHit, _ second: BlastHit) throws -> BlastVerificationResult {
        let rows = service.assignVerdicts(
            searchResults: [
                BlastSearchResult(queryId: "frag/1", queryLength: 76, hits: [first]),
                BlastSearchResult(queryId: "frag/2", queryLength: 76, hits: [second]),
            ],
            eValueThreshold: 1e-10, queriedTaxonName: "Rotavirus A", acceptedTaxonNames: ["Rotavirus A"]
        )
        return BlastVerificationResult(
            taxonName: "Rotavirus A", taxId: 0, readResults: BlastService.fragmentRows(rows, eValueThreshold: 1e-10),
            submittedAt: Date(), completedAt: Date(), rid: "R", blastProgram: "blastn", database: "core_nt"
        )
    }

    /// The red test. Rotavirus C shares only "Rotavirus" with the row, and the other mate's best match is a bacterium.
    func testAPairWithAFirstWordOnlyMateAndAContradictingMateReadsAmbiguous() throws {
        let result = try pair(perfect("Rotavirus C", accession: "KX362457.1"), perfect("Escherichia coli", accession: "U00096.3"))

        let fragment = try XCTUnwrap(result.readResults.first)
        XCTAssertEqual(result.readResults.count, 1, "one molecule counts once")
        XCTAssertEqual(fragment.verdict, .ambiguous, "one mate cannot be placed and the other disagrees, as a supporting mate would")
        XCTAssertFalse(fragment.matchesQueriedTaxon)
        XCTAssertEqual(result.supportingCount, 0)
        XCTAssertEqual(result.contradictingCount, 0, "the pair counts neither way")
        XCTAssertEqual(fragment.otherMates?.count, 1, "both mates stay in the row")
    }

    /// Pins, green at the base. The ranking of the other mates stands: a supporting mate beside the first-word mate supports,
    /// a mate with a weak alignment beside a contradicting mate leaves the contradiction, and two contradicting mates
    /// contradict.
    func testTheOtherPairsKeepTheirRanking() throws {
        let supported = try pair(perfect("Rotavirus A strain X", accession: "KX362458.1"), perfect("Rotavirus C", accession: "KX362457.1"))
        XCTAssertEqual(supported.supportingCount, 1)
        XCTAssertEqual(supported.contradictingCount, 0)

        let weakBeside = try pair(weak("Rotavirus A"), perfect("Escherichia coli", accession: "U00096.3"))
        XCTAssertEqual(weakBeside.contradictingCount, 1, "a weak alignment says nothing, so the contradicting mate decides")
        XCTAssertEqual(weakBeside.supportingCount, 0)

        let both = try pair(perfect("Escherichia coli", accession: "U00096.3"), perfect("Bacillus subtilis", accession: "AL009126.3"))
        XCTAssertEqual(both.contradictingCount, 1)
    }
}
