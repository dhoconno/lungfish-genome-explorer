// SequenceViewerView+DepthStrip.swift - Live alignment depth presentation
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow

extension SequenceViewerView {
    enum DepthFailure: Equatable, Sendable {
        case missingTool, timeout, unavailable

        init(_ error: Error) {
            switch error as? AlignmentFetchError {
            case .samtoolsNotFound: self = .missingTool
            case .timeout: self = .timeout
            default: self = .unavailable
            }
        }

        var message: String {
            switch self {
            case .missingTool: "Coverage unavailable. Check samtools in Plugin Manager."
            case .timeout: "Coverage request timed out. Zoom in or reopen the alignment."
            case .unavailable: "Coverage unavailable. Check the alignment and its index, then reopen it."
            }
        }
    }

    enum DepthStripState: Equatable {
        case measured, empty, loading, incomplete, filtered, failed(DepthFailure)

        var message: String? {
            switch self {
            case .measured: nil
            case .empty: "No coverage in this region with the current filters."
            case .loading: "Loading coverage…"
            case .incomplete: "Partial coverage. Some alignments could not be loaded."
            case .filtered: "Coverage is unavailable while read-group filtering is active."
            case .failed(let failure): failure.message
            }
        }
    }

    func resetDepthCache() {
        detachedDepthFetchTask?.cancel()
        detachedDepthFetchTask = nil
        depthFetchGate.invalidate()
        failedDepthRegion = nil
        cachedDepthPoints = []
        cachedDepthRegion = nil
        cachedDepthIsPartial = false
        cachedCoverageStats = nil
        isFetchingDepth = false
        depthFetchStartTime = nil
        depthFetchConsecutiveFailures = 0
        depthFetchFailure = nil
        detachedDepthFetchMessage = nil
    }

    /// Charge retries to the viewport, not the expanded window, which can cover
    /// the same contig at several different zoom levels.
    @discardableResult
    func abandonDepthFetch(
        _ token: AsyncRequestToken<ViewerAlignmentFetchIdentity>,
        failure: DepthFailure = .unavailable,
        viewport: GenomicRegion? = nil
    ) -> Bool {
        guard depthFetchGate.isCurrent(token) else { return false }
        let id = token.identity
        let region = viewport ?? GenomicRegion(chromosome: id.chromosome, start: id.start, end: id.end)
        isFetchingDepth = false
        depthFetchStartTime = nil
        depthFetchFailure = failure
        depthFetchConsecutiveFailures = failedDepthRegion == region ? depthFetchConsecutiveFailures + 1 : 1
        failedDepthRegion = region
        return true
    }

    func needsDepthFetch(for region: GenomicRegion) -> Bool {
        !alignmentUnavailable && cachedDepthRegion?.contains(region) != true && !isFetchingDepth
            && (failedDepthRegion != region || depthFetchConsecutiveFailures < maxDepthFetchRetries)
    }

    func measuredDepth(chromosome: String, position: Int) -> Int? {
        guard !alignmentUnavailable, !cachedDepthIsPartial, let cachedDepthRegion,
              cachedDepthRegion.chromosome == chromosome,
              cachedDepthRegion.contains(position: position) else { return nil }
        return ReadTrackRenderer.depthAt(position: position, in: cachedDepthPoints)
    }

    func depthStripState(for region: GenomicRegion) -> DepthStripState {
        if alignmentUnavailable { return .failed(.unavailable) }
        if detachedAlignmentSource != nil && !selectedReadGroupsSetting.isEmpty { return .filtered }
        // Panning back into the cache may happen before the next request finishes.
        if cachedDepthRegion?.contains(region) == true {
            if cachedDepthIsPartial { return .incomplete }
            return hasDepth(in: region) ? .measured : .empty
        }
        if !isFetchingDepth, failedDepthRegion == region, let depthFetchFailure { return .failed(depthFetchFailure) }
        return .loading
    }

    /// Sparse depth points are sorted. Ignore points from the offscreen fetch padding.
    private func hasDepth(in region: GenomicRegion) -> Bool {
        var low = 0
        var high = cachedDepthPoints.count
        while low < high {
            let mid = low + (high - low) / 2
            if cachedDepthPoints[mid].position < region.start { low = mid + 1 }
            else { high = mid }
        }
        for point in cachedDepthPoints[low...] {
            if point.position >= region.end { break }
            if point.depth > 0 { return true }
        }
        return false
    }

    var depthAccessibilityHelp: String? {
        guard showReads, hasAlignmentTracks,
              let frame = viewController?.referenceFrame else { return nil }
        let region = Self.visibleRegion(of: frame)
        let state = depthStripState(for: region)
        if case .failed = state, let detachedDepthFetchMessage { return detachedDepthFetchMessage }
        let reads = ReadViewportPolicy.allowsIndividualReads(scale: frame.scale) ? readStatus(for: region) : nil
        let parts = [state.message, reads].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    func drawDepthStrip(region: GenomicRegion, frame: ReferenceFrame, context: CGContext, rect: CGRect) {
        let state = depthStripState(for: region)
        // The shared renderer always prints whole-window statistics, even with no data.
        // On a pan, clip the plot to its measured span and replace its legend until ready.
        if !alignmentUnavailable, let overlap = cachedDepthRegion?.intersection(region),
           state != .empty, state != .filtered, !cachedDepthPoints.isEmpty {
            context.saveGState()
            if state != .measured {
                let left = frame.screenPosition(for: Double(overlap.start))
                let right = frame.screenPosition(for: Double(overlap.end))
                context.clip(to: CGRect(x: left, y: rect.minY + 18, width: right - left, height: rect.height - 18))
            }
            ReadTrackRenderer.drawCoverage(
                depthPoints: cachedDepthPoints,
                regionStart: overlap.start,
                regionEnd: overlap.end,
                frame: frame.figureFrame,
                context: context, figureTheme: figureTheme,
                rect: rect,
                scaleMode: coverageScaleModeSetting,
                trailingBandWidth: frame.trailingInset
            )
            context.restoreGState()
        }
        guard let message = state.message else { return }
        if state == .loading && isFetchingDepth {
            // Register the badge so its animation invalidates only this small area.
            drawTrackLoadingBadge(context: context, message: message, yOffset: rect.minY)
            return
        }
        let label = CGRect(x: rect.minX + 4, y: rect.minY + 2, width: rect.width - frame.trailingInset - 8, height: 16)
        ViewerFigureTrackText.drawTruncatingTail(
            message, font: ViewerFigureTrackText.font(.system, size: 11),
            color: figureTheme.color(.secondaryLabel).cgColor, in: label, context: context
        )
    }
}
