// Kraken2Surface+ViewMemory.swift - The Kraken2 result viewer keeps its view for each result
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The view fields and their classes are on `TaxonomyViewMemory`. The Kraken2 surface adopts `ViewMemoryAdopting` and
// leaves the capture and the restore to the viewer it shows. Its load does not suspend, so the host restores before it
// installs the viewer (VS A2), and nothing here writes into the bundle or the project.

import AppKit
import LungfishIO
import LungfishKit

/// The view the Kraken2 result viewer keeps for one result. The type is public because `Kraken2Surface` and
/// `ViewMemoryAdopting` are, and its fields stay internal.
public struct Kraken2ViewState: ViewMemoryState {
    public static var kind: String { "analysis.kraken2" }
    public static var schemaVersion: Int { 1 }

    var view = TaxonomyViewMemory()

    /// The top-level taxa the outline shows closed, by row identity without the result's path, sorted. The outline
    /// opens every top-level taxon at its start, so none is the start. A filter that hid a taxon leaves it closed when
    /// the filter clears, and Reset View opens it again (VS-RESET-KRAKEN2). It is presentation and always comes back.
    /// Nil, as in a view kept before this field, reads as none.
    var closedTopLevelTaxa: [String]?

    /// A selection past the store's cap is dropped whole, and the viewer says so (VS A9, word 4).
    public var selectionCount: Int { view.selectedIdentities.count }

    public func withoutSelection() -> Kraken2ViewState {
        var copy = self
        copy.view.selectedIdentities = []
        return copy
    }
}

extension Kraken2Surface: ViewMemoryAdopting {
    /// Reads where the result lives and its data key once, in `load`, and stores both, so a capture and a restore
    /// read only memory (SWIFT SF-3). The App configures the viewer before the show and this load cannot suspend,
    /// so the folder's few attributes are read on the main actor, once a show (SWIFT ruling R2). The data key is
    /// made from what the viewer loaded (`TaxonomyViewController.viewMemoryDataKey()`).
    func readViewMemoryIdentity(of viewer: TaxonomyViewController) {
        viewMemoryItem = viewer.viewMemoryFolderURL.map { ViewMemoryItem.read(at: $0) }
        viewMemoryDataKey = viewer.viewMemoryDataKey()
        // The route hands the batch table its metadata after the show, and that refresh records the table's layout,
        // which the capture reads. Refreshing it now with what the viewer holds records the same layout before the
        // host takes the starting view, so a first visit reads as its start (VS-RESET-KRAKEN2). It starts nothing.
        viewer.batchTableView.metadataColumns.update(store: viewer.sampleMetadataStore, sampleId: nil)
    }

    /// The view as the viewer's controls hold it now. It reads no file and no store.
    public func captureViewMemory() -> Kraken2ViewState {
        Kraken2ViewState(
            view: controller?.captureTaxonomyViewMemory() ?? TaxonomyViewMemory(),
            closedTopLevelTaxa: controller.map(Self.closedTopLevelTaxa(in:)) ?? [])
    }

    /// Applies a kept view, each field by its rule, and returns what it could not bring back. The top-level taxa open
    /// and close last, after the filter that shows them.
    public func restoreViewMemory(_ state: Kraken2ViewState, dataChanged: Bool) -> ViewMemoryLoss {
        guard let controller else { return [] }
        let lost = controller.applyTaxonomyViewMemory(state.view, dataChanged: dataChanged)
        let closed = Set(state.closedTopLevelTaxa ?? [])
        let table = controller.taxonomyTableView
        for node in Self.topLevelNodes(of: table) where table.outlineView.isExpandable(node) {
            let identity = table.selectionIdentity(for: node).map(TaxonomyRowIdentity.portable)
            let wantsClosed = identity.map(closed.contains) ?? false
            if wantsClosed, table.outlineView.isItemExpanded(node) {
                table.outlineView.collapseItem(node)
            } else if !wantsClosed, !table.outlineView.isItemExpanded(node) {
                table.outlineView.expandItem(node)
            }
        }
        return lost
    }

    /// The outline's top-level rows, the root's children that the table shows.
    private static func topLevelNodes(of table: TaxonomyTableView) -> [TaxonNode] {
        let outline = table.outlineView
        return (0..<outline.numberOfChildren(ofItem: nil)).compactMap { outline.child($0, ofItem: nil) as? TaxonNode }
    }

    private static func closedTopLevelTaxa(in viewer: TaxonomyViewController) -> [String] {
        let table = viewer.taxonomyTableView
        return topLevelNodes(of: table).compactMap { node in
            guard table.outlineView.isExpandable(node), !table.outlineView.isItemExpanded(node),
                  let identity = table.selectionIdentity(for: node) else { return nil }
            return TaxonomyRowIdentity.portable(identity)
        }.sorted()
    }
}
