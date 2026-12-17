// SequenceViewerView+AlignmentAvailability.swift - Presentation of unavailable alignment data
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow

extension SequenceViewerView {
    var hasAlignmentTracks: Bool {
        !alignmentDataProviders.isEmpty || currentReferenceBundle?.hasAlignments == true
    }

    // The manifest includes tracks whose source or index failed to resolve.
    var hasMissingAggregateTracks: Bool {
        visibleAlignmentTrackIDSetting == nil
            && (currentReferenceBundle?.manifest.alignments.count ?? 0) > alignmentDataProviders.count
    }

    var alignmentUnavailable: Bool {
        if let selected = visibleAlignmentTrackIDSetting {
            return !alignmentDataProviders.contains { $0.trackId == selected }
        }
        return alignmentDataProviders.isEmpty && currentReferenceBundle?.hasAlignments == true
    }

    func needsReadFetch(for region: GenomicRegion) -> Bool {
        !alignmentUnavailable && !isFetchingReads && failedReadRegion != region
            && cachedReadRegion?.contains(region) != true
    }

    @discardableResult
    func abandonReadFetch(
        _ token: AsyncRequestToken<ViewerAlignmentFetchIdentity>, viewport: GenomicRegion
    ) -> Bool {
        guard readFetchGate.isCurrent(token) else { return false }
        isFetchingReads = false
        readFetchStartTime = nil
        readLoadPhase = nil
        failedReadRegion = viewport
        return true
    }

    func readStatus(for region: GenomicRegion) -> String? {
        if alignmentUnavailable || failedReadRegion == region {
            return "Reads could not be loaded. Check the alignment and its index."
        }
        if cachedReadsArePartial && cachedReadRegion?.overlaps(region) == true {
            return "Some tracks could not be loaded. Only available reads are shown."
        }
        return nil
    }

    /// Reserve a row above the reads so a sampling banner cannot hide the warning.
    func drawReadStatus(for region: GenomicRegion, context: CGContext, y: CGFloat) -> CGFloat {
        guard let message = readStatus(for: region) else { return 0 }
        ViewerFigureTrackText.drawTruncatingTail(
            message, font: ViewerFigureTrackText.font(.system, size: 11),
            color: figureTheme.color(.secondaryLabel).cgColor,
            in: CGRect(x: 4, y: y + 2, width: bounds.width - 8, height: 16), context: context
        )
        return 18
    }

    /// A successful empty alias query is evidence. An optional second lookup
    /// cannot invalidate it. Conversely, an empty fallback cannot validate a
    /// failed primary query, since some readers silently ignore unknown names.
    nonisolated static func fetchWithAlignmentAlias<Element: Sendable>(
        primary: String, fallback: String,
        fetch: @Sendable (String) async throws -> [Element]
    ) async throws -> [Element] {
        try await fetchWithAlignmentAlias(
            primary: primary, fallback: fallback, isEmpty: { $0.isEmpty }, fetch: fetch
        )
    }

    nonisolated static func fetchWithAlignmentAlias<Value: Sendable>(
        primary: String, fallback: String,
        isEmpty: @Sendable (Value) -> Bool,
        fetch: @Sendable (String) async throws -> Value
    ) async throws -> Value {
        let result: Value
        do {
            result = try await fetch(primary)
        } catch {
            guard primary != fallback, !Task.isCancelled else { throw error }
            switch error as? AlignmentFetchError {
            case .invalidRegion, .samtoolsFailed:
                guard let alternative = try? await fetch(fallback), !isEmpty(alternative) else { throw error }
                return alternative
            default: throw error
            }
        }
        guard isEmpty(result), primary != fallback, !Task.isCancelled,
              let alternative = try? await fetch(fallback) else { return result }
        return alternative
    }
}
