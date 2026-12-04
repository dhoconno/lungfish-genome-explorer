// ProvenanceExporter+NextflowNames.swift - The refusal of a Nextflow export whose files share a name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Decision P6-1 (NEXTFLOW-EXPORT-SAME-NAME-OUTPUTS-COLLAPSE). Stub for the red tests.

import Foundation

extension ProvenanceExporter {
    /// The words that refuse a Nextflow export of `envelope`, or none when the export may go ahead.
    public func nextflowSharedNameRefusal(
        for envelope: ProvenanceEnvelope,
        sourceSidecarURL: URL?,
        sourceRootURL: URL? = nil
    ) -> [String] {
        []
    }
}
