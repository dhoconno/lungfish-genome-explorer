// BlastService+Verdicts.swift - How BlastService judges each read's BLAST hits
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension BlastService {

    // MARK: - Verdict Assignment

    /// Assigns a verification verdict to each read based on BLAST results.
    ///
    /// For each query, the top hit's identity, coverage, and E-value are
    /// compared against thresholds:
    /// - **Verified**: >= 90% identity AND >= 80% query coverage AND E-value <= threshold
    /// - **Ambiguous**: Hit found but thresholds not fully met
    /// - **Unverified**: No hits found within the taxon
    /// - **Error**: NCBI returned no usable entry for the read
    ///
    /// Also builds up to 5 ``BlastHitSummary`` entries per read, flags a
    /// supporting read whose tie at the best bit score also holds a record
    /// outside the clade, and attaches the original query sequence.
    ///
    /// - Parameters:
    ///   - searchResults: Parsed BLAST search results
    ///   - eValueThreshold: E-value threshold for significance
    ///   - sequenceMap: Mapping from read ID to original query sequence (default: empty)
    ///   - sequenceMates: Mapping from read ID to the mate (1 or 2) submitted
    ///     for a paired fragment.
    ///   - acceptedTaxIds: Tax IDs of the queried clade (the taxon and its
    ///     descendants). Hits that report a tax ID are judged against these.
    ///   - acceptedTaxonNames: Names in the queried clade.
    ///   - relatedTaxIds: Tax IDs in the queried taxon's genus outside the clade.
    ///   - relatedTaxonNames: Names in the queried taxon's genus outside the clade.
    ///   - hitListSize: The list size the request asked NCBI for, `nil` when the caller names none.
    /// - Returns: Array of per-read verification results
    nonisolated func assignVerdicts(
        searchResults: [BlastSearchResult],
        eValueThreshold: Double,
        sequenceMap: [String: String] = [:],
        queriedTaxonName: String = "",
        sequenceMates: [String: Int] = [:],
        acceptedTaxIds: Set<Int> = [],
        acceptedTaxonNames: [String] = [],
        relatedTaxIds: Set<Int> = [],
        relatedTaxonNames: [String] = [],
        hitListSize: Int? = nil
    ) -> [BlastReadResult] {
        let context = BlastTaxonomyContext(
            cladeTaxIds: acceptedTaxIds,
            cladeNames: acceptedTaxonNames,
            relatedTaxIds: relatedTaxIds,
            relatedNames: relatedTaxonNames
        )
        return searchResults.map { result in
            assignVerdict(
                for: result,
                eValueThreshold: eValueThreshold,
                sequenceMap: sequenceMap,
                queriedTaxonName: queriedTaxonName,
                sequenceMates: sequenceMates,
                context: context,
                hitListSize: hitListSize
            )
        }
    }

    /// One row per fragment, from every mate NCBI answered. One molecule counts once (BIO-BLAST-MATES Q2).
    /// `eValueThreshold` is the request's, so a mate that misses it is a weak alignment (BLAST-UNPLACED-NO-EVALUE-TEST).
    nonisolated static func fragmentRows(_ judged: [BlastReadResult], eValueThreshold: Double = .infinity) -> [BlastReadResult] {
        let weight: (BlastReadResult) -> Int = {
            $0.verdict == .verified ? ($0.matchesQueriedTaxon ? 4 : 3) : $0.verdict == .ambiguous ? 2 : $0.verdict == .unverified ? 1 : 0
        }
        var keys: [String] = [], groups: [String: [BlastReadResult]] = [:]
        for row in judged {
            let key = normalizeFragmentId(row.id).id
            if groups[key] == nil { keys.append(key) }
            groups[key, default: []].append(row)
        }
        return keys.map { key in
            let group = groups[key] ?? []
            guard group.count > 1 else { return group[0] }
            let ranked = group.enumerated().sorted {
                (weight($0.element), $0.element.bitScore ?? 0, $1.offset) > (weight($1.element), $1.element.bitScore ?? 0, $0.offset)
            }.map(\.element)
            // A mate that aligns well but cannot be placed, as one whose best match shares only the first word of the row's name,
            // is neither support nor contradiction. Beside a contradicting mate it disagrees as a supporting mate does, so the
            // pair reads Ambiguous (BLAST-MATE-FIRSTWORD-CONTRADICTS). A mate with a weak alignment says nothing, so the
            // contradicting mate decides. The 90 and 80 are `verifiedIdentityThreshold` and `verifiedCoverageThreshold`, and
            // a very short mate that passes both but misses the E-value is weak too.
            let unplaced: (BlastReadResult) -> Bool = {
                $0.verdict == .ambiguous && $0.tieSummary == nil && ($0.percentIdentity ?? 0) >= 90 && ($0.queryCoverage ?? 0) >= 80
                    && ($0.eValue ?? .infinity) <= eValueThreshold
            }
            let disagree = (group.contains { weight($0) == 4 } || group.contains(where: unplaced)) && group.contains { weight($0) == 3 }
            return ranked[0].fragmentRow(
                verdict: disagree ? .ambiguous : ranked[0].verdict, matchesQueriedTaxon: !disagree && ranked[0].matchesQueriedTaxon,
                hasLCADisagreement: disagree || group.contains(where: \.hasLCADisagreement), otherMates: Array(ranked.dropFirst())
            )
        }
    }

    /// Assigns a verdict for a single query result.
    ///
    /// Besides the alignment-quality thresholds, this decides whether the top
    /// hit lies inside the queried clade (by tax ID where available, see
    /// ``BlastTaxonMatching``) and whether its tie is shared (``BlastReadTie``).
    private nonisolated func assignVerdict(
        for result: BlastSearchResult,
        eValueThreshold: Double,
        sequenceMap: [String: String],
        queriedTaxonName: String,
        sequenceMates: [String: Int],
        context: BlastTaxonomyContext,
        hitListSize: Int?
    ) -> BlastReadResult {
        if let failure = result.failureMessage {
            return BlastReadResult(
                id: result.queryId,
                verdict: .error,
                querySequence: sequenceMap[result.queryId],
                submittedMate: sequenceMates[result.queryId],
                errorMessage: failure
            )
        }

        // NCBI's order among records tied at the best score is not evidence. The tax ID rule looks at the whole tie.
        let tie = BlastReadTie(hits: result.hits, hitListSize: hitListSize, queriedTaxonName: queriedTaxonName, context: context)
        let hits = tie?.displayOrder(of: result.hits) ?? result.hits

        // Find the best HSP across all hits
        guard let topHit = hits.first,
              let bestHSP = topHit.hsps.first else {
            // No hits at all
            return BlastReadResult(
                id: result.queryId,
                verdict: .unverified,
                querySequence: sequenceMap[result.queryId],
                submittedMate: sequenceMates[result.queryId]
            )
        }

        let pctIdentity = bestHSP.percentIdentity
        let coverage = bestHSP.queryCoverage(queryLength: result.queryLength)
        let eValue = bestHSP.evalue

        // Determine verdict based on alignment quality
        let verdict: BlastVerdict
        if eValue <= eValueThreshold
            && pctIdentity >= verifiedIdentityThreshold
            && coverage >= verifiedCoverageThreshold {
            verdict = .verified
        } else {
            verdict = .ambiguous
        }

        // Build up to 5 hit summaries sorted by best HSP e-value
        let topHits = buildHitSummaries(
            hits: hits,
            queryLength: result.queryLength,
            maxCount: 5
        )

        // Determine whether the top hit lies in the queried clade
        let hitOrganism = topHit.organism ?? topHit.title
        let relation = BlastTaxonMatching.relation(
            hitOrganism: hitOrganism,
            hitTaxId: topHit.taxId,
            queriedTaxonName: queriedTaxonName,
            context: context
        )
        // With no tax ID in play the name rule judges the first record. It agrees by name or by first word only.
        let nameAgreement = tie == nil ? Self.legacyNameAgreement(
            hitOrganism: hitOrganism, queriedTaxonName: queriedTaxonName, acceptedTaxonNames: context.cladeNames
        ) : nil
        let matchesQueriedTaxon = tie?.holdsClade ?? (nameAgreement == .name)
        // A list full of ties with no clade record cannot say that none ties, so the read counts neither way.
        let listEndedInTheTie = tie.map { $0.summary.runsPastList && !$0.holdsClade } ?? false
        // A best match that shares only the first word of the name cannot be placed either ("Rotavirus C" for
        // "Rotavirus A", or two "Human ..." viruses), so the read counts neither way (BLAST-ESVIRITU-FIRST-WORD).
        let sharesOnlyTheFirstWord = nameAgreement == .firstWordOnly
        // Shared: a supporting read whose tie also holds a record that is not in the clade. A record below the best
        // score is no conflict. The name rule keeps its first-word comparison of the first five.
        let hasLCADisagreement = tie.map { verdict == .verified && $0.holdsClade && $0.summary.outside > 0 }
            ?? BlastTaxonMatching.legacyGenusDisagreement(hits: topHits)

        return BlastReadResult(
            id: result.queryId,
            verdict: listEndedInTheTie || sharesOnlyTheFirstWord ? .ambiguous : verdict,
            topHitOrganism: hitOrganism,
            topHitAccession: topHit.accession,
            percentIdentity: pctIdentity,
            queryCoverage: coverage,
            eValue: eValue,
            alignmentLength: bestHSP.alignLength,
            bitScore: bestHSP.bitScore,
            topHits: topHits,
            querySequence: sequenceMap[result.queryId],
            hasLCADisagreement: hasLCADisagreement,
            matchesQueriedTaxon: matchesQueriedTaxon,
            submittedMate: sequenceMates[result.queryId],
            topHitRelation: relation,
            tieSummary: tie?.summary
        )
    }

    /// Whether a BLAST top hit supports the queried taxon.
    ///
    /// When the hit reports a tax ID and `acceptedTaxIds` is not empty, the
    /// tax ID rule decides (see ``BlastTaxonMatching/relation(hitOrganism:hitTaxId:queriedTaxonName:context:)``):
    /// the hit supports the taxon only when it lies in the clade. Otherwise
    /// the name rule decides: the organism matches the queried name (see
    /// ``organismMatchesTaxon(hitOrganism:queriedTaxonName:)``) or contains
    /// one of `acceptedTaxonNames`. The alternate names matter because NCBI
    /// renamed many virus species to binomials: Kraken 2 may report
    /// "Simplexvirus humanalpha1" while nt records name the same virus
    /// "Human alphaherpesvirus 1".
    ///
    /// A match on the first word alone is no support, since "Rotavirus C" is not "Rotavirus A"
    /// (BLAST-ESVIRITU-FIRST-WORD). The verdict rule counts such a read neither way.
    static nonisolated func hitMatchesQueriedTaxon(
        hitOrganism: String,
        hitTaxId: Int?,
        queriedTaxonName: String,
        acceptedTaxIds: Set<Int>,
        acceptedTaxonNames: [String],
        relatedTaxIds: Set<Int> = [],
        relatedTaxonNames: [String] = []
    ) -> Bool {
        let context = BlastTaxonomyContext(
            cladeTaxIds: acceptedTaxIds,
            cladeNames: acceptedTaxonNames,
            relatedTaxIds: relatedTaxIds,
            relatedNames: relatedTaxonNames
        )
        if let relation = BlastTaxonMatching.relation(
            hitOrganism: hitOrganism,
            hitTaxId: hitTaxId,
            queriedTaxonName: queriedTaxonName,
            context: context
        ) {
            return relation == .clade
        }
        return legacyNameMatchesQueriedTaxon(
            hitOrganism: hitOrganism,
            queriedTaxonName: queriedTaxonName,
            acceptedTaxonNames: acceptedTaxonNames
        )
    }

    /// How far a hit's organism name agrees with the queried taxon when no tax ID decides (BLAST-ESVIRITU-FIRST-WORD).
    private enum NameAgreement: Equatable {
        /// No tier of the name rule matched.
        case noMatch
        /// Only the first word of the two names is the same, as it is for "Rotavirus C" and "Rotavirus A", or for two
        /// "Human ..." viruses, or the hit names a broader group than the row, as "Rotavirus" does for "Rotavirus A"
        /// (BLAST-NOTAXID-CONTAINMENT). None of these can tell one species from another, so the read counts neither way.
        case firstWordOnly
        /// The hit's name holds the queried name or an accepted name whole.
        case name
    }

    /// The name rule, used only for hits without a tax ID.
    private static nonisolated func legacyNameAgreement(
        hitOrganism: String,
        queriedTaxonName: String,
        acceptedTaxonNames: [String]
    ) -> NameAgreement {
        if acceptedTaxonNames.contains(where: { BlastTaxonMatching.containsPhrase(hitOrganism, $0) }) {
            return .name
        }
        guard let tier = organismNameTier(hitOrganism: hitOrganism, queriedTaxonName: queriedTaxonName) else {
            return .noMatch
        }
        return tier == .containment ? .name : .firstWordOnly
    }

    /// Whether the name rule counts the hit as supporting. A match on the first word alone does not.
    private static nonisolated func legacyNameMatchesQueriedTaxon(
        hitOrganism: String,
        queriedTaxonName: String,
        acceptedTaxonNames: [String]
    ) -> Bool {
        legacyNameAgreement(
            hitOrganism: hitOrganism, queriedTaxonName: queriedTaxonName, acceptedTaxonNames: acceptedTaxonNames
        ) == .name
    }

    /// Builds an array of ``BlastHitSummary`` from up to `maxCount` hits.
    ///
    /// Each summary uses the best HSP (first) from its hit for statistics.
    ///
    /// - Parameters:
    ///   - hits: All hits for one query
    ///   - queryLength: Length of the query sequence
    ///   - maxCount: Maximum number of summaries to produce
    /// - Returns: Array of hit summaries sorted by E-value (ascending)
    private nonisolated func buildHitSummaries(
        hits: [BlastHit],
        queryLength: Int,
        maxCount: Int
    ) -> [BlastHitSummary] {
        let limitedHits = hits.prefix(maxCount)
        return limitedHits.enumerated().compactMap { rank, hit in
            guard let bestHSP = hit.hsps.first else { return nil }
            return BlastHitSummary(
                rank: rank + 1,
                accession: hit.accession,
                organism: hit.organism,
                taxId: hit.taxId,
                percentIdentity: bestHSP.percentIdentity,
                queryCoverage: bestHSP.queryCoverage(queryLength: queryLength),
                eValue: bestHSP.evalue,
                bitScore: bestHSP.bitScore,
                alignmentLength: bestHSP.alignLength
            )
        }
    }

    /// Determines whether a BLAST hit organism matches the queried taxon by name.
    ///
    /// This is the fallback for hits without a tax ID. It uses a two-tier
    /// matching strategy:
    /// 1. **Genus match** (for binomial names): the first word of the hit organism
    ///    matches the first word of the queried taxon (case-insensitive).
    ///    Example: "Escherichia coli K-12" matches queried "Escherichia coli".
    ///    Host-prefixed virus names defeat this rule ("Human alphaherpesvirus 1"
    ///    and "Human gammaherpesvirus 4" share "Human"), which is why hits with
    ///    tax IDs never reach it.
    /// 2. **Containment match** (for virus names that are not binomial): the hit
    ///    organism holds the queried taxon name as whole words, or the other way round (case-insensitive).
    ///    Example: "Oxbow virus isolate ABC" matches queried "Oxbow virus".
    ///
    /// A match on the first word alone is agreement in the first tier only. The verdict rule counts such a read
    /// neither way, and `organismNameTier` tells the two tiers apart (BLAST-ESVIRITU-FIRST-WORD).
    ///
    /// - Parameters:
    ///   - hitOrganism: The organism name from the BLAST hit.
    ///   - queriedTaxonName: The taxon name from the Kraken2 classification.
    /// - Returns: `true` if the organisms are considered a match.
    static nonisolated func organismMatchesTaxon(
        hitOrganism: String,
        queriedTaxonName: String
    ) -> Bool {
        organismNameTier(hitOrganism: hitOrganism, queriedTaxonName: queriedTaxonName) != nil
    }

    /// The tier of the name rule that matched a hit organism to the queried name.
    private enum OrganismNameTier: Equatable {
        /// The first word of the two names is the same.
        case firstWord
        /// The queried name holds the hit's name and not the other way round, so the hit names a broader group than the
        /// row does ("Rotavirus" for "Rotavirus A").
        case broader
        /// The hit's name holds the queried name, or the two are the same.
        case containment
    }

    /// Which tier of the name rule matches a hit organism to the queried taxon, or `nil` when none does. A pair that
    /// holds one name in the other counts as `.containment` or `.broader` even when the first words are the same too,
    /// since that is agreement on the name and not on its first word alone.
    private static nonisolated func organismNameTier(
        hitOrganism: String,
        queriedTaxonName: String
    ) -> OrganismNameTier? {
        guard !hitOrganism.isEmpty, !queriedTaxonName.isEmpty else { return nil }

        let hitLower = hitOrganism.lowercased()
        let queriedLower = queriedTaxonName.lowercased()

        // Strategy 2: Containment match (handles virus names like "Oxbow virus"), on whole words as an accepted name is, so
        // "Alphapapillomavirus 10" is not "Alphapapillomavirus 1" (BLAST-ESVIRITU-FIRST-WORD, BIO review of BLAST-FIRSTWORD).
        if BlastTaxonMatching.containsPhrase(hitOrganism, queriedTaxonName) {
            return .containment
        }
        if BlastTaxonMatching.containsPhrase(queriedTaxonName, hitOrganism) {
            return .broader
        }

        // Strategy 1: Genus-level match (first word of binomial name)
        let hitGenus = hitLower.split(separator: " ").first.map(String.init) ?? hitLower
        let queriedGenus = queriedLower.split(separator: " ").first.map(String.init) ?? queriedLower

        if hitGenus == queriedGenus && !hitGenus.isEmpty {
            return .firstWord
        }

        return nil
    }
}
