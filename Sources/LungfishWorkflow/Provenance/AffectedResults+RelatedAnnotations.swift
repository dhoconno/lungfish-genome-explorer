// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults {
    static let relatedAnnotationRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "ANNOTATION-RELATED-SELECTION", kinds: [.annotationRelatedSelection],
            firstBuild: 4192, lastBuild: 18697,
            sentence: "If you used Select Related Gene Features, a Selected Rows export may include unrelated annotations.",
            whatToDo: "If unsure, check each track and position on the original reference, "
                + "select the intended rows manually and export to a new file.",
            fixCommit: "5c816bad1"
        ),
    ]

    /// An export record does not identify the command that selected the rows.
    /// The CLI leaf also omits the scope, so the notice must remain conditional.
    public static func mayIncludeUnrelatedAnnotations(_ envelope: ProvenanceEnvelope) -> Bool {
        let legacy = envelope.workflowName == RecordName.legacyAnnotationTableExport
        let explicit = envelope.options.explicit
        let resolved = envelope.options.resolvedDefaults
        guard legacy || envelope.workflowName == RecordName.exportAnnotationTable,
              envelope.status == .completed,
              case .string("annotations")? = explicit["tab"],
              case .integer(let count)? = resolved["rowCount"], count >= 2,
              let range = builds(of: envelope) else { return false }

        if legacy || explicit["scope"] != nil {
            guard case .string("selected")? = explicit["scope"] else { return false }
        }
        // The first app writer recorded the command and row count, but no identities.
        if legacy && range.upperBound < 4963 && resolved["rowIdentities"] == nil { return true }
        guard case .array(let ids)? = resolved["rowIdentities"], ids.count == count else { return false }

        // Equal numbers on different tracks can be legitimate. Conversely, two rows
        // with different IDs can share a name. Neither pattern establishes an error.
        var seen = Set<String>()
        return ids.allSatisfy { value in
            guard case .string(let key) = value, let split = key.lastIndex(of: ":"),
                  split != key.startIndex, seen.insert(key).inserted else { return false }
            let suffix = key[key.index(after: split)...]
            if let number = Int64(suffix) { return suffix == String(number) }
            return legacy && UUID(uuidString: String(suffix)) != nil
        }
    }
}
