// RNASeqCellMapViewController+Source.swift - The seed and threads in the Source words of a computed map (X9-5, SC-VIEW-SOURCE-SEED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A compute run keeps its `seed` and `threads` in the manifest's `origin.settings` (`docs/formats/rnaseq-cell-map.md`), so
// the view shows them without reading the record. UX U-A4 words the Source row "Computed by <tool> <version>, seed <s>,
// threads <t>", and the Labels row the same way. A setting the record lacks reads Not recorded.

import LungfishIO

extension RNASeqCellMapViewController {
    /// ", seed 0, threads 1" after the tool and version of a computed origin, and nothing for any other origin.
    static func settingsWords(_ origin: RNASeqResultManifest.Origin?) -> String {
        guard let origin, origin.kind == .computed else { return "" }
        let notRecorded = RNASeqResultBundle.notRecordedText
        return ", seed \(origin.settings?["seed"] ?? notRecorded), threads \(origin.settings?["threads"] ?? notRecorded)"
    }
}
