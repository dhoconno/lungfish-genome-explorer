// TaxTriageResultViewController+BAMNotice.swift - The words that say a sample's BAM is a file that a fit of its name gave it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import LungfishWorkflow

extension TaxTriageResultViewController {
    /// The words that say the BAM behind `sample`'s alignment is a file that a fit of its name gave the sample and can be
    /// another sample's, or nil when it is the sample's own file. The view, the Inspector and BLAST Verify read one layer,
    /// ``ClassifierReadResolver/taxTriageRecordedBAMNotice(sampleId:resultPath:bam:)``, so Extract Reads says the same
    /// words (BIO-WALK-T2-VIEW).
    func bamNotice(forSample sample: String?) -> String? {
        guard let sample, let bam = bamFilesBySample[sample], let resultURL = batchGroupURL else { return nil }
        return ClassifierReadResolver.taxTriageRecordedBAMNotice(sampleId: sample, resultPath: resultURL, bam: bam)
    }

    /// The action bar's line for a sample with a ``bamNotice(forSample:)``. The one-line bar cut the notice, 200 characters
    /// or more, to its first words, so it shows this label, which leads with the hazard (T2-ACTION-BAR-NOTICE-CUT).
    static let bamNoticeBarLabel = "These reads may be another sample's. See BAM note in the Inspector."

    /// Puts ``bamNoticeBarLabel`` in the action bar's info line and ``bamNotice(forSample:)`` in its tooltip, as the
    /// Inspector's `BAM note:` row holds it. A selection of a sample with no notice takes back the ones an earlier
    /// selection put there.
    func showBAMNotice(forSample sample: String?) {
        let label = actionBar.infoLabel
        if let notice = bamNotice(forSample: sample) {
            actionBar.updateInfoText(Self.bamNoticeBarLabel)
            label.toolTip = notice
        } else if label.toolTip != nil {
            label.toolTip = nil
            if label.stringValue == Self.bamNoticeBarLabel { actionBar.updateInfoText("") }
        }
    }
}
