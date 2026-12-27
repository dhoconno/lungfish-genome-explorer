// AffectedResults+Kraken2Selection.swift - Extract Reads after a selection hidden by a filter
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults {
    static let chartExtractionID = "KRAKEN2-FILTERED-CHART-EXTRACTION"
    static let savedResultsExtractionID = "KRAKEN2-FILTERED-RESULTS-EXTRACTION"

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
    ]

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

    /// A numbered Preview 2026.12.8 candidate can predate either correction. Do not give its bare version a
    /// published build range. Reject a contradictory number rather than matching its version's whole span.
    static func kraken2ExtractionBuilds(of envelope: ProvenanceEnvelope) -> ClosedRange<Int>? {
        if let root = envelope.runtimeIdentity.appVersion, let named = parts(of: root),
           let number = build(fromAppVersion: root) {
            if named.version == "2026.12.8", (18698...18709).contains(number) { return number...number }
            guard builds(ofVersion: named.version)?.contains(number) == true else { return nil }
        }
        return builds(of: envelope)
    }
}
