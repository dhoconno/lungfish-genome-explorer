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

    public init(bundleURL: URL, track: AnnotationTrackInfo, featureCount: Int, repeatedLinesSkipped: Int = 0) {
        self.bundleURL = bundleURL
        self.track = track
        self.featureCount = featureCount
        self.repeatedLinesSkipped = repeatedLinesSkipped
    }
}
