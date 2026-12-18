// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Plain words and checked numbers for one mapping summary. The view shows only
/// what this type says, so its rules can be tested without drawing anything.
///
/// Three things are counted differently and must never be merged in the words:
/// reads (what was sequenced), alignments (records in alignments.gaf, one or
/// more per read) and chromosome copies (one sample and copy number in the graph).
package struct PanReadEvidenceDisplay: Equatable, Sendable {
    package struct Line: Equatable, Sendable, Identifiable {
        package let id: String
        package let label: String
        package let count: Int
        /// The help text for the line, also read by VoiceOver.
        package let help: String
        /// "12.5% of mapped" when the four path-match lines account for every mapped alignment.
        package let share: String?
    }

    package struct Copy: Equatable, Sendable, Identifiable {
        package let id: String
        package let sample: String
        /// The copy number recorded in the graph, or nil when the graph records none.
        package let reportedPhase: Int?
        package let phase: Int
        package let exclusive: Int
        package let shared: Int

        package var name: String {
            sample + " · " + (reportedPhase.map { "copy \($0)" } ?? "copy not numbered")
        }

        /// One sentence for VoiceOver that keeps the two counts apart.
        package var spoken: String {
            "\(name). \(exclusive.formatted()) alignments match only this copy. "
                + "\(shared.formatted()) alignments also match other copies."
        }
    }

    package let records: Line
    package let secondary: Line
    package let mapped: Line
    package let unmapped: Line
    /// The four ways a mapped alignment can relate to the recorded paths.
    package let pathMatches: [Line]
    package let clipped: Line
    package let copies: [Copy]
    /// True when single + multiple + partial + unresolved equals mapped, so shares can be shown.
    package let partitionHolds: Bool

    package static let caution = "Matching one copy's path does not show that the sequence is unique to that copy, that the read was placed correctly, or which alleles the sample carries."
    package static let sharedCaution = "An alignment that matches several copies is counted in each of their rows. Do not add the values in “This and other copies”."

    package init(alignments: Int, secondary: Int, mapped: Int, unmapped: Int,
                 singleAssembly: Int, multipleAssemblies: Int, partial: Int, unresolved: Int, clipped: Int,
                 copies: [Copy], mappedOnly: Bool = false) {
        let parts = [singleAssembly, multipleAssemblies, partial, unresolved]
        let partitionHolds = mapped > 0 && parts.allSatisfy { $0 >= 0 } && parts.reduce(0, +) == mapped
        self.partitionHolds = partitionHolds
        func share(_ count: Int) -> String? {
            guard partitionHolds else { return nil }
            return (Double(count) / Double(mapped)).formatted(.percent.precision(.fractionLength(0...1))) + " of mapped"
        }
        records = Line(id: "records", label: mappedOnly ? "Records before filtering" : "Alignment records", count: alignments,
                       help: mappedOnly
                       ? "All mapper records. The GAF and evidence table retain mapped reads only. Unmapped reads count toward the total."
                       : "Every record in alignments.gaf. One read can have more than one record.", share: nil)
        self.secondary = Line(id: "secondary", label: "Secondary records left out", count: secondary,
                              help: "Extra placements of a read that already has a primary alignment. They are not counted below.",
                              share: nil)
        self.mapped = Line(id: "mapped", label: "Mapped", count: mapped,
                           help: "Primary alignments placed somewhere in the graph.", share: nil)
        self.unmapped = Line(id: "unmapped", label: "Unmapped", count: unmapped,
                             help: "Primary records with no placement in the graph.", share: nil)
        pathMatches = [
            Line(id: "single", label: "Match one copy's path", count: singleAssembly,
                 help: "The whole alignment follows the recorded path of exactly one chromosome copy, in either direction.",
                 share: share(singleAssembly)),
            Line(id: "multiple", label: "Match several copies' paths", count: multipleAssemblies,
                 help: "The whole alignment follows the recorded paths of two or more chromosome copies. The graph path alone cannot distinguish them.",
                 share: share(multipleAssemblies)),
            Line(id: "partial", label: "No complete matching path", count: partial,
                 help: "No single recorded path contains the whole alignment. It may cross between copies or use a route no copy records.",
                 share: share(partial)),
            Line(id: "unresolved", label: "Could not be checked", count: unresolved,
                 help: "LGE could not establish the full set of matching paths for these alignments.",
                 share: share(unresolved)),
        ]
        self.clipped = Line(id: "clipped", label: "Partial alignment or end insertion", count: clipped,
                            help: "Mapped alignments that cover a subrange of the read or report an insertion at either end. They are also counted above.",
                            share: nil)
        self.copies = copies
    }

    package init(_ summary: PanReadEvidence.Summary, mappedOnly: Bool = false) {
        self.init(alignments: summary.alignments, secondary: summary.secondary,
                  mapped: summary.mapped, unmapped: summary.unmapped,
                  singleAssembly: summary.singleAssembly, multipleAssemblies: summary.multipleAssemblies,
                  partial: summary.partial, unresolved: summary.unresolved, clipped: summary.clipped,
                  copies: summary.assemblies.map(Copy.init), mappedOnly: mappedOnly)
    }
}

extension PanReadEvidenceDisplay.Copy {
    package init(sample: String, phase: Int, reportedPhase: Int?, exclusive: Int, shared: Int) {
        id = sample + "\u{1F}" + String(phase)
        self.sample = sample
        self.phase = phase
        self.reportedPhase = reportedPhase
        self.exclusive = exclusive
        self.shared = shared
    }

    init(_ assembly: PanReadEvidence.Assembly) {
        self.init(sample: assembly.sample, phase: assembly.phase, reportedPhase: assembly.reportedPhase,
                  exclusive: assembly.exclusive, shared: assembly.shared)
    }

    /// Rows in sample order, then copy order, so position never suggests a ranking.
    package static func ordered(_ copies: [Self]) -> [Self] {
        copies.sorted {
            let order = $0.sample.localizedStandardCompare($1.sample)
            return order == .orderedSame ? $0.phase < $1.phase : order == .orderedAscending
        }
    }
}
