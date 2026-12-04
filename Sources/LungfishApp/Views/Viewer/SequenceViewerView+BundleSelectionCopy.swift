// SequenceViewerView+BundleSelectionCopy.swift - Copy of a selection in a reference bundle view (BEEPS-COPY-SAYS-NO-SEQUENCE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishKit

extension SequenceViewerView {
    /// The most bases a Copy with nothing selected, or Copy Visible Region as FASTA, takes from the view. Past it the
    /// copy is refused in words, and the person selects the bases, zooms in, or selects all. An explicit selection,
    /// Select All included, is never capped (COPY-SELECTION-CAP-AND-WORDS, ruling R-17; COPY-VISIBLE-REGION-FASTA-UNCAPPED).
    static let copyFromViewCap = 1_000_000

    /// Edit > Copy. The menu item is the standard `copy:` action, which nothing in the viewer answered, so the item
    /// stayed greyed out here and only the Command-C key reached the copy.
    @objc func copy(_ sender: Any?) {
        copySelectionToClipboard()
    }

    /// Shows the refusal and returns true when a Copy with nothing selected would take more than `copyFromViewCap`
    /// bases, the whole of the view. It selects nothing and leaves the pasteboard alone, so a second Command-C meets
    /// the same words rather than a "selection" the person never made.
    func refusesCopyOfOversizedView(step: String) -> Bool {
        guard let frame = viewController?.referenceFrame else { return false }
        let lower = max(0, Int(frame.start))
        let span = max(lower + 1, Int(ceil(frame.end))) - lower
        guard span > Self.copyFromViewCap else { return false }
        ViewerRefusalSeam.present(
            ViewerRefusalReports.viewTooLargeToCopy(step: step, bases: span, cap: Self.copyFromViewCap), in: window
        )
        return true
    }

    /// Shows the refusal and returns true when Copy Visible Region as FASTA would take more than `copyFromViewCap`
    /// bases, the span of the view. It reads nothing and leaves the pasteboard alone, since the read, the format and
    /// the paste all run on the main actor (COPY-VISIBLE-REGION-FASTA-UNCAPPED, ruling UX-probes-2).
    func refusesFASTACopyOfOversizedView(bases: Int) -> Bool {
        guard bases > Self.copyFromViewCap else { return false }
        ViewerRefusalSeam.present(
            ViewerRefusalReports.visibleRegionTooLargeToCopy(
                step: "Copy the visible region as FASTA", bases: bases, cap: Self.copyFromViewCap
            ),
            in: window
        )
        return true
    }

    /// The bases of `range` on `chromosome` when the cached window holds all of them, or nil.
    nonisolated static func basesInCache(
        of range: Range<Int>, on chromosome: String, cached: String?, window: GenomicRegion?
    ) -> String? {
        guard let cached, let window, window.chromosome == chromosome,
              window.start <= range.lowerBound, range.upperBound <= window.end else { return nil }
        let bytes = cached.utf8
        let offset = range.lowerBound - window.start
        guard !range.isEmpty, offset + range.count <= bytes.count else { return nil }
        let lower = bytes.index(bytes.startIndex, offsetBy: offset)
        let upper = bytes.index(lower, offsetBy: range.count)
        return String(cached[lower..<upper])
    }

    /// Copies the selection of a view that holds no `sequence` because it fetches the bases it draws on demand. With
    /// nothing selected it takes the visible region, as a single sequence does, up to `copyFromViewCap` bases. It reads
    /// the cached window when that holds the selection and the bundle otherwise, off the main actor.
    func copyBundleSelectionToClipboard(step: String) {
        // Every copy bumps the generation, so a slower fetch of an older copy that lands later is dropped.
        fastaOperationFetchGeneration += 1
        let generation = fastaOperationFetchGeneration
        if selectionRange == nil {
            if refusesCopyOfOversizedView(step: step) { return }
            selectVisibleRegion()
        }
        let frame = viewController?.referenceFrame
        guard let selected = selectionRange,
              let chromosome = frame?.chromosome ?? cachedSequenceRegion?.chromosome else {
            presentBundleSelectionRefusal(step: step)
            return
        }
        let length = currentReferenceBundle?.chromosomeLength(named: chromosome).map { Int($0) }
            ?? frame?.sequenceLength ?? cachedSequenceRegion?.end ?? 0
        let lower = max(0, selected.lowerBound)
        let upper = min(length, selected.upperBound)
        guard lower < upper else {
            presentBundleSelectionRefusal(step: step)
            return
        }
        if let bases = Self.basesInCache(
            of: lower..<upper, on: chromosome, cached: cachedBundleSequence, window: cachedSequenceRegion
        ) {
            writeCopiedBases(bases)
            return
        }
        guard let bundle = currentReferenceBundle else {
            ViewerRefusalSeam.present(ViewerRefusalReports.selectionBasesNotRead(step: step), in: window)
            return
        }
        guard bundle.manifest.genome != nil else {
            ViewerRefusalSeam.present(ViewerRefusalReports.referenceHoldsNoGenome(step: step), in: window)
            return
        }
        let region = GenomicRegion(chromosome: chromosome, start: lower, end: upper)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let bases = try? await Self.fetchBundleRegionOffMain(bundle: bundle, region: region)
            guard generation == self.fastaOperationFetchGeneration else { return }
            guard let bases, !bases.isEmpty else {
                ViewerRefusalSeam.present(ViewerRefusalReports.selectionBasesNotRead(step: step), in: self.window)
                return
            }
            self.writeCopiedBases(bases)
        }
    }

    private func presentBundleSelectionRefusal(step: String) {
        ViewerRefusalSeam.present(ViewerRefusalReports.noSelectionToCopy(step: step), in: window)
    }

    private func writeCopiedBases(_ bases: String) {
        let pasteboard = copyPasteboard
        pasteboard.clearContents()
        pasteboard.setString(bases, forType: .string)
    }
}

extension ViewerRefusalReports {
    /// The selected bases could not be read from the open reference.
    static func selectionBasesNotRead(step: String) -> FailureReport {
        FailureReport(
            failedStep: step,
            whatHappened: "Lungfish could not read the selected bases from the reference, so nothing was copied. The reference's sequence file may be missing, or it may have changed since it was imported.",
            nextStep: "Check that the reference is still in the project. If its sequence file was changed, import the original FASTA again, then copy the selection again.",
            underlying: nil
        )
    }

    /// The open reference holds no genome sequence (a variant-only bundle), so there is nothing to read.
    static func referenceHoldsNoGenome(step: String) -> FailureReport {
        FailureReport(
            failedStep: step,
            whatHappened: "This reference holds no genome sequence, so there are no bases to copy.",
            nextStep: "Open a reference that holds a genome sequence, then copy again.",
            underlying: nil
        )
    }

    /// Nothing is selected and the view shows more bases than a Copy takes from it.
    static func viewTooLargeToCopy(step: String, bases: Int, cap: Int) -> FailureReport {
        FailureReport(
            failedStep: step,
            whatHappened: "Nothing is selected, and the view shows \(bases.formatted()) bases, more than the \(cap.formatted()) that Copy takes from the view. Nothing was copied.",
            nextStep: "Select the bases to copy, or zoom in and copy again. To copy the whole sequence, press Command-A, then Command-C.",
            underlying: nil
        )
    }

    /// Copy Visible Region as FASTA met a view of more bases than Copy takes from it. The route reads the view, not
    /// the selection, so the words do not say what is selected. Extract Visible Region reads the same span on the
    /// main actor, so the words do not send the person there.
    static func visibleRegionTooLargeToCopy(step: String, bases: Int, cap: Int) -> FailureReport {
        FailureReport(
            failedStep: step,
            whatHappened: "The view shows \(bases.formatted()) bases, more than the \(cap.formatted()) that Copy takes from the view. Nothing was copied.",
            nextStep: "Zoom in and copy again.",
            underlying: nil
        )
    }
}
