// AffectedResults+Kraken2Selection.swift - Extract Reads with an unintended selection
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults {
    static let chartExtractionID = "KRAKEN2-FILTERED-CHART-EXTRACTION"
    static let savedResultsExtractionID = "KRAKEN2-FILTERED-RESULTS-EXTRACTION"

    private static let cellExtractionID = "KRAKEN2-CELL-ACTION-EXTRACTION"
    private static let cellExtractionFix = "c65fb660a"

    private static let checkSelection = "Check the recorded sample and taxon before using these reads and, if unsure, "
        + "clear the filters, select the intended row, extract again and repeat analyses that used these reads."

    // The chart could leave an old selection active from 96283ff584. A saved BLAST search could do so from
    // e895efe679. The record names the selection actually used, never the filter or the user's intended row.
    static let kraken2SelectionRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: chartExtractionID, kinds: [.kraken2AppReadExtraction], firstBuild: 1055, lastBuild: 18697,
            sentence: "If you selected a taxon in the chart while a filter hid its row in the Kraken2 table, "
                + "Extract Reads could use the previous taxon or sample.",
            whatToDo: checkSelection, fixCommit: "9ef79fe34"
        ),
        AffectedResultRow(
            backlogID: savedResultsExtractionID, kinds: [.kraken2AppReadExtraction], firstBuild: 16794, lastBuild: 18697,
            sentence: "If you selected a taxon in the chart or opened saved BLAST results while a filter hid the row "
                + "in the Kraken2 table, Extract Reads could use the previous taxon or sample.",
            whatToDo: checkSelection, fixCommit: "3c9d9927e"
        ),
        // 7518a3aa08 added the cell action. An existing table selection could override the focused row.
        AffectedResultRow(
            backlogID: cellExtractionID, kinds: [.kraken2AppReadExtraction], firstBuild: 5934, lastBuild: 18697,
            sentence: "Even without filters, the Extract Reads accessibility action on a Kraken 2 table cell "
                + "could use other selected rows instead of or alongside that row.",
            whatToDo: "Check the recorded taxon and sample and, if unsure, clear filters and selection, "
                + "select only the intended rows, extract again to a new file or bundle and repeat analyses that used these reads.",
            fixCommit: cellExtractionFix
        ),
    ]

    /// Combine only matched routes for display. Keep the original registry rows and their separate fix bounds.
    static func kraken2SelectionWarnings(_ matched: [AffectedResultRow]) -> [AffectedResultRow] {
        let saved = matched.contains { $0.backlogID == savedResultsExtractionID }
        // Saved Results always overlaps the chart. The cell action began later than the chart and ended later.
        let shown = saved ? matched.filter { $0.backlogID != chartExtractionID } : matched
        let primaryID = saved ? savedResultsExtractionID : chartExtractionID
        guard let cell = shown.first(where: { $0.backlogID == cellExtractionID }),
              shown.contains(where: { $0.backlogID == primaryID }) else { return shown }

        let source = saved ? "the chart or saved BLAST results" : "the chart"
        return shown.compactMap { row in
            if row.backlogID == cellExtractionID { return nil }
            guard row.backlogID == primaryID else { return row }
            return AffectedResultRow(
                backlogID: row.backlogID, kinds: row.kinds, firstBuild: row.firstBuild, lastBuild: row.lastBuild,
                sentence: "Kraken 2 could use the previous selection if a filter hid your choice from \(source) "
                    + "or if you used a cell’s Extract Reads accessibility action with other rows selected, even without filters.",
                whatToDo: cell.whatToDo, fixCommit: row.fixCommit
            )
        }
    }

    /// TaxonomyReadExtractionAction records selections even when there is one sample and its selector has no
    /// sample ID. The CLI shares the bundle writer and its app tool kind, but records a strategy, not selectionsJSON.
    static func isKraken2AppExtraction(_ envelope: ProvenanceEnvelope) -> Bool {
        guard envelope.status == .completed else { return false }
        let options = envelope.options.explicit
        switch envelope.workflowName {
        case RecordName.classifierReadExtraction:
            struct Selection: Decodable { let taxIds: [Int] }
            guard envelope.toolName == ClassifierTool.kraken2.displayName,
                  options["tool"] == nil, options["strategy"] == nil,
                  case .string(let json)? = options["selectionsJSON"],
                  let selections = try? JSONDecoder().decode([Selection].self, from: Data(json.utf8)) else { return false }
            return selections.contains { !$0.taxIds.isEmpty }
        case RecordName.appClassifierReadExtraction:
            guard options["tool"] == .string(ClassifierTool.kraken2.rawValue),
                  case .array(let selections)? = options["selections"] else { return false }
            return selections.contains { selection in
                guard case .dictionary(let fields) = selection,
                      case .array(let ids)? = fields["taxIds"] else { return false }
                return ids.contains { id in
                    if case .integer = id { return true }
                    return false
                }
            }
        default:
            return false
        }
    }

    /// A numbered Preview 2026.12.8 candidate can predate a correction. Do not give its bare version a
    /// published build range. Reject a contradictory number rather than matching its version's whole span.
    static func kraken2ExtractionBuilds(of envelope: ProvenanceEnvelope) -> ClosedRange<Int>? {
        if let root = envelope.runtimeIdentity.appVersion, let named = parts(of: root),
           let number = build(fromAppVersion: root) {
            if named.version == "2026.12.8", let fixed = fixCommitBuilds[cellExtractionFix],
               number >= 18698, number < fixed { return number...number }
            guard builds(ofVersion: named.version)?.contains(number) == true else { return nil }
        }
        return builds(of: envelope)
    }
}
