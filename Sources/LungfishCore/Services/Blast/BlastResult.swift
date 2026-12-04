// BlastResult.swift - BLAST result data models
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

// MARK: - Per-Read Verdict

/// Classification of a single read's BLAST verification outcome.
///
/// Each verdict is determined by comparing the top BLAST hit against
/// identity, coverage, and E-value thresholds. See ``BlastReadResult/verdict``
/// for the logic that assigns verdicts.
public enum BlastVerdict: String, Sendable, Codable, CaseIterable {

    /// The read's top hit has >= 90% identity AND >= 80% query coverage
    /// to the target taxon, with E-value <= the threshold.
    case verified

    /// A hit was found but does not meet the full verification thresholds.
    /// This may indicate partial matches, short alignments, or multiple
    /// organisms with nearly equal scores. A fragment row whose mates match
    /// different organisms, one in the queried clade and one outside it, also
    /// reads this: it counts as neither supporting nor contradicting.
    case ambiguous

    /// No significant hit was found within the target taxon at the
    /// configured E-value threshold. The read may be misclassified,
    /// novel, or from a divergent strain.
    case unverified

    /// BLAST returned no usable result for this read: NCBI's response had
    /// no entry for the query, or the entry could not be parsed. The rest of
    /// the batch is still judged. A job-level failure (submission rejected,
    /// RID failed or timed out, whole response unreadable) still fails the job.
    case error
}

// MARK: - Hit Summary

/// Lightweight summary of a single BLAST hit for display in the UI.
///
/// Each ``BlastHitSummary`` captures the key alignment statistics for one
/// database hit, ranked within a read's hit list. Up to 5 summaries are
/// stored per ``BlastReadResult`` for multi-hit inspection. They are also all that a saved result can be judged
/// again from (``BlastVerificationResult/judgedAgain(with:)``), so a tie below the fifth hit is not seen then.
public struct BlastHitSummary: Sendable, Codable, Identifiable {

    /// Unique identifier derived from the accession.
    public var id: String { accession }

    /// 1-based rank within the read's hits (1 = best hit).
    public let rank: Int

    /// GenBank accession of the hit sequence.
    public let accession: String

    /// Organism name from the hit description, if available.
    public let organism: String?

    /// NCBI taxonomy ID from the hit description, if available.
    public let taxId: Int?

    /// Percent identity of the best HSP for this hit (0-100).
    public let percentIdentity: Double

    /// Query coverage percentage (0-100).
    public let queryCoverage: Double

    /// E-value of the best HSP for this hit.
    public let eValue: Double

    /// Bit score of the best HSP for this hit.
    public let bitScore: Double

    /// Alignment length of the best HSP in base pairs.
    public let alignmentLength: Int

    /// Creates a BLAST hit summary.
    ///
    /// - Parameters:
    ///   - rank: 1-based rank within the read's hits
    ///   - accession: GenBank accession
    ///   - organism: Organism name
    ///   - taxId: NCBI taxonomy ID
    ///   - percentIdentity: Percent identity (0-100)
    ///   - queryCoverage: Query coverage (0-100)
    ///   - eValue: E-value
    ///   - bitScore: Bit score
    ///   - alignmentLength: Alignment length in bp
    public init(
        rank: Int,
        accession: String,
        organism: String?,
        taxId: Int?,
        percentIdentity: Double,
        queryCoverage: Double,
        eValue: Double,
        bitScore: Double,
        alignmentLength: Int
    ) {
        self.rank = rank
        self.accession = accession
        self.organism = organism
        self.taxId = taxId
        self.percentIdentity = percentIdentity
        self.queryCoverage = queryCoverage
        self.eValue = eValue
        self.bitScore = bitScore
        self.alignmentLength = alignmentLength
    }
}

// MARK: - Per-Read Result

/// Result of a BLAST verification for a single read.
///
/// Each read submitted to BLAST produces one ``BlastReadResult`` containing
/// the verdict, the top hit's metadata, and alignment statistics.
///
/// ## Verdict Assignment
///
/// The verdict is computed from alignment statistics:
///
/// | Verdict | Criteria |
/// |---------|----------|
/// | `.verified` | >= 90% identity AND >= 80% query coverage AND E-value <= threshold |
/// | `.ambiguous` | Hit found but thresholds not fully met |
/// | `.unverified` | No significant hit within the target taxon |
/// | `.error` | BLAST failed for this read |
public struct BlastReadResult: Sendable, Codable, Identifiable {

    /// The read identifier (matches the FASTA header submitted to BLAST).
    public let id: String

    /// The verification verdict for this read.
    public let verdict: BlastVerdict

    /// Organism name of the top BLAST hit, if any.
    public let topHitOrganism: String?

    /// GenBank accession of the top BLAST hit, if any.
    public let topHitAccession: String?

    /// Percent identity of the best alignment (0-100).
    public let percentIdentity: Double?

    /// Fraction of the query sequence covered by the alignment (0-100).
    public let queryCoverage: Double?

    /// E-value of the best alignment.
    public let eValue: Double?

    /// Length of the best alignment in base pairs.
    public let alignmentLength: Int?

    /// Bit score of the best alignment.
    public let bitScore: Double?

    /// Up to 5 top hits sorted by E-value, for multi-hit inspection.
    public let topHits: [BlastHitSummary]

    /// The original query sequence submitted to BLAST (for FASTA copy).
    public let querySequence: String?

    /// Whether the read's hits conflict (LCA disagreement).
    ///
    /// With tax IDs, a supporting read whose tie at the best bit score also holds a record that is not in the
    /// clade: a relative, a record outside, or a record with no tax ID. A record below the best score is no
    /// conflict. On the name rule, the first five hits start with more than one first word.
    public let hasLCADisagreement: Bool

    /// Whether the top BLAST hit, or a record tied with it at the best bit score,
    /// is inside the queried (classifier-assigned) clade, under any of its deflines.
    ///
    /// Judged by tax ID when the hit and the request carry them (see
    /// ``BlastTaxonMatching``). Only hits without a tax ID fall back to the
    /// name rule: the first word of the organism names match, or one name
    /// contains the other. `false` when there is no hit at all.
    public let matchesQueriedTaxon: Bool

    /// For a paired fragment, which mate (1 or 2) was submitted to BLAST.
    /// `nil` for single-end reads or results saved before this was recorded.
    public let submittedMate: Int?

    /// How the top hit relates to the queried taxon when both carry tax IDs.
    /// `nil` when the name rule decided, or for results saved before this
    /// was recorded.
    public let topHitRelation: BlastHitRelation?

    /// Why the read has an `.error` verdict. `nil` for other verdicts.
    public let errorMessage: String?

    /// On a fragment row, the rows of the fragment's other mates, each with its own
    /// hits, verdict and sequence. This row's other fields are the deciding mate's,
    /// except the verdict, the taxon match and the conflict flag, which the mates
    /// decide together. `nil` for a single read, and then the JSON has no such key.
    public let otherMates: [BlastReadResult]?

    /// What this read's tie at NCBI's best bit score held, on a request with clade tax IDs. `nil` on the name
    /// rule and on a result saved before this was recorded, and then the JSON has no such key.
    public let tieSummary: BlastTieSummary?

    /// Creates a new per-read BLAST result.
    ///
    /// - Parameters:
    ///   - id: Read identifier
    ///   - verdict: Verification verdict
    ///   - topHitOrganism: Organism name of best hit
    ///   - topHitAccession: Accession of best hit
    ///   - percentIdentity: Percent identity (0-100)
    ///   - queryCoverage: Query coverage percentage (0-100)
    ///   - eValue: E-value of best hit
    ///   - alignmentLength: Alignment length in bp
    ///   - bitScore: Bit score of best hit
    ///   - topHits: Up to 5 top hits sorted by E-value
    ///   - querySequence: The original query sequence
    ///   - hasLCADisagreement: Whether top hits disagree at genus level
    ///   - matchesQueriedTaxon: Whether top hit matches the queried taxon
    public init(
        id: String,
        verdict: BlastVerdict,
        topHitOrganism: String? = nil,
        topHitAccession: String? = nil,
        percentIdentity: Double? = nil,
        queryCoverage: Double? = nil,
        eValue: Double? = nil,
        alignmentLength: Int? = nil,
        bitScore: Double? = nil,
        topHits: [BlastHitSummary] = [],
        querySequence: String? = nil,
        hasLCADisagreement: Bool = false,
        matchesQueriedTaxon: Bool = false,
        submittedMate: Int? = nil,
        topHitRelation: BlastHitRelation? = nil,
        errorMessage: String? = nil,
        otherMates: [BlastReadResult]? = nil,
        tieSummary: BlastTieSummary? = nil
    ) {
        self.id = id
        self.verdict = verdict
        self.topHitOrganism = topHitOrganism
        self.topHitAccession = topHitAccession
        self.percentIdentity = percentIdentity
        self.queryCoverage = queryCoverage
        self.eValue = eValue
        self.alignmentLength = alignmentLength
        self.bitScore = bitScore
        self.topHits = topHits
        self.querySequence = querySequence
        self.hasLCADisagreement = hasLCADisagreement
        self.matchesQueriedTaxon = matchesQueriedTaxon
        self.submittedMate = submittedMate
        self.topHitRelation = topHitRelation
        self.errorMessage = errorMessage
        self.otherMates = otherMates
        self.tieSummary = tieSummary
    }

    /// A copy of this row that stands for its whole fragment, with the four
    /// fields the fragment's mates decide together (BIO-BLAST-MATES Q2).
    func fragmentRow(
        verdict: BlastVerdict,
        matchesQueriedTaxon: Bool,
        hasLCADisagreement: Bool,
        otherMates: [BlastReadResult]
    ) -> BlastReadResult {
        BlastReadResult(
            id: id,
            verdict: verdict,
            topHitOrganism: topHitOrganism,
            topHitAccession: topHitAccession,
            percentIdentity: percentIdentity,
            queryCoverage: queryCoverage,
            eValue: eValue,
            alignmentLength: alignmentLength,
            bitScore: bitScore,
            topHits: topHits,
            querySequence: querySequence,
            hasLCADisagreement: hasLCADisagreement,
            matchesQueriedTaxon: matchesQueriedTaxon,
            submittedMate: submittedMate,
            topHitRelation: topHitRelation,
            errorMessage: errorMessage,
            otherMates: otherMates,
            tieSummary: tieSummary
        )
    }
}

// MARK: - Verification Summary

/// Summary of BLAST verification across all submitted reads.
///
/// This aggregates individual ``BlastReadResult`` entries into an overall
/// confidence assessment. The confidence level is based on whether the
/// BLAST hits match the Kraken2-classified taxon, not just whether reads
/// have high-identity alignments.
///
/// ## Confidence Levels
///
/// | Level | Criteria |
/// |-------|----------|
/// | `.supported` | >= 80% of significant hits match the queried taxon |
/// | `.notSpecific` | As `.supported`, when every supporting read also ties with records outside the taxon |
/// | `.mixed` | 40-79% of significant hits match |
/// | `.unsupported` | < 40% match, or most hits are to different organisms |
/// | `.inconclusive` | No significant hits found at all |
public struct BlastVerificationResult: Sendable, Codable {

    /// The taxon name that was verified (e.g., "Oxbow virus").
    public let taxonName: String

    /// The NCBI taxonomy ID of the target taxon.
    public let taxId: Int

    /// The count of ``readResults``: the fragments judged. Two mates of one read
    /// pair are one row, so a request that judges a claim can send more sequences
    /// than this. ``judgedSequenceCount`` counts those.
    public let totalReads: Int

    /// Number of reads with `.verified` verdict.
    public let verifiedCount: Int

    /// Number of reads with `.ambiguous` verdict.
    public let ambiguousCount: Int

    /// Number of reads with `.unverified` verdict.
    public let unverifiedCount: Int

    /// Number of reads with `.error` verdict.
    public let errorCount: Int

    /// One row per fragment judged, in submission order. A fragment row holds its
    /// other mates in ``BlastReadResult/otherMates``.
    public let readResults: [BlastReadResult]

    /// The sequences behind the rows: each row and its other mates.
    public var judgedSequenceCount: Int {
        readResults.reduce(0) { $0 + 1 + ($1.otherMates?.count ?? 0) }
    }

    /// When the BLAST job was submitted to NCBI.
    public let submittedAt: Date

    /// When the BLAST job completed, or `nil` if still running.
    public let completedAt: Date?

    /// The NCBI Request ID for this BLAST job.
    ///
    /// Users can check results manually at:
    /// `https://blast.ncbi.nlm.nih.gov/Blast.cgi?CMD=Get&RID=<rid>`
    public let rid: String

    /// The BLAST program used (e.g., "blastn").
    public let blastProgram: String

    /// The BLAST database searched (e.g., "nt").
    public let database: String

    /// How many sequences the database held on this run, from the reply's `stat.db_num`. `nil` on an older record.
    public let databaseSequenceCount: Int?

    /// The database NCBI says it searched, from the reply's `report.search_target.db`. `nil` on an older record and when the
    /// reply named none. NCBI answers a search for `nt` with `core_nt`, so it can differ from ``database``, which is the one
    /// the search asked for.
    public let reportedDatabase: String?

    /// The BLAST program version NCBI reports, from the reply's `report.version`, as in `BLASTN 2.17.0+`. `nil` on an older
    /// record and when the reply named none.
    public let blastVersion: String?

    /// What a person reads when NCBI searched another database than the one this search asked for, or `nil` when the reply
    /// named none or the same one (BIO-BLAST-DATABASES item 7). The results pane, the `blast verify` table and the export
    /// read this one sentence.
    public var reportedDatabaseWords: String? {
        guard let reported = reportedDatabase?.trimmingCharacters(in: .whitespacesAndNewlines), !reported.isEmpty,
              reported.caseInsensitiveCompare(database) != .orderedSame else { return nil }
        return "NCBI searched \(reported), not the \(database) this search asked for."
    }

    /// What the verdicts were judged at. Nil on a record from before the field, which shows no line
    /// (BLAST-ESVIRITU-FIRST-WORD).
    public var judgedAt: BlastTaxonomyContext.Basis?

    /// The fraction of reads that were verified (0.0-1.0).
    ///
    /// Returns 0 if no reads were submitted. Note: This measures alignment
    /// quality only, not whether hits match the queried taxon. Use
    /// ``confidence`` for the taxon-aware assessment.
    public var verificationRate: Double {
        totalReads > 0 ? Double(verifiedCount) / Double(totalReads) : 0
    }

    /// Number of reads where the top hits disagree at genus level (LCA disagreement).
    ///
    /// A high count indicates taxonomic ambiguity in the BLAST results,
    /// suggesting the reads may match multiple genera equally well.
    public var lcaDisagreementCount: Int {
        readResults.filter(\.hasLCADisagreement).count
    }

    /// Number of reads whose top BLAST hit matches the queried taxon
    /// (same genus or name containment).
    ///
    /// A "supporting" read has a significant hit AND that hit's organism
    /// matches the Kraken2-classified taxon.
    public var supportingCount: Int {
        readResults.filter { $0.verdict == .verified && $0.matchesQueriedTaxon }.count
    }

    /// Number of reads whose top BLAST hit is a significant match to a
    /// DIFFERENT organism than the queried taxon.
    ///
    /// These reads actively contradict the Kraken2 classification --
    /// the sequences are real but belong to something else.
    public var contradictingCount: Int {
        readResults.filter { $0.verdict == .verified && !$0.matchesQueriedTaxon }.count
    }

    /// Number of reads with no significant BLAST hit, or with ambiguous/error results.
    ///
    /// These reads neither support nor contradict the classification.
    public var inconclusiveCount: Int {
        totalReads - supportingCount - contradictingCount
    }

    /// The fraction of reads with significant hits that support the queried taxon (0.0-1.0).
    ///
    /// Only reads with significant hits (verified verdict) are counted in
    /// the denominator. Returns 0 if no reads had significant hits.
    public var supportRate: Double {
        let significantHits = supportingCount + contradictingCount
        guard significantHits > 0 else { return 0 }
        return Double(supportingCount) / Double(significantHits)
    }

    /// Overall confidence that the Kraken2 classification is correct,
    /// based on whether BLAST hits match the queried taxon.
    ///
    /// ## Confidence Levels
    ///
    /// | Level | Criteria |
    /// |-------|----------|
    /// | `.supported` | >= 80% of significant hits match the queried taxon |
/// | `.notSpecific` | As `.supported`, when every supporting read also ties with records outside the taxon |
    /// | `.mixed` | 40-79% of significant hits match |
    /// | `.unsupported` | < 40% match, or most hits are to different organisms |
    /// | `.inconclusive` | No significant hits found at all |
    /// | `.notJudged` | Significant hits, but no NCBI Taxonomy lineage gave the row's species (`judgedAt` `.rowTaxId` or `.names`) |
    ///
    /// The raw values are what `blast verify --format json` and the provenance print. No saved record holds a
    /// `Confidence`, since it is read from the saved marks and `judgedAt` each time.
    public enum Confidence: String, Sendable, Codable {
        /// >= 80% of reads with significant hits match the queried taxon
        case supported
        /// As supported, but every supporting read also ties with records outside the taxon
        case notSpecific
        /// 40-79% of reads with significant hits match
        case mixed
        /// < 40% of reads match, or most hits are to different organisms
        case unsupported
        /// No significant hits found at all
        case inconclusive
        /// Significant hits, but no species lookup, so a record of another species whose name holds the row's name
        /// cannot be told apart and no verdict is given (UX-BLAST-NOTAX)
        case notJudged
    }

    /// The computed confidence level based on taxon-match rate among
    /// reads with significant BLAST hits.
    ///
    /// This measures whether BLAST results SUPPORT the Kraken2 classification,
    /// not just whether reads have high-identity hits. A read with 100% identity
    /// to a different organism contradicts the classification. A verdict is given only when ``judgedAt`` is `.species`
    /// (an NCBI Taxonomy lineage) or nil (a record from before the field). With `.rowTaxId` or `.names` the result reads
    /// `.notJudged`, and nothing saved changes (UX-BLAST-NOTAX).
    public var confidence: Confidence {
        let significantHits = supportingCount + contradictingCount
        guard significantHits > 0 else {
            return .inconclusive
        }
        if judgedAt == .rowTaxId || judgedAt == .names {
            return .notJudged
        }
        let rate = supportRate
        if rate >= 0.8 {
            return everySupportingRowIsShared ? .notSpecific : .supported
        } else if rate >= 0.4 {
            return .mixed
        } else {
            return .unsupported
        }
    }

    /// Whether every supporting row, counting its mates, also ties with a record outside the clade. A fragment is
    /// specific when any supporting mate has no such record. A saved record has no tie summary, so it is never shared.
    private var everySupportingRowIsShared: Bool {
        let isSupporting: (BlastReadResult) -> Bool = { $0.verdict == .verified && $0.matchesQueriedTaxon }
        return readResults.filter(isSupporting).allSatisfy { row in
            ([row] + (row.otherMates ?? [])).filter(isSupporting).allSatisfy { ($0.tieSummary?.outside ?? 0) > 0 }
        }
    }

    /// Creates a new BLAST verification result summary.
    ///
    /// - Parameters:
    ///   - taxonName: Name of the target taxon
    ///   - taxId: NCBI taxonomy ID
    ///   - totalReads: Number of reads submitted
    ///   - verifiedCount: Reads with verified verdict
    ///   - ambiguousCount: Reads with ambiguous verdict
    ///   - unverifiedCount: Reads with unverified verdict
    ///   - errorCount: Reads with error verdict
    ///   - readResults: Individual read results
    ///   - submittedAt: When the job was submitted
    ///   - completedAt: When the job completed
    ///   - rid: NCBI Request ID
    ///   - blastProgram: Program used (e.g., "blastn")
    ///   - database: Database searched (e.g., "nt")
    public init(
        taxonName: String,
        taxId: Int,
        totalReads: Int,
        verifiedCount: Int,
        ambiguousCount: Int,
        unverifiedCount: Int,
        errorCount: Int,
        readResults: [BlastReadResult],
        submittedAt: Date,
        completedAt: Date?,
        rid: String,
        blastProgram: String,
        database: String,
        databaseSequenceCount: Int? = nil,
        reportedDatabase: String? = nil,
        blastVersion: String? = nil
    ) {
        self.taxonName = taxonName
        self.taxId = taxId
        self.totalReads = totalReads
        self.verifiedCount = verifiedCount
        self.ambiguousCount = ambiguousCount
        self.unverifiedCount = unverifiedCount
        self.errorCount = errorCount
        self.readResults = readResults
        self.submittedAt = submittedAt
        self.completedAt = completedAt
        self.rid = rid
        self.blastProgram = blastProgram
        self.database = database
        self.databaseSequenceCount = databaseSequenceCount
        self.reportedDatabase = reportedDatabase
        self.blastVersion = blastVersion
    }

    /// Creates a verification result from an array of read results.
    ///
    /// Automatically computes verified/ambiguous/unverified/error counts
    /// from the read results array.
    ///
    /// - Parameters:
    ///   - taxonName: Name of the target taxon
    ///   - taxId: NCBI taxonomy ID
    ///   - readResults: Individual read results
    ///   - submittedAt: When the job was submitted
    ///   - completedAt: When the job completed
    ///   - rid: NCBI Request ID
    ///   - blastProgram: Program used
    ///   - database: Database searched
    public init(
        taxonName: String,
        taxId: Int,
        readResults: [BlastReadResult],
        submittedAt: Date,
        completedAt: Date?,
        rid: String,
        blastProgram: String,
        database: String,
        databaseSequenceCount: Int? = nil,
        reportedDatabase: String? = nil,
        blastVersion: String? = nil
    ) {
        self.taxonName = taxonName
        self.taxId = taxId
        self.totalReads = readResults.count
        self.verifiedCount = readResults.filter { $0.verdict == .verified }.count
        self.ambiguousCount = readResults.filter { $0.verdict == .ambiguous }.count
        self.unverifiedCount = readResults.filter { $0.verdict == .unverified }.count
        self.errorCount = readResults.filter { $0.verdict == .error }.count
        self.readResults = readResults
        self.submittedAt = submittedAt
        self.completedAt = completedAt
        self.rid = rid
        self.blastProgram = blastProgram
        self.database = database
        self.databaseSequenceCount = databaseSequenceCount
        self.reportedDatabase = reportedDatabase
        self.blastVersion = blastVersion
    }
}

// MARK: - Judging Saved Hits Again

extension BlastVerificationResult {
    /// This result judged again against `context` from the top hits each read kept, for a result saved with no NCBI
    /// Taxonomy that reads Not judged (BLAST-JUDGE-SAVED-HITS). Only the marks that set a read against the clade are made
    /// again, and every other field stays as saved, except that a verified read whose 5 kept hits are one tie with no
    /// clade record turns Ambiguous, as a full run's list that ends in its tie does. A tie below the fifth hit and a
    /// record's later deflines are not kept, so they are not seen. Nil unless `context` is a species lineage, and nil for a
    /// result with a read pair, whose mates are judged together from hits that were not kept.
    public func judgedAgain(with context: BlastTaxonomyContext) -> BlastVerificationResult? {
        guard context.basis == .species, !readResults.contains(where: { $0.otherMates != nil }) else { return nil }
        let rows = readResults.map { row -> BlastReadResult in
            let hits = row.topHits.map {
                BlastHit(accession: $0.accession, title: $0.organism ?? "", organism: $0.organism, taxId: $0.taxId, hsps: [
                    BlastHSP(bitScore: $0.bitScore, evalue: $0.eValue, identity: 0, alignLength: $0.alignmentLength, queryFrom: 1, queryTo: 1),
                ])
            }
            guard row.verdict != .error,
                  let tie = BlastReadTie(hits: hits, hitListSize: nil, queriedTaxonName: taxonName, context: context) else { return row }
            // A record keeps 5 hits a read (BlastService+Verdicts.swift:151). Five kept hits that are all one tie with no clade
            // record may stand for a longer tie, so the read counts neither way, as the full run's rule for a list that ends in
            // its tie does (BlastService+Verdicts.swift:167-168).
            let verdict: BlastVerdict = hits.count >= 5 && tie.summary.tied == hits.count && !tie.holdsClade ? .ambiguous : row.verdict
            return BlastReadResult(
                id: row.id, verdict: verdict, topHitOrganism: row.topHitOrganism, topHitAccession: row.topHitAccession,
                percentIdentity: row.percentIdentity, queryCoverage: row.queryCoverage, eValue: row.eValue,
                alignmentLength: row.alignmentLength, bitScore: row.bitScore, topHits: row.topHits, querySequence: row.querySequence,
                hasLCADisagreement: verdict == .verified && tie.holdsClade && tie.summary.outside > 0,
                matchesQueriedTaxon: tie.holdsClade, submittedMate: row.submittedMate,
                topHitRelation: BlastTaxonMatching.relation(
                    hitOrganism: row.topHitOrganism ?? hits[0].title, hitTaxId: hits[0].taxId, queriedTaxonName: taxonName, context: context
                ),
                errorMessage: row.errorMessage, tieSummary: tie.summary
            )
        }
        let demoted = zip(readResults, rows).filter { $0.verdict == .verified && $1.verdict == .ambiguous }.count
        return BlastVerificationResult(
            taxonName: taxonName, taxId: taxId, totalReads: totalReads, verifiedCount: verifiedCount - demoted,
            ambiguousCount: ambiguousCount + demoted, unverifiedCount: unverifiedCount, errorCount: errorCount, readResults: rows,
            submittedAt: submittedAt, completedAt: completedAt, rid: rid, blastProgram: blastProgram, database: database,
            databaseSequenceCount: databaseSequenceCount, reportedDatabase: reportedDatabase, blastVersion: blastVersion
        ).judged(at: context.basis)
    }
}

// MARK: - Raw BLAST Hit Models

/// A single BLAST search result for one query sequence.
///
/// This model mirrors the JSON2 `BlastOutput2[].report.results.search`
/// structure from the NCBI BLAST API.
public struct BlastSearchResult: Sendable, Codable {

    /// The query sequence identifier (read ID).
    public let queryId: String

    /// The query sequence length.
    public let queryLength: Int

    /// All hits returned for this query, ordered by bit score.
    public let hits: [BlastHit]

    /// Set when NCBI returned an entry for this query that could not be
    /// parsed. The read then gets an `.error` verdict.
    public let failureMessage: String?

    /// How many sequences the database held, from this entry's `stat.db_num`, when NCBI gave it.
    public let databaseSequenceCount: Int?

    /// The database NCBI says it searched, from this entry's `report.search_target.db`, when it gave one.
    public let reportedDatabase: String?

    /// The BLAST program version, from this entry's `report.version`, when NCBI gave it.
    public let blastVersion: String?

    /// Creates a BLAST search result.
    public init(
        queryId: String, queryLength: Int, hits: [BlastHit], failureMessage: String? = nil, databaseSequenceCount: Int? = nil,
        reportedDatabase: String? = nil, blastVersion: String? = nil
    ) {
        self.queryId = queryId
        self.queryLength = queryLength
        self.hits = hits
        self.failureMessage = failureMessage
        self.databaseSequenceCount = databaseSequenceCount
        self.reportedDatabase = reportedDatabase
        self.blastVersion = blastVersion
    }
}

/// A single BLAST database hit.
///
/// Each hit represents a database sequence that matched the query,
/// and may contain multiple high-scoring segment pairs (HSPs).
public struct BlastHit: Sendable, Codable {

    /// The GenBank accession of the hit sequence.
    public let accession: String

    /// The full title/description of the hit sequence.
    public let title: String

    /// The organism name extracted from the hit description, if available.
    public let organism: String?

    /// The NCBI taxonomy ID from the hit description, if available.
    public let taxId: Int?

    /// The tax IDs of this record's later deflines. NCBI folds records with one sequence into one hit, so a hit
    /// can be filed under more than one organism.
    public let otherTaxIds: [Int]

    /// High-scoring segment pairs for this hit.
    public let hsps: [BlastHSP]

    /// Creates a BLAST hit.
    ///
    /// - Parameters:
    ///   - accession: GenBank accession
    ///   - title: Full title/description
    ///   - organism: Organism name
    ///   - taxId: NCBI taxonomy ID (default: nil)
    ///   - hsps: High-scoring segment pairs
    public init(
        accession: String, title: String, organism: String?, taxId: Int? = nil, otherTaxIds: [Int] = [], hsps: [BlastHSP]
    ) {
        self.accession = accession
        self.title = title
        self.organism = organism
        self.taxId = taxId
        self.otherTaxIds = otherTaxIds
        self.hsps = hsps
    }
}

/// A high-scoring segment pair from a BLAST alignment.
///
/// An HSP represents a single aligned region between the query
/// and a database sequence.
public struct BlastHSP: Sendable, Codable {

    /// The bit score of this alignment.
    public let bitScore: Double

    /// The E-value (expected number of chance alignments).
    public let evalue: Double

    /// Number of identical positions in the alignment.
    public let identity: Int

    /// Length of the alignment in base pairs.
    public let alignLength: Int

    /// Start position on the query (1-based).
    public let queryFrom: Int

    /// End position on the query (1-based).
    public let queryTo: Int

    /// Percent identity computed as `identity / alignLength * 100`.
    public var percentIdentity: Double {
        alignLength > 0 ? Double(identity) / Double(alignLength) * 100.0 : 0
    }

    /// Query coverage as a fraction of the query length.
    ///
    /// Must be computed with the query length from the parent ``BlastSearchResult``.
    ///
    /// - Parameter queryLength: Total length of the query sequence.
    /// - Returns: Coverage percentage (0-100).
    public func queryCoverage(queryLength: Int) -> Double {
        guard queryLength > 0 else { return 0 }
        let aligned = abs(queryTo - queryFrom) + 1
        return Double(aligned) / Double(queryLength) * 100.0
    }

    /// Creates a BLAST HSP.
    public init(
        bitScore: Double,
        evalue: Double,
        identity: Int,
        alignLength: Int,
        queryFrom: Int,
        queryTo: Int
    ) {
        self.bitScore = bitScore
        self.evalue = evalue
        self.identity = identity
        self.alignLength = alignLength
        self.queryFrom = queryFrom
        self.queryTo = queryTo
    }
}
