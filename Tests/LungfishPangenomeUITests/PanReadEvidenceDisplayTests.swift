// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import Testing

/// Synthetic counts only. These check the words and arithmetic the Read Mapping screen shows.
struct PanReadEvidenceDisplayTests {
    private typealias Copy = PanReadEvidenceDisplay.Copy

    private func display(mapped: Int = 10, single: Int = 4, multiple: Int = 3, partial: Int = 2, unresolved: Int = 1,
                         copies: [Copy] = []) -> PanReadEvidenceDisplay {
        PanReadEvidenceDisplay(alignments: 14, secondary: 2, mapped: mapped, unmapped: 2,
                               singleAssembly: single, multipleAssemblies: multiple, partial: partial,
                               unresolved: unresolved, clipped: 3, copies: copies)
    }

    @Test func mappedOnlyFilesPreserveUnmappedTotals() {
        let view = PanReadEvidenceDisplay(alignments: 100, secondary: 0, mapped: 9, unmapped: 91,
            singleAssembly: 4, multipleAssemblies: 5, partial: 0, unresolved: 0, clipped: 2,
            copies: [], mappedOnly: true)
        #expect(view.records.count == 100)
        #expect(view.records.help.contains("mapped reads only"))
        #expect(view.unmapped.count == 91)
        #expect(view.partitionHolds)
    }

    @Test func sharesAppearOnlyWhenThePathLinesAccountForEveryMappedAlignment() {
        let whole = display()
        #expect(whole.partitionHolds)
        #expect(whole.pathMatches.map(\.count) == [4, 3, 2, 1])
        #expect(whole.pathMatches.allSatisfy { $0.share?.hasSuffix("of mapped") == true })
        #expect(whole.records.share == nil && whole.clipped.share == nil)

        let gap = display(mapped: 11)
        #expect(!gap.partitionHolds)
        #expect(gap.pathMatches.allSatisfy { $0.share == nil })

        let none = display(mapped: 0, single: 0, multiple: 0, partial: 0, unresolved: 0)
        #expect(!none.partitionHolds)
        #expect(none.pathMatches.allSatisfy { $0.share == nil })
    }

    @Test func copiesWithoutARecordedNumberSaySoAndKeepBothCounts() {
        let copy = Copy(sample: "Atlas", phase: 0, reportedPhase: nil, exclusive: 5, shared: 12)
        #expect(copy.name == "Atlas · copy not numbered")
        #expect(copy.spoken == "Atlas · copy not numbered. 5 alignments match only this copy. 12 alignments also match other copies.")
        let numbered = Copy(sample: "Birch", phase: 2, reportedPhase: 2, exclusive: 0, shared: 0)
        #expect(numbered.name == "Birch · copy 2")
    }

    @Test func rowsFollowSampleThenCopyOrderNotCounts() {
        let rows = Copy.ordered([
            Copy(sample: "S10", phase: 1, reportedPhase: 1, exclusive: 99, shared: 0),
            Copy(sample: "S2", phase: 2, reportedPhase: 2, exclusive: 1, shared: 0),
            Copy(sample: "S2", phase: 1, reportedPhase: 1, exclusive: 0, shared: 0),
        ])
        #expect(rows.map(\.name) == ["S2 · copy 1", "S2 · copy 2", "S10 · copy 1"])
        #expect(Set(rows.map(\.id)).count == 3)
    }

    @Test func wordsKeepReadsAlignmentsAndCopiesApartAndAvoidVisits() {
        let shown = display()
        let lines = [shown.records, shown.secondary, shown.mapped, shown.unmapped, shown.clipped] + shown.pathMatches
        let text = (lines.flatMap { [$0.label, $0.help] } + [PanReadEvidenceDisplay.caution, PanReadEvidenceDisplay.sharedCaution])
            .joined(separator: " ").lowercased()
        #expect(!text.contains("visit"))
        #expect(!text.contains("genotype"))
        #expect(PanReadEvidenceDisplay.sharedCaution.contains("Do not add"))
        #expect(PanReadEvidenceDisplay.caution.contains("does not show"))
    }

    /// Guards the agreed contract field names. Fails if the IO type renames a key.
    @Test func summaryDecodesFromTheContractFieldsWithMissingCopyNumbers() throws {
        let json = #"""
        {"alignments":14,"secondary":2,"mapped":10,"unmapped":2,"singleAssembly":4,"multipleAssemblies":3,
         "partial":2,"unresolved":1,"clipped":3,
         "assemblies":[{"sample":"Atlas","phase":4294967295,"exclusive":4,"shared":3},
                       {"sample":"Birch","phase":1,"exclusive":0,"shared":3}]}
        """#
        let summary = try JSONDecoder().decode(PanReadEvidence.Summary.self, from: Data(json.utf8))
        let shown = PanReadEvidenceDisplay(summary)
        #expect(shown.partitionHolds)
        #expect(shown.copies.map(\.name) == ["Atlas · copy not numbered", "Birch · copy 1"])
    }
}
