// SequenceViewerView+Rendering.swift - Extracted from SequenceViewerView.swift (pure mechanical split, no behavior change)
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import LungfishCore
import LungfishIO
import UniformTypeIdentifiers
import Quartz
import LungfishWorkflow
import os.log

extension SequenceViewerView {

    // MARK: - Drawing

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Rect-based tooltips (e.g. the no-reference read-track badge) are re-registered every
        // draw pass; clear stale rects first so they don't accumulate as content scrolls/redraws.
        removeAllToolTips()

        // Reset the loading-badge rect accumulator; drawTrackLoadingBadge repopulates it below
        // as each badge is drawn, so the animation timer knows exactly what to invalidate later.
        lastDrawnLoadingBadgeRects.removeAll(keepingCapacity: true)

        guard let context = NSGraphicsContext.current?.cgContext else {
            sequenceViewerLogger.warning("SequenceViewerView.draw: No graphics context available")
            return
        }

        // Background
        if isDragActive {
            // Highlight when dragging
            context.setFillColor(NSColor.selectedContentBackgroundColor.withAlphaComponent(0.1).cgColor)
        } else {
            context.setFillColor(NSColor.textBackgroundColor.cgColor)
        }
        context.fill(bounds)

        // Draw drag border if active
        if isDragActive {
            context.setStrokeColor(NSColor.selectedContentBackgroundColor.cgColor)
            context.setLineWidth(3)
            context.stroke(bounds.insetBy(dx: 1.5, dy: 1.5))
        }

        // Check for multi-sequence mode first
        let hasBundle = currentReferenceBundle != nil
        let hasFrame = viewController?.referenceFrame != nil
        let hasVC = viewController != nil
        sequenceViewerLogger.debug("SequenceViewerView.draw: hasVC=\(hasVC), hasFrame=\(hasFrame), hasBundle=\(hasBundle), bounds=\(self.bounds.width)x\(self.bounds.height)")
        
        if let frame = viewController?.referenceFrame {
            // Insets are set in viewDidLayout/scheduleDeferredRedraw/handleViewResize.
            // draw() should not mutate frame state — just ensure consistency.


            if shouldDrawMultiSequence, let state = multiSequenceState {
                // Multi-sequence mode: draw stacked sequences with per-sequence annotations
                sequenceViewerLogger.debug("SequenceViewerView.draw: Drawing \(state.stackedSequences.count) stacked sequences")
                drawStackedSequences(state.stackedSequences, frame: frame, context: context)
            } else if currentReferenceBundle != nil {
                // Reference bundle mode: draw from cached bundle data
                sequenceViewerLogger.debug("SequenceViewerView.draw: Drawing bundle content for \(frame.chromosome)")
                drawBundleContent(frame: frame, context: context, dirtyRect: dirtyRect)
            } else if detachedAlignmentSource != nil {
                // Detached evidence mode reuses the full read/coverage renderer but has
                // no annotation database and no implicit reference sequence.
                drawDetachedAlignmentContent(frame: frame, context: context)
            } else if let seq = sequence {
                // Single sequence mode
                sequenceViewerLogger.debug("SequenceViewerView.draw: Drawing single sequence '\(seq.name, privacy: .public)' in bounds \(self.bounds.width)x\(self.bounds.height)")
                drawSequence(seq, frame: frame, context: context)
            } else if !suppressPlaceholder && showsSidebarPlaceholder {
                // No sequence loaded
                sequenceViewerLogger.debug("SequenceViewerView.draw: No content to draw, showing placeholder")
                drawPlaceholder(context: context)
            }
        } else if !suppressPlaceholder && showsSidebarPlaceholder {
            // Placeholder message - no reference frame
            sequenceViewerLogger.debug("SequenceViewerView.draw: No reference frame, showing placeholder")
            drawPlaceholder(context: context)
        }
    }
    
    /// Draws content from a reference bundle.
    ///
    /// Sequence and annotations are fetched and cached independently:
    /// - Annotations are always fetched for the visible region from SQLite
    /// - Sequence is only fetched when zoomed in enough to be visible (<500 bp/pixel)
    ///   because reading 240 MB of bgzip data for a full chromosome is impractical
    ///
    /// - Parameter dirtyRect: The rect AppKit actually asked to repaint.
    ///   `SequenceViewerView.draw(_:)` used to ignore it and repaint every track:
    ///   each track's *drawing* call below is skipped when its vertical band does not
    ///   intersect `dirtyRect`, so a narrow invalidation (e.g. the loading-badge rect) no
    ///   longer repaints the ruler/annotations/variants/coverage/reads it doesn't touch.
    ///   Fetch-trigger checks and the Y-layout bookkeeping (`lastAnnotationBottomY`,
    ///   `lastVariantBottomY`, `readContentHeight`, etc.) stay unconditional — later tracks'
    ///   positions and other code (hit-testing) depend on them even when this pass doesn't
    ///   paint that band, and a full redraw (`dirtyRect == bounds`) always intersects every
    ///   band, so pixel output for a full redraw is unchanged.
    func drawBundleContent(frame: ReferenceFrame, context: CGContext, dirtyRect: NSRect? = nil) {
        let dirtyRect = dirtyRect ?? bounds
        guard let bundle = currentReferenceBundle else {
            sequenceViewerLogger.warning("drawBundleContent: currentReferenceBundle is nil")
            return
        }

        ensureVisibleViewportSelection(frame: frame)

        let visibleRegion = Self.visibleRegion(of: frame)
        let scale = frame.scale  // bp/pixel
        let needsSequence = scale < showLineThreshold  // Only fetch sequence when it would be visible

        // Always fetch annotations — at wide zoom levels, density mode handles large counts.
        // The density histogram works at any scale; detailed rendering kicks in when zoomed in.
        let visibleSpan = visibleRegion.end - visibleRegion.start
        let needsAnnotations = true

        // Check if annotation cache covers the visible region
        let annotationsCovered = cachedAnnotationRegion?.chromosome == visibleRegion.chromosome
            && (cachedAnnotationRegion?.start ?? Int.max) <= visibleRegion.start
            && (cachedAnnotationRegion?.end ?? Int.min) >= visibleRegion.end

        // Diagnostic: log cache state at key decision points
        sequenceViewerLogger.debug("""
            drawBundleContent: scale=\(scale, format: .fixed(precision: 2)) bp/px, \
            span=\(visibleSpan) bp, \
            needsSeq=\(needsSequence), needsAnnot=\(needsAnnotations), \
            annotCovered=\(annotationsCovered), fetchingAnnot=\(self.isFetchingAnnotations), \
            cachedAnnotCount=\(self.cachedBundleAnnotations.count), \
            fetchingSeq=\(self.isFetchingBundleData), \
            cachedSeqLen=\(self.cachedBundleSequence?.count ?? 0)
            """)

        // Detect stuck fetch states — if a fetch has been running for more than 10 seconds,
        // assume it failed silently and reset the flag to allow retry.
        let stuckThreshold: TimeInterval = 10.0
        if isFetchingAnnotations, let startTime = annotationFetchStartTime,
           Date().timeIntervalSince(startTime) > stuckThreshold {
            sequenceViewerLogger.warning("drawBundleContent: Annotation fetch stuck for >\(stuckThreshold)s, resetting")
            isFetchingAnnotations = false
            annotationFetchStartTime = nil
        }
        if isFetchingBundleData, let startTime = sequenceFetchStartTime,
           Date().timeIntervalSince(startTime) > stuckThreshold {
            sequenceViewerLogger.warning("drawBundleContent: Sequence fetch stuck for >\(stuckThreshold)s, resetting")
            isFetchingBundleData = false
            sequenceFetchStartTime = nil
        }

        // Fetch annotations if cache is stale (only when zoomed in enough).
        // Always fetch asynchronously to avoid blocking the main thread — the sync path
        // caused hangs when first zooming past the 100Kbp threshold on a chromosome.
        if needsAnnotations && !annotationsCovered && !isFetchingAnnotations {
            sequenceViewerLogger.info("drawBundleContent: Triggering annotation fetch for \(visibleRegion.description)")
            fetchAnnotationsAsync(bundle: bundle, region: visibleRegion)
        } else if needsAnnotations && !annotationsCovered && isFetchingAnnotations {
            sequenceViewerLogger.debug("drawBundleContent: Annotation fetch already in progress, waiting")
        }

        // Clear fetch error when user has navigated to a completely different region
        // (different chromosome or non-overlapping position), allowing retry.
        if bundleFetchError != nil, let failed = failedFetchRegion {
            if failed.chromosome != visibleRegion.chromosome
                || visibleRegion.end < failed.start || visibleRegion.start > failed.end {
                sequenceViewerLogger.info("drawBundleContent: Auto-clearing fetch error (navigated away from failed region \(failed.description))")
                bundleFetchError = nil
                failedFetchRegion = nil
            }
        }

        // Check if sequence cache covers the visible region
        if needsSequence {
            let sequenceCovered = cachedBundleSequence != nil
                && cachedSequenceRegion?.chromosome == visibleRegion.chromosome
                && (cachedSequenceRegion?.start ?? Int.max) <= visibleRegion.start
                && (cachedSequenceRegion?.end ?? Int.min) >= visibleRegion.end

            if !sequenceCovered && !isFetchingBundleData && bundleFetchError == nil {
                fetchSequenceAsync(bundle: bundle, region: visibleRegion)
            }
        }

        // Draw sequence (or line placeholder)
        if needsSequence {
            if let cached = cachedBundleSequence,
               let cachedRegion = cachedSequenceRegion,
               cachedRegion.chromosome == visibleRegion.chromosome,
               cachedRegion.start <= visibleRegion.start,
               cachedRegion.end >= visibleRegion.end {
                sequenceViewerLogger.debug("drawBundleContent: Drawing sequence at scale=\(scale) bp/px, cached=\(cached.count) bp, region=\(cachedRegion.description)")
                drawBundleSequence(cached, region: cachedRegion, frame: frame, context: context)
            } else if let fetchError = bundleFetchError {
                sequenceViewerLogger.debug("drawBundleContent: Sequence fetch failed (showing error): \(fetchError)")
                drawSequenceError(fetchError, frame: frame, context: context)
            } else {
                let hasCached = cachedBundleSequence != nil
                let cachedChrom = cachedSequenceRegion?.chromosome ?? "nil"
                let cachedStart = cachedSequenceRegion?.start ?? -1
                let cachedEnd = cachedSequenceRegion?.end ?? -1
                sequenceViewerLogger.debug("drawBundleContent: No sequence cache for visible region. hasCached=\(hasCached), cachedChrom=\(cachedChrom), cachedRange=\(cachedStart)-\(cachedEnd), visibleRange=\(visibleRegion.start)-\(visibleRegion.end), fetching=\(self.isFetchingBundleData)")
                drawSequenceLine(frame: frame, context: context)
            }
        } else {
            drawSequenceLine(frame: frame, context: context)
        }

        // Draw translation track if active and zoomed in enough for individual bases
        if showTranslationTrack && scale < showLettersThreshold {
            let transY = trackY + trackHeight + 4
            if let result = activeTranslationResult {
                TranslationTrackRenderer.drawCDSTranslation(
                    result: result,
                    frame: frame,
                    context: context,
                    yOffset: transY,
                    colorScheme: translationColorScheme,
                    showStopCodons: translationShowStopCodons
                )
            } else if !frameTranslationFrames.isEmpty, let seq = cachedBundleSequence,
                      let seqRegion = cachedSequenceRegion {
                let plan = frameTranslationPlan(bundle: bundle, chromosome: seqRegion.chromosome)
                TranslationTrackRenderer.drawFrameTranslations(
                    frames: plan.frames,
                    sequence: seq, sequenceStart: seqRegion.start,
                    contigLength: plan.contigLength,
                    frame: frame,
                    context: context,
                    yOffset: transY,
                    table: frameTranslationTable,
                    colorScheme: translationColorScheme,
                    showStopCodons: translationShowStopCodons
                )
            }
        }

        // --- Draw annotations (above variants) ---
        // Annotation drawing also computes `lastAnnotationBottomY` as a side effect of its own
        // layout pass (expanded mode sizes it from label/sub-track heights actually drawn), so
        // unlike coverage/reads below, this track's own draw call cannot be skipped without
        // duplicating that layout logic — variant/read positioning depends on the real value.
        // It stays unconditional; the dirtyRect skip is applied to reads and coverage
        // instead, which do not have this forward dependency.
        if cachedAnnotationRegion?.chromosome == visibleRegion.chromosome,
           !cachedBundleAnnotations.isEmpty {
            sequenceViewerLogger.debug("drawBundleContent: Drawing \(self.cachedBundleAnnotations.count) annotations")
            drawBundleAnnotations(cachedBundleAnnotations, frame: frame, context: context)
        } else {
            // No annotations yet — update bottom Y for variant positioning
            lastAnnotationBottomY = annotationTrackY
        }

        // Show annotation loading status whenever annotation fetch is in flight.
        if isFetchingAnnotations {
            let message = cachedBundleAnnotations.isEmpty ? "Fetching annotations..." : "Updating annotations..."
            drawTrackLoadingBadge(context: context, message: message, yOffset: annotationTrackY + 2)
        }

        // --- Variants below annotations ---
        // Check if variant cache covers the visible region
        let variantsCovered = cachedVariantRegion?.chromosome == visibleRegion.chromosome
            && (cachedVariantRegion?.start ?? Int.max) <= visibleRegion.start
            && (cachedVariantRegion?.end ?? Int.min) >= visibleRegion.end

        // Fetch variants if cache is stale
        if !variantsCovered && !isFetchingVariants {
            fetchVariantsAsync(bundle: bundle, region: visibleRegion)
        }

        let filteredVariants: [SequenceAnnotation] = filteredVisibleVariantAnnotations

        // Draw variant summary bar + genotype rows (below annotations)
        let variantDisplayCap = 5_000
        if showVariants && !filteredVariants.isEmpty {
            let vY = variantTrackY

            let activeTheme = VariantColorTheme.named(sampleDisplayState.colorThemeName)

            if sampleDisplayState.showSummaryBar {
                VariantTrackRenderer.drawSummaryBar(
                    variants: filteredVariants,
                    frame: frame.figureFrame,
                    context: context, figureTheme: figureTheme,
                    yOffset: vY,
                    barHeight: sampleDisplayState.summaryBarHeight,
                    theme: activeTheme
                )
            }

            if filteredVariants.count > variantDisplayCap {
                // Auto-enable summary bar so density histogram is always visible at zoomed-out views
                if !sampleDisplayState.showSummaryBar {
                    sampleDisplayState.showSummaryBar = true
                }
                // Too many variants for genotype display — show zoom-in message
                let msg = "Zoom in to display genotypes (\(filteredVariants.count) variants visible)" as NSString
                let msgAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
                let msgY = vY + effectiveSummaryBarHeight + 4
                msg.draw(at: CGPoint(x: 4, y: msgY), withAttributes: msgAttrs)
            } else {
                // Draw per-sample genotype rows if available and enabled
                if let genotypeData = filteredVisibleGenotypeData(), cachedSampleCount > 0,
                   sampleDisplayState.showGenotypeRows {
                    clampGenotypeScrollOffset(frame: frame)
                    let genotypeY = vY + effectiveSummaryBarHeight + effectiveSummaryToRowGap
                    let availableHeight = max(0, bounds.height - genotypeY)
                    VariantTrackRenderer.drawGenotypeRows(
                        genotypeData: genotypeData,
                        frame: frame.figureFrame,
                        context: context, figureTheme: figureTheme,
                        yOffset: genotypeY,
                        state: sampleDisplayState,
                        useHaploidAFShading: sampleDisplayState.useHaploidAFShading,
                        sampleDisplayNames: cachedGenotypeSampleDisplayNames,
                        scrollOffset: genotypeScrollOffset,
                        availableHeight: availableHeight,
                        theme: activeTheme, gutterCache: variantSampleGutter
                    )
                }

                // Fetch genotype data if needed and we have samples
                if cachedSampleCount > 0 && !isFetchingGenotypes {
                    let genotypeCovered = cachedGenotypeRegion?.chromosome == visibleRegion.chromosome
                        && (cachedGenotypeRegion?.start ?? Int.max) <= visibleRegion.start
                        && (cachedGenotypeRegion?.end ?? Int.min) >= visibleRegion.end
                    if !genotypeCovered {
                        fetchGenotypesAsync(bundle: bundle, region: visibleRegion)
                    }
                }
            }

            // Track the bottom Y of the variant track so reads can stack below
            let totalVariantHeight = VariantTrackRenderer.totalHeight(
                sampleCount: cachedSampleCount,
                state: sampleDisplayState
            )
            lastVariantBottomY = vY + totalVariantHeight

            if isFetchingVariants {
                drawTrackLoadingBadge(context: context, message: "Updating variants...", yOffset: vY + 2)
            }
            if isFetchingGenotypes && filteredVariants.count <= variantDisplayCap {
                let genotypeBadgeY = vY + effectiveSummaryBarHeight + effectiveSummaryToRowGap + 2
                drawTrackLoadingBadge(context: context, message: "Updating genotypes...", yOffset: genotypeBadgeY)
            }
        } else if showVariants && !bundle.variantTrackIds.isEmpty {
            // Variant tracks exist but nothing to display — show status badge
            let vY = variantTrackY
            let message: String
            if isFetchingVariants {
                message = "Fetching variants\u{2026}"
            } else if cachedVariantAnnotations.isEmpty {
                message = "No variants in this region"
            } else {
                message = "All \(cachedVariantAnnotations.count) variants filtered out"
            }
            drawTrackLoadingBadge(context: context, message: message, yOffset: vY + 2)
        }

        // --- Read alignments below variants ---
        let showsConsensusAtCurrentScale = applyConsensusViewportPolicy(scale: scale)

        if !alignmentDataProviders.isEmpty && showReads {
            let tier = applyReadViewportPolicy(scale: scale)
            let coverageY = readTrackY
            let maxRowsLimit: Int? = limitReadRowsSetting ? max(1, maxReadRowsSetting) : nil
            let maxRowsCacheKey = maxRowsLimit ?? 0

            let displaySettings = ReadTrackRenderer.DisplaySettings(
                showMismatches: showMismatchesSetting,
                showSoftClips: showSoftClipsSetting,
                showIndels: showIndelsSetting,
                consensusMaskingEnabled: consensusMaskingEnabledSetting,
                consensusGapThreshold: Double(consensusGapThresholdPercentSetting) / 100.0,
                consensusMaskingMinDepth: consensusMaskingMinDepthSetting,
                showStrandColors: showStrandColorsSetting,
                colorMode: readColorModeSetting
            )

            // Coverage strip is always visible.
            let depthCovered = cachedDepthRegion?.chromosome == visibleRegion.chromosome
                && (cachedDepthRegion?.start ?? Int.max) <= visibleRegion.start
                && (cachedDepthRegion?.end ?? Int.min) >= visibleRegion.end
            if !depthCovered && !isFetchingDepth && depthFetchConsecutiveFailures < maxDepthFetchRetries {
                fetchDepthAsync(bundle: bundle, region: visibleRegion)
            }
            lastRenderedCoverageY = coverageY
            let coverageRect = CGRect(
                x: 0,
                y: coverageY,
                width: bounds.width,
                height: coverageStripHeight
            )
            // The coverage strip's Y band is fully known before it draws (unlike
            // annotations above), so a narrow dirtyRect that doesn't reach it — the loading-badge
            // rect being the common case — can skip the O(depth points) draw entirely. A full
            // redraw's dirtyRect always covers bounds, hence always intersects this band.
            if dirtyRect.intersects(coverageRect) {
                ReadTrackRenderer.drawCoverage(
                    depthPoints: cachedDepthPoints,
                    regionStart: visibleRegion.start,
                    regionEnd: visibleRegion.end,
                    frame: frame.figureFrame,
                    context: context, figureTheme: figureTheme,
                    rect: coverageRect,
                    scaleMode: coverageScaleModeSetting,
                    trailingBandWidth: frame.trailingInset
                )
            }
            if isFetchingDepth && cachedDepthPoints.isEmpty {
                let elapsed = depthFetchStartTime.map { Date().timeIntervalSince($0) } ?? 0
                if elapsed > 0.15 {
                    drawTrackLoadingBadge(
                        context: context,
                        message: "Loading depth...",
                        yOffset: coverageRect.minY + 2
                    )
                }
            }

            var rowsY = coverageRect.maxY + coverageToConsensusGap
            if showsConsensusAtCurrentScale {
                let consensusOptions = currentConsensusOptionsSignature()
                let requestedConsensusRegion = resolvedConsensusScientificRegion()
                let consensusCovered = cachedConsensusRegion == requestedConsensusRegion
                    && cachedConsensusOptionsSignature == consensusOptions
                if !consensusCovered && !isFetchingConsensus {
                    fetchConsensusAsync(bundle: bundle, region: visibleRegion)
                }
                let consensusRect = CGRect(x: 0, y: rowsY, width: bounds.width, height: consensusStripHeight)
                drawConsensusTrack(
                    sequenceString: cachedConsensusSequence,
                    region: cachedConsensusRegion,
                    frame: frame,
                    context: context,
                    rect: consensusRect
                )
                rowsY = consensusRect.maxY + consensusToReadGap
            }

            // Cache rendering state for hit-testing.
            lastRenderedReadY = rowsY

            if tier == .coverage {
                if bounds.height - rowsY > 20 {
                    drawReadZoomHint(context: context, yOffset: rowsY + 2, scale: scale)
                }
            } else {
                let readsCovered = cachedReadRegion?.chromosome == visibleRegion.chromosome
                    && (cachedReadRegion?.start ?? Int.max) <= visibleRegion.start
                    && (cachedReadRegion?.end ?? Int.min) >= visibleRegion.end
                if !readsCovered && !isFetchingReads {
                    fetchReadsAsync(bundle: bundle, region: visibleRegion)
                }

                if !cachedAlignedReads.isEmpty {
                    // Reuse the cached pack layout unless an input that actually
                    // changes row assignment changed. `packReads` is
                    // scale-dependent (it drops reads narrower than
                    // `minReadPixels` and separates rows by a fixed 2px gap), so
                    // the key carries the quantized scale. This path also
                    // pre-filters reads to a viewport-derived pack window, so
                    // that window is part of the key; the window is quantized to
                    // quarter-viewport steps to preserve the previous
                    // "repack when panned >25%" behavior instead of repacking on
                    // every pixel of pan.
                    let viewportSpan = max(1, visibleRegion.end - visibleRegion.start)
                    let panQuantum = max(1, viewportSpan / 4)
                    // Cached on the cachedAlignedReads didSet instead of rescanning up
                    // to 50,000 reads every draw() call (including every loading-badge tick).
                    let maxReadSpan = cachedMaxReadSpan ?? 500
                    let packPadding = max(maxReadSpan, min(10_000, max(500, viewportSpan)))
                    let quantizedStart = (visibleRegion.start / panQuantum) * panQuantum
                    let packStart = max(0, quantizedStart - packPadding)
                    let packEnd = quantizedStart + viewportSpan + packPadding

                    // A capped or non-position-sorted pack puts first the reads of every window with this
                    // key. Each such window starts less than one pan quantum after `quantizedStart`.
                    let key = ReadPackCacheKey(
                        readGeneration: cachedReadSetGeneration,
                        chromosome: visibleRegion.chromosome,
                        scaleTier: ReadPackCacheKey.quantizeScale(scale),
                        sortMode: readSortModeSetting.rawValue,
                        sortPosition: readSortModeSetting == .baseAtPosition ? readSortPositionSetting : nil,
                        maxRows: maxRowsLimit,
                        verticalCompress: verticallyCompressContigSetting,
                        prioritizedRegion: maxRowsLimit == nil && readSortModeSetting == .position ? nil : quantizedStart..<(quantizedStart + viewportSpan + panQuantum),
                        filterWindow: packStart..<packEnd
                    )

                    let willRepack = (cachedPackKey != key)
                    let scaleChanged = (scale != cachedPackScale)
                    let dataChanged = (readFetchGeneration != cachedPackDataGeneration)

                    if willRepack {
                        // New zoom/data fetch should snap back to top rows for predictable navigation.
                        if scaleChanged || dataChanged {
                            readScrollOffset = 0
                        }
                    }

                    // While a pack for this exact key is already running, skip the
                    // whole block: filtering the read set is itself O(reads), and
                    // `draw(_:)` runs on every frame of the wait.
                    if willRepack, inFlightPackKey != key {
                        // Packing is `O(reads log rows)` and at extreme depth that
                        // is far too much work for `draw(_:)`. Hand it to a
                        // background task and paint the loading badge over the
                        // coverage tier until the layout arrives; the draw path
                        // only ever consumes an already-packed layout.
                        //
                        // Filter reads to viewport +/- safety padding while ensuring reads that
                        // overlap the visible window are never dropped.
                        // The cached read region can be much wider than the viewport (especially
                        // when zooming in from a wider view). Packing all reads wastes the limited
                        // 75-row budget on far off-screen reads, potentially leaving no rows for
                        // reads in the visible window.
                        let readsForPacking = cachedAlignedReads.filter { read in
                            read.chromosome == visibleRegion.chromosome
                                && read.alignmentEnd > packStart
                                && read.position < packEnd
                        }
                        requestBackgroundPack(
                            key: key,
                            reads: readsForPacking,
                            frame: ReadPackFrame(frame.figureFrame),
                            maxRows: maxRowsLimit,
                            sortMode: readSortModeSetting,
                            sortPosition: readSortModeSetting == .baseAtPosition ? readSortPositionSetting : nil
                        )
                        cachedPackScale = scale
                        cachedPackDataGeneration = readFetchGeneration
                        cachedPackMaxRows = maxRowsCacheKey
                        cachedPackViewportStart = visibleRegion.start
                        cachedPackViewportEnd = visibleRegion.end
                    }

                    // Only a layout packed for *this* key may be drawn. While a
                    // background pack is in flight the read rows stay empty and
                    // the badge explains why; the coverage strip above is
                    // already painted and remains usable.
                    let layoutIsCurrent = (cachedPackKey == key && cachedPackedReadLayout != nil)

                    if !layoutIsCurrent {
                        readContentHeight = 0
                    } else {
                    // The read-drawing body below keeps its original indentation
                    // so this change stays reviewable as a wrap, not a rewrite.
                    let rowCount = (cachedPackedReads.map(\.row).max() ?? -1) + 1
                    let contentHeight = ReadTrackRenderer.totalHeight(
                        rowCount: rowCount,
                        tier: tier,
                        verticalCompress: verticallyCompressContigSetting
                    )
                    readContentHeight = contentHeight

                    // Available vertical space: from rY to bottom of view
                    let availableHeight = max(0, bounds.height - rowsY)
                    let visibleHeight = min(contentHeight, availableHeight)

                    // Clamp scroll offset
                    let maxScroll = max(0, contentHeight - visibleHeight)
                    if readScrollOffset > maxScroll { readScrollOffset = maxScroll }

                    // Clip to visible read area and translate by scroll offset
                    let clipRect = CGRect(x: 0, y: rowsY, width: bounds.width, height: visibleHeight)
                    // Reads stay between the gutter and the right band. `clipRect` stays full width for culling and the scroll indicator.
                    let dataClipRect = CGRect(x: frame.leadingInset, y: rowsY, width: max(0, bounds.width - frame.leadingInset - frame.trailingInset), height: visibleHeight)
                    context.saveGState()
                    context.clip(to: dataClipRect)
                    context.translateBy(x: 0, y: -readScrollOffset)

                    let drawRect = CGRect(x: 0, y: rowsY, width: bounds.width, height: contentHeight)
                    let maskedPositions: Set<Int>
                    if displaySettings.consensusMaskingEnabled {
                        maskedPositions = ReadTrackRenderer.computeHighGapMaskedPositions(
                            packedReads: cachedPackedReads,
                            visibleRegion: visibleRegion.start..<visibleRegion.end,
                            minDepth: displaySettings.consensusMaskingMinDepth,
                            gapThreshold: displaySettings.consensusGapThreshold
                        )
                    } else {
                        maskedPositions = []
                    }

                    // The context is translated by -readScrollOffset, so culling works in content coordinates. Narrowing the cull to `dirtyRect`'s overlap lets a badge-only redraw skip rows, and a full redraw's pixels are unchanged.
                    let contentClipRect = clipRect.offsetBy(dx: 0, dy: readScrollOffset)
                    let paintClipRect = contentClipRect.intersection(dirtyRect.offsetBy(dx: 0, dy: readScrollOffset))
                    if !paintClipRect.isEmpty {
                        if tier == .packed {
                            ReadTrackRenderer.drawPackedReads(
                                packedReads: cachedPackedReads, overflow: cachedPackOverflow, frame: frame.figureFrame,
                                referenceSequence: cachedBundleSequence,
                                referenceStart: cachedSequenceRegion?.start ?? Int(frame.start),
                                settings: displaySettings,
                                verticalCompress: verticallyCompressContigSetting,
                                maxRowsLimit: maxRowsLimit,
                                maskedPositions: maskedPositions,
                                layout: cachedPackedReadLayout,
                                clipRect: paintClipRect,
                                mismatchCache: cachedReadMismatchCache,
                                context: context, figureTheme: figureTheme, rect: drawRect
                            )
                        } else {
                            ReadTrackRenderer.drawBaseReads(
                                packedReads: cachedPackedReads, overflow: cachedPackOverflow, frame: frame.figureFrame,
                                referenceSequence: cachedBundleSequence,
                                referenceStart: cachedSequenceRegion?.start ?? Int(frame.start),
                                settings: displaySettings,
                                verticalCompress: verticallyCompressContigSetting,
                                maxRowsLimit: maxRowsLimit,
                                maskedPositions: maskedPositions,
                                layout: cachedPackedReadLayout,
                                clipRect: paintClipRect,
                                mismatchCache: cachedReadMismatchCache,
                                context: context, figureTheme: figureTheme, rect: drawRect
                            )
                        }
                    }

                    context.restoreGState()

                    // Draw scroll indicator if content exceeds visible area
                    if contentHeight > visibleHeight && maxScroll > 0 {
                        drawReadScrollIndicator(
                            context: context, clipRect: clipRect,
                            contentHeight: contentHeight, scrollOffset: readScrollOffset
                        )
                    }

                    // Degradation cue: base-tier dots/letters classification needs either a
                    // loaded reference or per-read MD tags. With neither, every base renders as
                    // a mismatch letter — surface that so it doesn't read as "no mismatches found".
                    if tier == .base {
                        let hasReference = cachedBundleSequence != nil
                        let hasMDTags = cachedPackedReads.contains { $0.read.mdTag != nil }
                        if ReadTrackRenderer.shouldShowNoReferenceBadge(hasReference: hasReference, hasMDTags: hasMDTags) {
                            drawTrackLoadingBadge(
                                context: context,
                                message: ReadTrackRenderer.noReferenceBadgeMessage,
                                yOffset: rowsY + 2,
                                tooltip: ReadTrackRenderer.noReferenceBadgeTooltip
                            )
                        }
                    }
                    }
                } else {
                    cachedPackedReads = []
                    readContentHeight = 0
                }

                drawReadLoadingBadge(context: context, yOffset: rowsY + 2)
                drawReadBudgetBanner(context: context, yOffset: rowsY + 2)
            }
        }

        // Draw gutter background overlays for non-variant content areas
        // (sequence track, annotation track). The variant track handles its own gutter.
        let gutterInset = frame.leadingInset
        let contentTop: CGFloat = 0
        let contentBottom = variantTrackY
        let contentHeight = max(0, contentBottom - contentTop)

        if gutterInset > 0 && contentHeight > 0 {
            // Left gutter background
            context.setFillColor(figureTheme.color(.variantGutterBackground).cgColor)
            context.fill(CGRect(x: 0, y: contentTop, width: gutterInset, height: contentHeight))
            // Left vertical separator
            context.setStrokeColor(figureTheme.color(.variantGutterSeparator).cgColor)
            context.setLineWidth(0.5)
            let sepX = gutterInset - VariantTrackRenderer.sampleLabelToDataMargin / 2
            context.move(to: CGPoint(x: sepX, y: contentTop))
            context.addLine(to: CGPoint(x: sepX, y: contentBottom))
            context.strokePath()
        }

        // Right margin overlay — clean visual boundary before inspector
        let trailingInset = frame.trailingInset
        if trailingInset > 0 {
            let rightX = bounds.width - trailingInset
            // Right margin background (full height)
            context.setFillColor(NSColor.windowBackgroundColor.cgColor)
            context.fill(CGRect(x: rightX, y: 0, width: trailingInset, height: bounds.height))
            // Right vertical separator
            context.setStrokeColor(figureTheme.color(.variantGutterSeparator).cgColor)
            context.setLineWidth(0.5)
            context.move(to: CGPoint(x: rightX + 0.5, y: 0))
            context.addLine(to: CGPoint(x: rightX + 0.5, y: bounds.height))
            context.strokePath()
        }

        // Draw selection overlays on top of all content
        drawColumnSelectionHighlight(frame: frame, context: context)
        drawSelectedReadHighlights(frame: frame, context: context)
    }

    /// Read-only evidence rendering for a loose final BAM. This intentionally has
    /// no annotation/variant fetches and only draws bases when validation supplied a
    /// real FASTA record; it never constructs a read-derived reference.
    func drawDetachedAlignmentContent(frame: ReferenceFrame, context: CGContext) {
        drawDetachedAlignmentTracks(frame: frame, context: context)
        // Selection overlays paint above every track state, including the
        // early-returning fetch/zoom-hint states, exactly like
        // drawBundleContent — a drag selection the tracks path skipped would
        // otherwise exist (centering/extraction see it) but never show.
        drawColumnSelectionHighlight(frame: frame, context: context)
        drawSelectedReadHighlights(frame: frame, context: context)
    }

    private func drawDetachedAlignmentTracks(frame: ReferenceFrame, context: CGContext) {
        guard let source = detachedAlignmentSource else { return }
        guard detachedEvidenceIsCurrent(source) else {
            drawTrackLoadingBadge(context: context, message: detachedEvidenceStaleReason ?? "Classifier alignment evidence is unavailable.", yOffset: 8)
            return
        }
        if let message = detachedEvidenceFetchMessage {
            drawTrackLoadingBadge(context: context, message: message, yOffset: 8)
        }
        ensureVisibleViewportSelection(frame: frame)
        let region = GenomicRegion(
            chromosome: frame.chromosome,
            start: max(0, Int(frame.start)),
            end: max(Int(frame.start) + 1, Int(ceil(frame.end)))
        )
        let scale = frame.scale
        if let sequence = source.referenceSequence,
           scale < showLineThreshold,
           let cachedRegion = cachedSequenceRegion {
            drawBundleSequence(sequence, region: cachedRegion, frame: frame, context: context)
        } else {
            drawSequenceLine(frame: frame, context: context)
        }

        guard showReads else { return }
        let tier = applyReadViewportPolicy(scale: scale)
        let coverageRect = CGRect(x: 0, y: readTrackY, width: bounds.width, height: coverageStripHeight)
        let depthCovered = cachedDepthRegion?.chromosome == region.chromosome
            && (cachedDepthRegion?.start ?? Int.max) <= region.start
            && (cachedDepthRegion?.end ?? Int.min) >= region.end
        if !selectedReadGroupsSetting.isEmpty {
            // samtools depth does not share the view command's RG predicate, so
            // retaining a prior all-RG cache would misrepresent filtered reads.
            fetchDetachedDepth(source: source, region: region)
        } else if !depthCovered && !isFetchingDepth && depthFetchConsecutiveFailures < maxDepthFetchRetries {
            fetchDetachedDepth(source: source, region: region)
        }
        ReadTrackRenderer.drawCoverage(
            depthPoints: cachedDepthPoints,
            regionStart: region.start,
            regionEnd: region.end,
            frame: frame.figureFrame,
            context: context, figureTheme: figureTheme,
            rect: coverageRect,
            scaleMode: coverageScaleModeSetting,
            trailingBandWidth: frame.trailingInset
        )

        let rowsY = coverageRect.maxY + coverageToConsensusGap
        lastRenderedReadY = rowsY
        guard tier != .coverage else {
            readContentHeight = 0
            drawReadZoomHint(context: context, yOffset: rowsY + 2, scale: scale)
            return
        }
        let readsCovered = cachedReadRegion?.chromosome == region.chromosome
            && (cachedReadRegion?.start ?? Int.max) <= region.start
            && (cachedReadRegion?.end ?? Int.min) >= region.end
        if !readsCovered && !isFetchingReads { fetchDetachedReads(source: source, region: region) }
        guard !cachedAlignedReads.isEmpty else {
            readContentHeight = 0
            return
        }

        let (packed, overflow, maxRows) = prepareDetachedReadLayout(region: region, frame: frame)
        guard !packed.isEmpty else {
            // The layout is still being packed in the background; the coverage
            // strip above stays on screen while the badge explains the wait.
            readContentHeight = 0
            drawReadLoadingBadge(context: context, yOffset: rowsY + 2)
            drawReadBudgetBanner(context: context, yOffset: rowsY + 2)
            return
        }
        let rowCount = (packed.map(\.row).max() ?? -1) + 1
        let contentHeight = ReadTrackRenderer.totalHeight(rowCount: rowCount, tier: tier, verticalCompress: verticallyCompressContigSetting)
        // Read hit-testing (`readAtPoint`) sizes its clickable area from
        // `readContentHeight`. The bundle-backed path has always stored it, but
        // this detached path never did, so the height stayed 0 and every read
        // click in classifier evidence viewers fell through to plain sequence
        // selection (never caught: tests selected reads programmatically).
        readContentHeight = contentHeight
        let rect = CGRect(x: 0, y: rowsY, width: bounds.width, height: contentHeight)
        let settings = ReadTrackRenderer.DisplaySettings(
            showMismatches: showMismatchesSetting,
            showSoftClips: showSoftClipsSetting,
            showIndels: showIndelsSetting,
            consensusMaskingEnabled: consensusMaskingEnabledSetting,
            consensusGapThreshold: Double(consensusGapThresholdPercentSetting) / 100,
            consensusMaskingMinDepth: consensusMaskingMinDepthSetting,
            showStrandColors: showStrandColorsSetting,
            colorMode: readColorModeSetting
        )
        let dataClipRect = CGRect(x: frame.leadingInset, y: rect.minY, width: max(0, bounds.width - frame.leadingInset - frame.trailingInset), height: rect.height) // the clip wraps the read draws, not the badge
        if tier == .packed {
            context.saveGState()
            context.clip(to: dataClipRect)
            ReadTrackRenderer.drawPackedReads(packedReads: packed, overflow: overflow, frame: frame.figureFrame, referenceSequence: source.referenceSequence, referenceStart: 0, settings: settings, verticalCompress: verticallyCompressContigSetting, maxRowsLimit: maxRows, maskedPositions: [], layout: cachedPackedReadLayout, clipRect: rect, mismatchCache: cachedReadMismatchCache, context: context, figureTheme: figureTheme, rect: rect)
            context.restoreGState()
        } else {
            context.saveGState()
            context.clip(to: dataClipRect)
            ReadTrackRenderer.drawBaseReads(packedReads: packed, overflow: overflow, frame: frame.figureFrame, referenceSequence: source.referenceSequence, referenceStart: 0, settings: settings, verticalCompress: verticallyCompressContigSetting, maxRowsLimit: maxRows, maskedPositions: [], layout: cachedPackedReadLayout, clipRect: rect, mismatchCache: cachedReadMismatchCache, context: context, figureTheme: figureTheme, rect: rect)
            context.restoreGState()
            if source.referenceSequence == nil && ReadTrackRenderer.shouldShowNoReferenceBadge(hasReference: false, hasMDTags: packed.contains(where: { $0.read.mdTag != nil })) {
                drawTrackLoadingBadge(context: context, message: ReadTrackRenderer.noReferenceBadgeMessage, yOffset: rowsY + 2, tooltip: Self.evidenceNoReferenceBadgeTooltip)
            }
        }
    }

    /// The tooltip of the "No reference" badge in a classifier's evidence viewer. That viewer reads the alignment its
    /// result wrote, so it can load no reference and add no MD tags, and the words say where each step is taken
    /// (EVIDENCE-BADGE-STEPS-NOT-TAKEABLE). The TaxTriage step can be taken from the result, so it stays the last words.
    nonisolated static let evidenceNoReferenceBadgeTooltip =
        "No reference sequence is loaded and the alignment has no MD tags, so base identity cannot be compared " +
        "against the reference and every base shows as a mismatch letter. This viewer cannot load a reference or " +
        "add MD tags. To read these reads against a reference, map them to a reference bundle with Map Reads and " +
        "open the mapping result, which loads that reference. To add MD tags, run samtools calmd on the alignment " +
        "file outside Lungfish. For a TaxTriage result, an earlier version of Lungfish may have deleted its " +
        "references after the run. Run TaxTriage again on its samples in this version, which keeps them."

    /// The reading frames the translation overlay draws for a stretch of `chromosome`, and the length of the whole
    /// sequence they count from. A reverse frame counts from the last base, so the length is the manifest's, or the
    /// sequence index's when the manifest lists no such sequence. With neither, only forward frames are drawn, since
    /// they count from the first base and need no length (TRANSLATION-REVERSE-NO-LENGTH).
    func frameTranslationPlan(bundle: ReferenceBundle, chromosome: String) -> (frames: [ReadingFrame], contigLength: Int) {
        guard let length = bundle.chromosomeLength(named: chromosome) ?? bundle.indexedChromosomeLength(named: chromosome) else {
            return (frameTranslationFrames.filter { !$0.isReverse }, 0)
        }
        return (frameTranslationFrames, Int(length))
    }

    /// The stateful packing portion of detached rendering. Keeping this beside
    /// the drawing callback makes the fetch-to-pack handoff deterministic and
    /// lets tests exercise the real rendering path without an AppKit window.
    func prepareDetachedReadLayout(
        region: GenomicRegion,
        frame: ReferenceFrame
    ) -> (packed: [(row: Int, read: AlignedRead)], overflow: Int, maxRows: Int?) {
        let maxRows = limitReadRowsSetting ? max(1, maxReadRowsSetting) : nil

        // `packReads` is scale-dependent (it drops reads narrower than
        // `minReadPixels` and separates rows by a fixed 2px gap), so the key
        // carries the quantized scale rather than pretending packing is purely
        // genomic. `prioritizedRegion` decides which reads win the scarce rows
        // of a row cap, and under a sort other than position it keeps the
        // window's reads at the top. With unlimited rows and position sort the
        // key holds no region, so panning can reuse the layout.
        let key = ReadPackCacheKey(
            readGeneration: cachedReadSetGeneration,
            chromosome: region.chromosome,
            scaleTier: ReadPackCacheKey.quantizeScale(frame.scale),
            sortMode: readSortModeSetting.rawValue,
            sortPosition: readSortModeSetting == .baseAtPosition ? readSortPositionSetting : nil,
            maxRows: maxRows,
            verticalCompress: verticallyCompressContigSetting,
            prioritizedRegion: maxRows == nil && readSortModeSetting == .position ? nil : region.start..<region.end,
            filterWindow: nil
        )

        // Same rule as the bundle path: a new layout is packed on a background
        // task, never inline in the draw. The detached transport cap already
        // bounds this at 250k reads, which is still far too many to pack on the
        // main thread.
        if cachedPackKey != key || cachedPackedReadLayout == nil {
            // Skip the O(reads) filter on every frame of an in-flight pack.
            guard inFlightPackKey != key else { return ([], 0, maxRows) }
            requestBackgroundPack(
                key: key,
                reads: cachedAlignedReads.filter { $0.chromosome == region.chromosome },
                frame: ReadPackFrame(frame.figureFrame),
                maxRows: maxRows,
                sortMode: readSortModeSetting,
                sortPosition: readSortModeSetting == .baseAtPosition ? readSortPositionSetting : nil
            )
            return ([], 0, maxRows)
        }
        return (cachedPackedReads, cachedPackOverflow, maxRows)
    }

    /// Fetches annotations asynchronously for the visible region from SQLite annotation databases.
    /// Runs database queries on a background thread to avoid blocking the UI.
    /// Dedicated queue for annotation I/O to avoid being starved by the search index build.
    static let annotationFetchQueue = DispatchQueue(label: "com.lungfish.annotationFetch", qos: .userInteractive)

    /// Schedules UI state updates on the main run loop common modes.
    /// This avoids starvation during AppKit tracking/layout-heavy loops.
    ///
    /// Uses `MainActor.assumeIsolated` inside the CFRunLoop block to guarantee
    /// the compiler knows we're on the main actor (GCD main queue is always drained).
    nonisolated static func enqueueMainRunLoop(_ block: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { block() }
            return
        }
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated { block() }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    func fetchAnnotationsAsync(bundle: ReferenceBundle, region: GenomicRegion) {
        annotationFetchGeneration += 1
        let thisGeneration = annotationFetchGeneration
        isFetchingAnnotations = true
        annotationFetchStartTime = Date()

        let chromLength = bundle.chromosomeLength(named: region.chromosome) ?? Int64(region.end + 1000)
        // Pre-fetch 200% extra on each side so panning doesn't invalidate cache.
        // User can pan 2 full screen-widths before a refetch is needed.
        let visibleSpan = region.end - region.start
        let expandAmount = max(50_000, visibleSpan * 2)
        let expandedStart = max(0, region.start - expandAmount)
        let expandedEnd = min(Int(chromLength), region.end + expandAmount)
        let expandedRegion = GenomicRegion(chromosome: region.chromosome, start: expandedStart, end: expandedEnd)
        let trackIds = bundle.annotationTrackIds

        // Capture per-annotation color overrides for application after loading
        let colorOverrides = viewController?.currentBundleViewState?.annotationColorOverrides ?? [:]

        sequenceViewerLogger.info("fetchAnnotationsAsync: gen=\(thisGeneration), Fetching \(expandedRegion.description) (\(trackIds.count) tracks) on background thread")

        Self.annotationFetchQueue.async { [weak self] in
            var allAnnotations: [SequenceAnnotation] = []

            for trackId in trackIds {
                guard let trackInfo = bundle.annotationTrack(id: trackId) else { continue }

                guard let dbPath = trackInfo.databasePath else {
                    sequenceViewerLogger.error("fetchAnnotationsAsync: Annotation track \(trackId) has no databasePath")
                    continue
                }

                guard let dbURL = try? bundle.memberURL(
                    for: dbPath,
                    field: "annotations[\(trackId)].databasePath"
                ) else {
                    sequenceViewerLogger.error("fetchAnnotationsAsync: Annotation database path is unsafe for \(trackId) at \(dbPath)")
                    continue
                }
                guard FileManager.default.fileExists(atPath: dbURL.path) else {
                    sequenceViewerLogger.error("fetchAnnotationsAsync: Annotation database missing for \(trackId) at \(dbPath)")
                    continue
                }

                do {
                    var annotations = try bundle.getAnnotationsSync(trackId: trackId, region: expandedRegion)
                    for index in annotations.indices {
                        annotations[index].qualifiers["annotation_db_track_id"] = AnnotationQualifier(trackId)
                    }
                    allAnnotations.append(contentsOf: annotations)
                    sequenceViewerLogger.info("fetchAnnotationsAsync: SQLite query returned \(annotations.count) annotations for track \(trackId)")
                } catch {
                    sequenceViewerLogger.error("fetchAnnotationsAsync: SQLite query failed for \(trackId): \(error.localizedDescription)")
                }
            }

            // Apply per-annotation color overrides from BundleViewState
            if !colorOverrides.isEmpty {
                for i in allAnnotations.indices {
                    let key = allAnnotations[i].colorOverrideKey
                    if let override = colorOverrides[key] {
                        allAnnotations[i].color = override
                    }
                }
            }

            let count = allAnnotations.count
            sequenceViewerLogger.info("fetchAnnotationsAsync[RUNLOOP_V2]: gen=\(thisGeneration), background done, \(count) annotations found, scheduling main-runloop commit")

            Self.enqueueMainRunLoop { [weak self] in
                sequenceViewerLogger.info("fetchAnnotationsAsync[RUNLOOP_V2]: gen=\(thisGeneration), main-runloop callback executing")
                guard let viewer = self else {
                    sequenceViewerLogger.error("fetchAnnotationsAsync: self is nil in main-runloop callback, \(count) annotations lost")
                    return
                }
                // Check generation counter: discard stale results from superseded fetches
                guard thisGeneration == viewer.annotationFetchGeneration else {
                    sequenceViewerLogger.info("fetchAnnotationsAsync: Discarding stale result gen=\(thisGeneration) (current=\(viewer.annotationFetchGeneration))")
                    return
                }
                guard viewer.currentReferenceBundle?.url.standardizedFileURL == bundle.url.standardizedFileURL else {
                    sequenceViewerLogger.info("fetchAnnotationsAsync: Discarding stale result for replaced reference bundle")
                    return
                }
                let elapsed = viewer.annotationFetchStartTime.map { Date().timeIntervalSince($0) } ?? 0
                viewer.cachedBundleAnnotations = allAnnotations
                viewer.cachedAnnotationRegion = expandedRegion
                viewer.consequenceInputsDidChange()
                viewer.isFetchingAnnotations = false
                viewer.annotationFetchStartTime = nil
                viewer.invalidateAnnotationTile()
                sequenceViewerLogger.info("fetchAnnotationsAsync: Cached \(count) annotations for \(expandedRegion.description) in \(elapsed, format: .fixed(precision: 3))s, triggering redraw")
                viewer.setNeedsDisplay(viewer.bounds)
            }
        }
    }

    /// Builds a map from reference chromosome names to variant DB chromosome names.
    ///
    /// When a VCF uses different chromosome naming (e.g., "7" vs "NC_041760.1"),
    /// this delegates to the shared ``ChromosomeAliasResolver``:
    /// exact match, known alias, version-suffix stripping, `chr`
    /// prefix, well-known synonyms and FASTA-description matching are all
    /// tried before falling back to length. The previous implementation had
    /// its own separate length-matching logic (contig length within 10bp, or
    /// MAX(position) within 5-20% of the reference length) that could
    /// silently pick a wrong contig purely because the lengths happened to
    /// be close; any mapping this resolver makes by length alone is now
    /// logged individually by name, not folded into a summary count, so it
    /// is easy to notice and to check against the loaded VCF.
    nonisolated static func buildVariantChromosomeAliasMap(
        bundleChromosomes: [ChromosomeInfo],
        variantDB: VariantDatabase,
        sequenceViewerLogger: Logger,
        includeMaxPositionFallback: Bool = true
    ) -> [String: String] {
        buildVariantChromosomeAliasMapWithLengthMatchNotes(
            bundleChromosomes: bundleChromosomes,
            variantDB: variantDB,
            sequenceViewerLogger: sequenceViewerLogger,
            includeMaxPositionFallback: includeMaxPositionFallback
        ).aliasMap
    }

    /// Same matching as ``buildVariantChromosomeAliasMap`` (identical resolver,
    /// identical cascade, identical result), but also returns short,
    /// user-facing note strings for every mapping the resolver could only make
    /// by contig length. The matching logic itself is untouched --
    /// this only adds a user-visible surface for what was previously logged
    /// but never shown in the UI.
    ///
    /// - Returns: The reference-name -> VCF-name alias map (identical to
    ///   ``buildVariantChromosomeAliasMap``) plus one note per length-only
    ///   mapping, e.g. "Matched VCF contig NC_045512.2 to MN908947.3 by length".
    nonisolated static func buildVariantChromosomeAliasMapWithLengthMatchNotes(
        bundleChromosomes: [ChromosomeInfo],
        variantDB: VariantDatabase,
        sequenceViewerLogger: Logger,
        includeMaxPositionFallback: Bool = true
    ) -> (aliasMap: [String: String], lengthMatchNotes: [String]) {
        let vcfChroms = Set(variantDB.allChromosomes())
        let refChromNames = Set(bundleChromosomes.map(\.name))

        // Check if all VCF chromosomes already match reference names
        let unmatched = vcfChroms.subtracting(refChromNames)
        if unmatched.isEmpty { return ([:], []) }

        let vcfContigLengths = variantDB.contigLengths()
        let vcfMaxPositions: [String: Int] = includeMaxPositionFallback
            ? variantDB.chromosomeMaxPositions()
            : [:]

        let sourceChromosomes = unmatched.map { name -> ChromosomeAliasResolver.SourceChromosome in
            // Prefer the VCF's own ##contig length; only fall back to the
            // furthest observed variant position (a length proxy, not a
            // measurement) when no contig header length is available.
            let length = vcfContigLengths[name] ?? vcfMaxPositions[name].map(Int64.init)
            return ChromosomeAliasResolver.SourceChromosome(name: name, length: length)
        }

        // MAX(position) is a lower bound on the true reference length, so it
        // can only ever be matched with the proportional (non-exact)
        // tolerance, never treated as if it were a real contig length.
        let lengthConfig = ChromosomeAliasResolver.LengthMatchingConfig(
            exactTolerance: 10,
            allowProportionalMatch: includeMaxPositionFallback
        )

        let resolver = ChromosomeAliasResolver.build(
            bundleChromosomes: bundleChromosomes,
            sourceChromosomes: sourceChromosomes,
            lengthConfig: lengthConfig
        )

        // referenceToSource is already [bundle name → VCF name], the shape
        // this function has always returned.
        let aliasMap = resolver.referenceToSource

        let finalUnmatched = unmatched.subtracting(Set(aliasMap.values))
        if aliasMap.isEmpty && !finalUnmatched.isEmpty {
            let vcfSample = Array(finalUnmatched.prefix(3)).joined(separator: ", ")
            let refSample = Array(bundleChromosomes.prefix(3).map(\.name)).joined(separator: ", ")
            sequenceViewerLogger.warning("buildVariantChromosomeAliasMap: Could not match VCF chromosomes [\(vcfSample)] to reference chromosomes [\(refSample)] — variant queries may return empty results")
        }

        // Surface every length-only mapping individually. A VCF
        // shown against the wrong, similarly-sized contig has REF alleles
        // that will not match the displayed sequence, so this must not be
        // silent or buried in a count.
        var lengthMatchNotes: [String] = []
        for (refName, vcfName) in aliasMap where resolver.lengthMatchedSources.contains(vcfName) {
            sequenceViewerLogger.warning("buildVariantChromosomeAliasMap: VCF contig '\(vcfName, privacy: .public)' shown on reference contig '\(refName, privacy: .public)' by LENGTH MATCH ONLY (no name/alias/version match found) — verify this is the intended contig; REF alleles may not match the displayed sequence")
            lengthMatchNotes.append("Matched VCF contig \(vcfName) to \(refName) by length")
        }

        if !aliasMap.isEmpty {
            let lengthMatchCount = aliasMap.values.filter(resolver.lengthMatchedSources.contains).count
            let nameMatchCount = aliasMap.count - lengthMatchCount
            let mode = includeMaxPositionFallback ? "full" : "fast"
            sequenceViewerLogger.info("buildVariantChromosomeAliasMap[\(mode, privacy: .public)]: Built \(aliasMap.count) chromosome aliases (\(nameMatchCount) name-based, \(lengthMatchCount) length-based) (e.g., \(aliasMap.first?.key ?? "") → \(aliasMap.first?.value ?? ""))")
        }

        return (aliasMap, lengthMatchNotes)
    }

    /// Result of scanning a bundle's variant tracks: sample count, per-track chromosome sets,
    /// and the fast (name/alias/contig-length only) chromosome alias map.
    struct VariantTrackScanResult {
        var sampleCount: Int = 0
        var trackChromosomeMap: [String: Set<String>] = [:]
        var aliasMap: [String: String] = [:]
        var lengthMatchNotes: [String] = []
    }

    /// The body of `setReferenceBundle`'s variant-track
    /// scan, extracted so it can run off the main actor. Opens every variant database declared by
    /// the bundle and reads `sampleCount()` / `allChromosomes()` plus the fast alias map — the
    /// same work `setReferenceBundle` used to do synchronously on main. `VariantDatabase` is
    /// `@unchecked Sendable` and already designed for background access (see its class doc), and
    /// `buildVariantChromosomeAliasMapWithLengthMatchNotes` is already `nonisolated static`.
    nonisolated static func scanVariantTracksSynchronously(bundle: ReferenceBundle) -> VariantTrackScanResult {
        var result = VariantTrackScanResult()
        for trackId in bundle.variantTrackIds {
            guard let trackInfo = bundle.variantTrack(id: trackId),
                  let dbPath = trackInfo.databasePath,
                  let dbURL = try? bundle.memberURL(
                      for: dbPath,
                      field: "variants[\(trackId)].databasePath"
                  ),
                  let db = try? VariantDatabase(url: dbURL) else {
                continue
            }

            let count = db.sampleCount()
            if count > 0 {
                result.sampleCount = max(result.sampleCount, count)
                sequenceViewerLogger.info("SequenceViewerView.scanVariantTracksSynchronously: Found \(count) samples in variant track '\(trackId, privacy: .public)'")
            }

            result.trackChromosomeMap[trackId] = Set(db.allChromosomes())

            // Fast path: name/alias/contig-length matching only.
            let (aliasMap, lengthMatchNotes) = Self.buildVariantChromosomeAliasMapWithLengthMatchNotes(
                bundleChromosomes: bundle.manifest.genome?.chromosomes ?? [],
                variantDB: db,
                sequenceViewerLogger: sequenceViewerLogger,
                includeMaxPositionFallback: false
            )
            for (refChrom, dbChrom) in aliasMap where result.aliasMap[refChrom] == nil {
                result.aliasMap[refChrom] = dbChrom
            }
            for note in lengthMatchNotes where !result.lengthMatchNotes.contains(note) {
                result.lengthMatchNotes.append(note)
            }
        }
        return result
    }

    nonisolated static let variantAliasWarmupQueue = DispatchQueue(
        label: "com.lungfish.variantAliasWarmup",
        qos: .utility
    )

    /// Computes expensive variant chromosome aliases off the main thread and merges them with fast aliases.
    nonisolated static func warmVariantChromosomeAliasesAsync(
        bundle: ReferenceBundle,
        initialAliasMap: [String: String],
        initialLengthMatchNotes: [String] = [],
        onComplete: @escaping @MainActor @Sendable ([String: String], [String]) -> Void
    ) {
        guard !bundle.variantTrackIds.isEmpty else { return }
        let bundleChromosomes = bundle.manifest.genome?.chromosomes ?? []
        let initial = initialAliasMap

        variantAliasWarmupQueue.async {
            var merged = initial
            var lengthMatchNotes = initialLengthMatchNotes
            for trackId in bundle.variantTrackIds {
                guard let trackInfo = bundle.variantTrack(id: trackId),
                      let dbPath = trackInfo.databasePath else { continue }
                guard let dbURL = try? bundle.memberURL(
                    for: dbPath,
                    field: "variants[\(trackId)].databasePath"
                ) else { continue }
                guard let db = try? VariantDatabase(url: dbURL) else { continue }

                let (aliasMap, notes) = Self.buildVariantChromosomeAliasMapWithLengthMatchNotes(
                    bundleChromosomes: bundleChromosomes,
                    variantDB: db,
                    sequenceViewerLogger: sequenceViewerLogger,
                    includeMaxPositionFallback: true
                )
                for (refChrom, dbChrom) in aliasMap where merged[refChrom] == nil {
                    merged[refChrom] = dbChrom
                }
                for note in notes where !lengthMatchNotes.contains(note) {
                    lengthMatchNotes.append(note)
                }
            }

            guard merged != initial || lengthMatchNotes != initialLengthMatchNotes else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    onComplete(merged, lengthMatchNotes)
                }
            }
        }
    }

    /// Translates a reference chromosome name to the variant DB chromosome name.
    /// Returns the original name if no alias is needed.
    func variantDBChromosomeName(for refChrom: String) -> String {
        variantChromosomeAliasMap[refChrom] ?? refChrom
    }

    /// Public wrapper for components that need the active variant DB chromosome alias.
    func variantDatabaseChromosomeName(for refChrom: String) -> String {
        variantDBChromosomeName(for: refChrom)
    }

    /// Translates a variant DB chromosome name back to the reference chromosome name.
    /// Returns the original chromosome when no reverse mapping is available.
    func referenceChromosomeName(forVariantDBChromosome variantChrom: String) -> String {
        if let direct = viewController?.currentBundleDataProvider?.chromosomeInfo(named: variantChrom)?.name {
            return direct
        }
        if let mapped = variantChromosomeAliasMap.first(where: { $0.value == variantChrom })?.key {
            return mapped
        }
        return variantChrom
    }

}
