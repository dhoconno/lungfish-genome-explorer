// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow
import os.log

extension SequenceViewerView {
    /// A density bin belongs to one visible interval, pixel width and set of filters.
    /// Detail rows are unfiltered and can cover a larger interval for panning.
    struct AnnotationViewport: Equatable, Sendable {
        let region: GenomicRegion
        let request: AnnotationDensityRequest
    }

    enum AnnotationLoad {
        case idle
        case fetching(AnnotationViewport, DispatchWorkItem)
        case density(AnnotationViewport, [AnnotationDensityTrack])
        case failed(AnnotationViewport, String)

        var isFetching: Bool {
            if case .fetching = self { return true }
            return false
        }

        func matches(_ viewport: AnnotationViewport) -> Bool {
            switch self {
            case .fetching(let key, _), .density(let key, _), .failed(let key, _): key == viewport
            case .idle: false
            }
        }

        func density(for viewport: AnnotationViewport) -> [AnnotationDensityTrack]? {
            guard case .density(let key, let tracks) = self, key == viewport else { return nil }
            return tracks
        }

        mutating func cancel() {
            if case .fetching(_, let work) = self { work.cancel() }
            self = .idle
        }
    }

    func annotationViewport(frame: ReferenceFrame, region: GenomicRegion) -> AnnotationViewport {
        let request = AnnotationDensityRequest(
            binCount: Int(frame.dataPixelWidth), sequenceLength: frame.sequenceLength,
            types: visibleAnnotationTypes, localKeys: localAnnotationRenderFilterKeys,
            hiddenTrackIDs: annotationTrackDisplayState.hiddenTrackIDs, filterText: annotationFilterText
        )
        return AnnotationViewport(region: region, request: request)
    }

    func ensureAnnotations(bundle: ReferenceBundle, viewport: AnnotationViewport) {
        guard !annotationLoad.matches(viewport),
              cachedAnnotationRegion?.contains(viewport.region) != true else { return }
        // Cancel superseded queued queries while a long scan is running. A scan already
        // in progress may finish, but cannot overwrite a newer generation.
        annotationLoad.cancel()
        if cachedAnnotationRegion != nil || !cachedBundleAnnotations.isEmpty {
            cachedAnnotationRegion = nil
            cachedBundleAnnotations = []
            hoveredAnnotation = nil
            invalidateAnnotationTile()
            consequenceInputsDidChange()
        }
        fetchAnnotationsAsync(bundle: bundle, region: viewport.region, request: viewport.request)
    }

    func fetchAnnotationsAsync(bundle: ReferenceBundle, region: GenomicRegion, request: AnnotationDensityRequest) {
        annotationFetchGeneration += 1
        let generation = annotationFetchGeneration
        let viewport = AnnotationViewport(region: region, request: request)
        let limit = bundle.chromosomeLength(named: region.chromosome).map { Int($0) } ?? region.end
        let pad = max(50_000, min(Int.max / 2, region.length) * 2)
        let expandedRegion = GenomicRegion(
            chromosome: region.chromosome, start: max(0, region.start - pad),
            end: region.end + min(pad, max(0, limit - region.end))
        )
        let trackIds = bundle.annotationTrackIds
        let colorOverrides = viewController?.currentBundleViewState?.annotationColorOverrides ?? [:]
        let work = DispatchWorkItem { @Sendable [weak self] in
            let result = Result { () throws -> (GenomicRegion, [SequenceAnnotation], [AnnotationDensityTrack]?) in
                let display = try bundle.annotationDisplay(
                    trackIDs: trackIds, region: region, expandedRegion: expandedRegion, request: request
                )
                var annotations = display.annotations
                if !colorOverrides.isEmpty {
                    for i in annotations.indices {
                        if let color = colorOverrides[annotations[i].colorOverrideKey] {
                            annotations[i].color = color
                        }
                    }
                }
                return (display.region, annotations, display.density)
            }
            Self.enqueueMainRunLoop { [weak self] in
                guard let viewer = self, viewer.annotationFetchGeneration == generation,
                      viewer.currentReferenceBundle === bundle,
                      viewer.currentReferenceBundle?.url.standardizedFileURL == bundle.url.standardizedFileURL else { return }
                viewer.annotationLoad = .idle
                defer { viewer.setNeedsDisplay(viewer.bounds) }
                // The frame may already have moved, before AppKit requests the next draw.
                if let frame = viewer.viewController?.referenceFrame,
                   viewer.annotationViewport(frame: frame, region: Self.visibleRegion(of: frame)) != viewport { return }
                switch result {
                case .success(let (coverage, annotations, density)):
                    if let density {
                        // Never advertise a histogram as complete feature or CDS coverage.
                        viewer.annotationLoad = .density(viewport, density)
                    } else {
                        viewer.cachedBundleAnnotations = annotations
                        viewer.cachedAnnotationRegion = coverage
                    }
                case .failure(let error):
                    sequenceViewerLogger.error("Annotation display failed: \(error.localizedDescription)")
                    viewer.annotationLoad = .failed(viewport, error.localizedDescription)
                }
                viewer.invalidateAnnotationTile()
                viewer.consequenceInputsDidChange()
            }
        }
        annotationLoad = .fetching(viewport, work)
        Self.annotationFetchQueue.async(execute: work)
    }

    func drawAnnotationDisplay(viewport: AnnotationViewport, frame: ReferenceFrame, context: CGContext) {
        lastAnnotationBottomY = annotationTrackY
        guard showAnnotations else { return }
        switch annotationLoad {
        case .idle:
            if cachedAnnotationRegion?.contains(viewport.region) == true, !cachedBundleAnnotations.isEmpty {
                drawBundleAnnotations(annotationsOutsideCoverageLanes, frame: frame, context: context)
            }
        case .fetching:
            drawTrackLoadingBadge(context: context, message: "Fetching annotations…", yOffset: annotationTrackY + 2)
            lastAnnotationBottomY += 22
        case .failed(let key, let reason):
            guard key == viewport else { return }
            let rect = CGRect(x: frame.leadingInset + 4, y: annotationTrackY + 2,
                              width: max(0, frame.dataPixelWidth - 8), height: 16)
            ViewerFigureTrackText.drawTruncatingTail(
                "Annotations unavailable. Move or zoom to retry.", font: ViewerFigureTrackText.font(.system, size: 11),
                color: figureTheme.color(.secondaryLabel).cgColor, in: rect, context: context
            )
            _ = addToolTip(rect, owner: reason as NSString, userData: nil)
            lastAnnotationBottomY += 20
        case .density(let key, let tracks):
            guard key == viewport else { return }
            let visible = orderedDensityTracks(tracks)
            guard !visible.isEmpty else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: CGRect(x: frame.leadingInset, y: annotationTrackY, width: frame.dataPixelWidth,
                                    height: max(0, bounds.height - annotationTrackY)))
            let x = frame.screenPosition(for: Double(key.region.start))
            let width = frame.screenPosition(for: Double(key.region.end)) - x
            for (index, track) in visible.enumerated() {
                let name = visible.count > 1 ? annotationTrackDisplayName(for: track.id) : nil
                paintAnnotationDensity(bins: track.bins, count: track.count,
                                       y: annotationTrackY + CGFloat(index) * 34, inset: x,
                                       width: width, labelPrefix: name, context: context) { track.dominant[$0] }
            }
            lastAnnotationBottomY += CGFloat(visible.count) * 34 + annotationLabelClearance
        }
    }

    func orderedDensityTracks(_ tracks: [AnnotationDensityTrack]) -> [AnnotationDensityTrack] {
        let state = annotationTrackDisplayState
        let excluded = state.hiddenTrackIDs.union(registeredCoverageTracks.map(\.id))
        return tracks.filter { !excluded.contains($0.id) && $0.count > 0 }.sorted {
            (state.order.firstIndex(of: $0.id) ?? Int.max) < (state.order.firstIndex(of: $1.id) ?? Int.max)
        }
    }

    /// Both detail-derived histograms and database summaries use the same lane style.
    func paintAnnotationDensity(
        bins: [Int], count: Int, y: CGFloat, inset: CGFloat, width: CGFloat,
        labelPrefix: String?, context: CGContext, dominant: (Int) -> AnnotationType?
    ) {
        guard let peak = bins.max(), peak > 0, width > 0 else { return }
        let height: CGFloat = 30
        let step = width / CGFloat(bins.count)
        context.setFillColor(NSColor.controlBackgroundColor.withAlphaComponent(0.3).cgColor)
        context.fill(CGRect(x: inset, y: y, width: width, height: height))
        for (index, value) in bins.enumerated() where value > 0 {
            let bar = max(1, height * CGFloat(value) / CGFloat(peak))
            let x = inset + CGFloat(index) * step
            context.setFillColor(cachedDensityColor(for: dominant(index) ?? .gene))
            context.fill(CGRect(x: x, y: y + height - bar, width: step, height: bar))
        }
        let label = labelPrefix.map { "\($0): \(count) features" } ?? "\(count) features (zoom in to see details)"
        let rect = CGRect(x: inset + 4, y: y + 2, width: max(0, width - 8), height: 14)
        (label as NSString).draw(in: rect, withAttributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor
        ])
    }

    /// A registered coverage lane shows interval presence in its own colour below the depth strip.
    func paintCoverageDensity(
        _ track: AnnotationDensityTrack, frame: ReferenceFrame, color: NSColor, y: CGFloat, context: CGContext
    ) {
        guard !track.bins.isEmpty else { return }
        let region = Self.visibleRegion(of: frame)
        let start = frame.screenPosition(for: Double(region.start))
        let step = (frame.screenPosition(for: Double(region.end)) - start) / CGFloat(track.bins.count)
        context.setFillColor(color.cgColor)
        for (index, count) in track.bins.enumerated() where count > 0 {
            let x = start + CGFloat(index) * step
            if let rect = CoverageLane.mark(start: x, end: x + step, y: y, left: frame.leadingInset,
                                            right: CGFloat(frame.pixelWidth) - frame.trailingInset) {
                context.fill(rect)
            }
        }
    }
}
