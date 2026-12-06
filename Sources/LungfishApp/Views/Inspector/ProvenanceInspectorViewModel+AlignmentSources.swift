// ProvenanceInspectorViewModel+AlignmentSources.swift - Alignment tracks as Provenance sources, by the variant-track route
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishWorkflow

extension ProvenanceInspectorViewModel {
    /// The Source picker rows of a bundle's tracks, its variant tracks and then its alignment tracks, each a track source
    /// with no sidebar type, so its lookup reads the kind its own record names (`+Affected.swift`, the nil case). A trimmed
    /// BAM's record is the sidecar `lungfish bam primer-trim` writes beside it (AFFECTED-ALIGNMENT-TRACK-NO-ROUTE). A track
    /// whose path leaves `root`, such as a legacy absolute alignment path, offers no row.
    nonisolated static func trackSources(
        variants: [VariantTrackInfo], alignments: [AlignmentTrackInfo], root: URL, contentMode: ViewportContentMode
    ) -> [ProvenanceSource] {
        let tracks = variants.map { (name: $0.name, path: $0.path) }
            + alignments.filter { !$0.sourcePath.hasPrefix("/") }.map { (name: $0.name, path: $0.sourcePath) }
        return tracks.compactMap { track in
            let url = root.appendingPathComponent(track.path).standardizedFileURL
            guard url.path.hasPrefix(root.path + "/") else { return nil }
            return ProvenanceSource(id: url.path, name: track.name, item: .init(
                url: url, sidebarType: nil, contentMode: contentMode, displayName: track.name
            ))
        }
    }

    /// The rows the lookup of `item` found under `envelope` with `kind`, and for a track source, the rows of the primer trim
    /// that made the BAM its variant call read (``AffectedResults/rowsOfTheTrimBehind(_:bundle:)``), in table order. It
    /// reads files, so the lookup calls it off the main actor. Nil when neither names a row.
    nonisolated static func affectedRows(
        for item: ProvenanceInspectableItem, envelope: ProvenanceEnvelope, kind: AffectedResultKind?, recordFolder: URL
    ) -> [AffectedResultRow]? {
        let own = kind.map { AffectedResults.rows(for: envelope, kind: $0, recordFolder: recordFolder) }
        guard item.sidebarType == nil else { return own }
        let carried = AffectedResults.rowsOfTheTrimBehind(envelope, bundle: enclosingBundle(of: item.url))
        guard !carried.isEmpty else { return own }
        let ids = Set((own ?? []).map(\.backlogID) + carried.map(\.backlogID))
        return AffectedResults.rows.filter { ids.contains($0.backlogID) }
    }

    /// The nearest `.lungfishref` folder that holds `url`, the bundle of a track source, or nil.
    nonisolated static func enclosingBundle(of url: URL?) -> URL? {
        var folder = url?.standardizedFileURL.deletingLastPathComponent()
        while let current = folder, current.path != "/" {
            if current.pathExtension == "lungfishref" { return current }
            folder = current.deletingLastPathComponent()
        }
        return nil
    }
}
