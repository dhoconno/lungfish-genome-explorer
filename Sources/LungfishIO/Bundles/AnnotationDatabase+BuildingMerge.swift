// AnnotationDatabase+BuildingMerge.swift - What a row merged from several GFF3 or GTF lines keeps
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AnnotationDatabase {
    /// The phase a CDS line's `lungfish_gff_phase` gives its first base once `lost` bases go from its 5' end,
    /// ((p - lost) mod 3), or nil for a line with no phase of 0, 1 or 2.
    static func cdsPhase(_ attributes: [String: String], losing lost: Int) -> Int? {
        guard let phase = attributes[GFF3ExportIdentifiers.phaseKey].flatMap({ Int($0) }), (0...2).contains(phase) else {
            return nil
        }
        return ((phase - lost) % 3 + 3) % 3
    }
}
