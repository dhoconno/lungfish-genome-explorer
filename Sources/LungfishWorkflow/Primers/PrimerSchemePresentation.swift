// PrimerSchemePresentation.swift - How the scheme pickers order, group, label and filter primer schemes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// The order and words of every primer scheme picker (F10 brief item 4). With the PrimalScheme catalogue built in, a
/// picker holds about a hundred schemes, so built-in schemes are grouped by organism, ordered within a group by upstream
/// status (validated, tested, draft, none stated, deprecated) and then by name, and each item shows its amplicon size
/// and status. A draft says "draft, not validated upstream".
public enum PrimerSchemePresentation {
    /// The group heading of a scheme that names no organism.
    public static let otherOrganism = "Other"

    /// The rank of an upstream status: validated, tested, draft, none stated, deprecated.
    public static func statusRank(_ status: String?) -> Int {
        switch status?.lowercased() {
        case "validated": return 0
        case "tested": return 1
        case "draft": return 2
        case "deprecated", "withdrawn": return 4
        default: return 3
        }
    }

    /// The words for an upstream status, nil when the registry states none.
    public static func statusLabel(_ status: String?) -> String? {
        switch status?.lowercased() {
        case "validated": return "validated"
        case "tested": return "tested"
        case "draft": return "draft, not validated upstream"
        case "deprecated": return "deprecated"
        case "withdrawn": return "withdrawn"
        default: return nil
        }
    }

    /// A picker item's title: the display name, the amplicon size and the status, as far as the manifest gives them.
    public static func title(of scheme: PrimerSchemeBundle) -> String {
        var parts = [scheme.manifest.displayName]
        if let size = scheme.manifest.ampliconSize, !scheme.manifest.displayName.contains("\(size) bp") {
            parts.append("\(size) bp")
        }
        if let status = statusLabel(scheme.manifest.catalogue?.status) { parts.append(status) }
        return parts.joined(separator: " · ")
    }

    /// The organism heading of a scheme.
    public static func organism(of scheme: PrimerSchemeBundle) -> String {
        let organism = scheme.manifest.organism?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return organism.isEmpty ? otherOrganism : organism
    }

    /// Schemes in picker order: by status rank, then by display name.
    public static func ordered(_ schemes: [PrimerSchemeBundle]) -> [PrimerSchemeBundle] {
        schemes.sorted {
            let left = statusRank($0.manifest.catalogue?.status), right = statusRank($1.manifest.catalogue?.status)
            if left != right { return left < right }
            return $0.manifest.displayName.localizedStandardCompare($1.manifest.displayName) == .orderedAscending
        }
    }

    /// Schemes grouped by organism, the groups in alphabetical order with "Other" last, each group in picker order.
    public static func organismGroups(_ schemes: [PrimerSchemeBundle]) -> [(organism: String, schemes: [PrimerSchemeBundle])] {
        let grouped = Dictionary(grouping: schemes, by: organism(of:))
        return grouped.keys
            .sorted { left, right in
                if (left == otherOrganism) != (right == otherOrganism) { return right == otherOrganism }
                return left.localizedStandardCompare(right) == .orderedAscending
            }
            .map { ($0, ordered(grouped[$0] ?? [])) }
    }

    /// True when every word of `filter` is in the scheme's display name, name, organism or catalogue id, ignoring case.
    public static func matches(_ scheme: PrimerSchemeBundle, filter: String) -> Bool {
        let words = filter.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = [scheme.manifest.displayName, scheme.manifest.name, scheme.manifest.organism ?? "",
                        scheme.manifest.catalogue?.id ?? ""].joined(separator: " ")
        return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}
