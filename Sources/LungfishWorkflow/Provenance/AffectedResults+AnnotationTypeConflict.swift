// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension AffectedResults.RecordName {
    static let legacyAnnotationTableExport = "lungfish app annotation table export"
}

extension AffectedResults {
    // c2920e464 was the first release with this export. Its query records the visible type buttons,
    // not whether they included every available type. The CLI leaf also omits the scope.
    static let annotationTypeConflictRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "ANNOTATION-TYPE-INTERSECTION", kinds: [.annotationTableExportTypeConflict],
            firstBuild: 4963, lastBuild: 18697,
            sentence: "If the type buttons and your search had no annotation type in common, this table may include extra rows.",
            whatToDo: "Choose All, enter the intended type filter, check the rows and export again "
                + "instead of replaying the saved selection.",
            fixCommit: "13cf02202"
        ),
    ]

    /// The drawer could show extra rows and export those rows under either scope. A replay
    /// reads the saved row identities. It does not reapply the query to the reference.
    public static func exportedWithConflictingAnnotationTypes(_ envelope: ProvenanceEnvelope) -> Bool {
        let root = envelope.workflowName
        let options = envelope.options
        let resolved = options.resolvedDefaults
        guard root == RecordName.exportAnnotationTable || root == RecordName.legacyAnnotationTableExport,
              envelope.status == .completed, case .string("annotations")? = options.explicit["tab"],
              case .integer(let count)? = resolved["rowCount"], count > 0,
              case .array(let ids)? = resolved["rowIdentities"], ids.count == count,
              case .array(let query)? = resolved["query"], let builds = builds(of: envelope) else { return false }
        if root == RecordName.legacyAnnotationTableExport {
            guard case .string(let scope)? = options.explicit["scope"],
                  AnnotationTableExportScope(rawValue: scope) != nil else { return false }
        }
        var fields: [String: String] = [:]
        for entry in query {
            guard case .string(let line) = entry, let split = line.firstIndex(of: "=") else { return false }
            let key = String(line[..<split])
            guard fields[key] == nil else { return false }
            fields[key] = String(line[line.index(after: split)...])
        }
        guard let text = fields["text"], let buttons = fields["types"], !buttons.isEmpty else { return false }
        let visible = Set(buttons.components(separatedBy: ","))
        guard !visible.contains("") else { return false }

        // 17377 is the last published build with the old bar. A bare version may span
        // the transition up to 2f92ac554 (18054), when spaced rules were fixed too.
        func conflicts(legacy: Bool) -> Bool {
            let types = recordedAnnotationTypes(text, legacy: legacy)
            return !types.isEmpty && visible.isDisjoint(with: types)
        }
        guard (builds.lowerBound < 18054 && conflicts(legacy: true))
            || (builds.upperBound > 17377 && conflicts(legacy: false)) else { return false }
        return ids.allSatisfy { value in
            // A track ID may contain a colon. Only the older app writer could fall back to a UUID.
            guard case .string(let identity) = value, let split = identity.lastIndex(of: ":") else { return false }
            let row = identity[identity.index(after: split)...]
            return Int64(row) != nil || (root == RecordName.legacyAnnotationTableExport && UUID(uuidString: String(row)) != nil)
        }
    }

    /// Mirror the drawer's last nonempty type rule. The old no-semicolon bar read
    /// only type: and took the entire value as a single type.
    private static func recordedAnnotationTypes(_ text: String, legacy: Bool) -> Set<String> {
        let grouped = text.contains(";")
        let clauses: [String]
        if grouped {
            clauses = text.components(separatedBy: ";")
        } else if legacy {
            clauses = text.split(whereSeparator: \.isWhitespace).map(String.init)
        } else {
            clauses = VariantSmartFilter.tokens(of: text, keys: annotationBarKeys.union(["feature_id"]), includeBarKeys: false)
        }
        var types: Set<String> = []
        for clause in clauses {
            let raw: String
            if legacy && !grouped {
                if clause.lowercased().hasPrefix("type:") { types = [String(clause.dropFirst(5))] }
                continue
            } else if legacy {
                guard let rule = barClause(clause), rule.key?.lowercased() == "type" else { continue }
                raw = rule.value
            } else {
                guard let split = clause.firstIndex(where: { $0 == "=" || $0 == ":" }),
                      clause[..<split].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "type" else { continue }
                // Beside a semicolon, type: is a rule only when no operator split the clause.
                if grouped && clause[split] == ":" && barClause(clause)?.key != nil { continue }
                raw = String(clause[clause.index(after: split)...])
            }
            let values = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !values.isEmpty { types = Set(values) }
        }
        return types
    }
}
