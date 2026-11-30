// IVarCodonMerger.swift - Codon-aware grouping of iVar SNP rows. Adjacent SNPs in one codon are
// grouped, and all 2^n - 1 REF/ALT combinations are enumerated for the all-haplotypes list, which
// also lists a change alone in its codon. The primary list merges a group into one record only when
// the frequencies prove most reads carry every change (BIO-F5-READ-ORDER, Question 3, and BIO-c
// IVAR-CODON-MERGE-EDGES), which is stricter than nf-core/viralrecon's ivar_variants_to_vcf.py.
// Every other group keeps each member as its own record.

import Foundation

public enum IVarCodonMerger {
    public struct Output: Sendable, Equatable {
        public var consensus: [MergedVariant]
        public var allHaplotypes: [MergedVariant]
        public init(consensus: [MergedVariant], allHaplotypes: [MergedVariant]) {
            self.consensus = consensus
            self.allHaplotypes = allHaplotypes
        }
    }

    public struct MergedVariant: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case single
            case merged
        }
        public let positions: [Int]
        public let rows: [IVarTSVRow]
        public let kind: Kind
        public init(positions: [Int], rows: [IVarTSVRow], kind: Kind) {
            self.positions = positions
            self.rows = rows
            self.kind = kind
        }
    }

    /// Group adjacent SNPs sharing a codon, evaluate AF rules, emit consensus +
    /// all-haplotype outputs. Indels are passed through unchanged.
    public static func merge(
        rows: [IVarTSVRow],
        consensusAF: Double,
        mergeAFThreshold: Double
    ) -> Output {
        var consensus: [MergedVariant] = []
        var allHaplotypes: [MergedVariant] = []
        let groups = adjacentCodonGroups(rows: rows)
        for group in groups {
            if group.count == 1 {
                let single = MergedVariant(positions: [group[0].pos], rows: [group[0]], kind: .single)
                consensus.append(single)
                allHaplotypes.append(single)
                continue
            }
            if mergeRuleCheck(afs: group.map(\.altFreq), consensusAF: consensusAF) {
                consensus.append(MergedVariant(positions: group.map(\.pos), rows: group, kind: .merged))
            } else {
                // Each member stays a record of its own, with the frequency and depth that iVar measured for it.
                for row in group {
                    consensus.append(MergedVariant(positions: [row.pos], rows: [row], kind: .single))
                }
            }
            // All-haplotype: enumerate every non-all-REF subset.
            let positions = group.map(\.pos)
            let n = group.count
            for mask in 1..<(1 << n) {
                var subset: [IVarTSVRow] = []
                for i in 0..<n where (mask & (1 << i)) != 0 {
                    subset.append(group[i])
                }
                allHaplotypes.append(MergedVariant(positions: subset.map(\.pos), rows: subset, kind: subset.count > 1 ? .merged : .single))
                _ = positions   // retained for future codon-position annotation
            }
        }
        return Output(consensus: consensus, allHaplotypes: allHaplotypes)
    }

    /// Group rows whose positions are consecutive AND lie in one codon (`sameCodon`). Indels and rows with no codon info land in singleton groups.
    static func adjacentCodonGroups(rows: [IVarTSVRow]) -> [[IVarTSVRow]] {
        var groups: [[IVarTSVRow]] = []
        var current: [IVarTSVRow] = []
        for row in rows {
            guard row.kind == .snp, row.refCodon != nil || row.altCodon != nil else {
                if !current.isEmpty {
                    groups.append(current)
                    current = []
                }
                groups.append([row])
                continue
            }
            if let prev = current.last,
               row.pos == prev.pos + 1,
               sameCodon(prev, row) {
                current.append(row)
            } else {
                if !current.isEmpty {
                    groups.append(current)
                }
                current = [row]
            }
        }
        if !current.isEmpty {
            groups.append(current)
        }
        return groups
    }

    /// Whether two adjacent rows lie in one codon: the same POS_AA of the same feature when both rows carry them,
    /// otherwise the same REF_CODON, as viralrecon groups. A shared ALT_CODON alone never makes one codon, since two
    /// codons can change to the same triplet (PR8 469 AAC>AAA and 470 CAA>AAA, codons 148 and 149).
    static func sameCodon(_ a: IVarTSVRow, _ b: IVarTSVRow) -> Bool {
        if let aaA = a.posAA, let aaB = b.posAA, let featureA = a.gffFeature, let featureB = b.gffFeature {
            return aaA == aaB && featureA == featureB
        }
        guard let codon = a.refCodon else { return false }
        return codon == b.refCodon
    }

    /// True when a group of changes in one codon becomes one merged record. That holds only when every
    /// member is above `consensusAF` and sum(AF) - (n - 1) > 0.5, since at least that share of the reads
    /// carries every change, so most reads carry the codon's change. At the default of 0.75 every pair
    /// above it passes. Any other group is written as one record for each member.
    /// viralrecon's 0.4 to 0.6 rule and its distance rule are not used. They joined a 29.6% change and a
    /// 9.5% change on PR8 into one record at 9.5%, and the 29.6% allele had no row (F6).
    static func mergeRuleCheck(afs: [Double], consensusAF: Double) -> Bool {
        afs.allSatisfy { $0 > consensusAF } && afs.reduce(0, +) - Double(afs.count - 1) > 0.5
    }
}
