// ReferenceBundleAnnotationImportResult.swift - Result of attaching an annotation track to a reference bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import os.log

public struct ReferenceBundleAnnotationImportResult: Sendable, Equatable {
    public let bundleURL: URL
    public let track: AnnotationTrackInfo
    public let featureCount: Int
    /// The GFF3 lines skipped because each repeats an earlier line exactly (GFF3-IMPORT-SKIPPED-LINES-UNSAID).
    public let repeatedLinesSkipped: Int
    /// The import's warnings, such as a transcript that set aside exons on another sequence or strand
    /// (GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID).
    public let warnings: [String]
    /// What the attach did with a record at the bundle's root that it could not read (`ProvenanceWriter.readStandingRecord`).
    public let provenanceWarning: String?

    public init(
        bundleURL: URL, track: AnnotationTrackInfo, featureCount: Int, repeatedLinesSkipped: Int = 0, warnings: [String] = [],
        provenanceWarning: String? = nil
    ) {
        self.bundleURL = bundleURL
        self.track = track
        self.featureCount = featureCount
        self.repeatedLinesSkipped = repeatedLinesSkipped
        self.warnings = warnings
        self.provenanceWarning = provenanceWarning
    }
}
