// BlastJudgeSavedHitsTests.swift - A saved Not judged result, judged again from the hits it kept
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// X10-7 row BLAST-JUDGE-SAVED-HITS. A result saved with no NCBI Taxonomy reads Not judged, and its record keeps only the
// top 5 hits of each read. Once the dump is installed those hits can be judged against the species clade again, in
// memory, with nothing written back. No network, no process.

import XCTest
import LungfishCore

final class BlastJudgeSavedHitsTests: XCTestCase {
    private func hit(_ rank: Int, _ organism: String, _ taxId: Int?, bit: Double = 200) -> BlastHitSummary {
        BlastHitSummary(
            rank: rank, accession: "ACC\(rank)", organism: organism, taxId: taxId, percentIdentity: 99, queryCoverage: 100,
            eValue: 1e-50, bitScore: bit, alignmentLength: 150
        )
    }

    /// A verified read whose saved marks are those of the row's own tax ID and name, which took a record of another
    /// species by its name (`matches`).
    private func read(_ id: String, _ hits: [BlastHitSummary], matches: Bool, mates: [BlastReadResult]? = nil) -> BlastReadResult {
        BlastReadResult(
            id: id, verdict: .verified, topHitOrganism: hits[0].organism, topHitAccession: hits[0].accession,
            percentIdentity: 99, queryCoverage: 100, eValue: 1e-50, alignmentLength: 150, bitScore: hits[0].bitScore,
            topHits: hits, matchesQueriedTaxon: matches, topHitRelation: matches ? .clade : .outside, otherMates: mates
        )
    }

    private func saved(_ reads: [BlastReadResult]) -> BlastVerificationResult {
        BlastVerificationResult(
            taxonName: "Rotavirus A", taxId: 28875, readResults: reads, submittedAt: Date(timeIntervalSince1970: 1_800_000_000),
            completedAt: Date(timeIntervalSince1970: 1_800_000_060), rid: "RID-JUDGE", blastProgram: "blastn", database: "core_nt"
        ).judged(at: .rowTaxId)
    }

    /// The species clade of tax ID 28875 and its strain 10941. The dump files "Rotavirus A-like virus" (77777) outside it,
    /// so the builder withheld the name "Rotavirus A".
    private let species = BlastTaxonomyContext(cladeTaxIds: [28875, 10941], cladeNames: [], basis: .species)

    private var threeReads: [BlastReadResult] {
        [
            read("r1", [hit(1, "Human rotavirus A", 10941)], matches: true),
            read("r2", [hit(1, "Rotavirus A", 28875)], matches: true),
            read("r3", [hit(1, "Rotavirus A-like virus", 77777)], matches: true),
        ]
    }

    func testASavedNotJudgedResultIsJudgedAgainFromItsSavedHits() throws {
        let result = saved(threeReads)
        XCTAssertEqual(result.confidence, .notJudged, "the premise: no verdict is shown for a result judged at its row's tax ID")

        let again = try XCTUnwrap(result.judgedAgain(with: species))

        XCTAssertEqual(again.judgedAt, .species)
        XCTAssertEqual(again.supportingCount, 2, "the strain inside the species supports, as the species' own ID does")
        XCTAssertEqual(again.contradictingCount, 1, "the record of another species that held the row's name no longer supports")
        XCTAssertEqual(again.confidence, .mixed)
        XCTAssertEqual(again.readResults.map(\.topHitRelation), [.clade, .clade, .outside])
        XCTAssertEqual(again.readResults.map(\.id), ["r1", "r2", "r3"])
        XCTAssertEqual(again.rid, "RID-JUDGE")
        XCTAssertEqual(result.judgedAt, .rowTaxId, "the saved result is a value, so it is not changed")
    }

    func testAReadWithNoHitsAndAReadWithNoAnswerKeepTheirVerdicts() throws {
        let none = BlastReadResult(id: "r-none", verdict: .unverified)
        let failed = BlastReadResult(id: "r-error", verdict: .error, errorMessage: "NCBI sent no entry for this read")

        let again = try XCTUnwrap(saved([threeReads[0], none, failed]).judgedAgain(with: species))

        XCTAssertEqual(again.readResults.map(\.verdict), [.verified, .unverified, .error])
        XCTAssertEqual(again.readResults[2].errorMessage, "NCBI sent no entry for this read")
        XCTAssertEqual(again.supportingCount, 1)
    }

    /// A pair's mates are judged together from hits this does not hold, so a result with a pair stays Not judged.
    func testAResultWithAPairIsNotJudgedAgain() {
        let mate = read("pair/2", [hit(1, "Rotavirus A", 28875)], matches: true)
        let pair = read("pair/1", [hit(1, "Rotavirus A", 28875)], matches: true, mates: [mate])
        XCTAssertNil(saved([pair, threeReads[0]]).judgedAgain(with: species))
    }

    /// Only a lineage from NCBI Taxonomy judges. A context at the row's own tax ID gives no species-level verdict.
    func testAContextThatIsNotASpeciesLineageDoesNotJudgeAgain() {
        let rowOnly = BlastTaxonomyContext(cladeTaxIds: [28875], cladeNames: ["Rotavirus A"], basis: .rowTaxId)
        XCTAssertNil(saved(threeReads).judgedAgain(with: rowOnly))
    }

    /// Five kept hits that are all one tie with no record in the species may stand for a longer tie, so, as the full run's
    /// rule for a list that ends in its tie, the read counts neither way.
    func testAReadWhoseFiveKeptHitsAreOneTieOutsideTheSpeciesCountsNeitherWay() throws {
        let outside = (1...5).map { hit($0, "Rotavirus A-like virus", 77777) }
        let again = try XCTUnwrap(saved([threeReads[0], read("r-tie", outside, matches: false)]).judgedAgain(with: species))
        XCTAssertEqual(again.readResults[1].verdict, .ambiguous)
        XCTAssertEqual(again.contradictingCount, 0, "a kept list that is all one tie cannot say that no clade record ties")
        XCTAssertEqual(again.supportingCount, 1)
        XCTAssertEqual(again.verifiedCount, 1)
        XCTAssertEqual(again.ambiguousCount, 1)
    }
}
