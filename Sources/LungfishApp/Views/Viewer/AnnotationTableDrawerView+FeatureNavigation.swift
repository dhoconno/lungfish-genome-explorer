// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
import LungfishCore
import LungfishOperations

extension AppDelegate {
    /// The command reaches the existing reference table. No specific feature
    /// type, species or preferred match is assumed by Go to Feature.
    @objc func goToFeature(_ sender: Any?) {
        guard let viewer = activeMainWindowController(sender: sender)?
            .mainSplitViewController?.activeFullSequenceViewerController else { return }
        showFeatureSearch(in: viewer)
    }

    func showFeatureSearch(in viewer: ViewerViewController) {
        guard geneSearchIndex(for: viewer) != nil else { return }
        if let graph = viewer.installedSurface as? PangenomeSurface {
            if !graph.isDrawerOpen { graph.toggleDrawer() }
            graph.features?.table().focusFeatureSearch()
        } else {
            if !viewer.isAnnotationDrawerOpen { viewer.toggleAnnotationDrawer() }
            viewer.annotationDrawerView?.focusFeatureSearch()
        }
    }
}

extension AnnotationTableDrawerView {
    /// The table can be mounted on the next layout pass when opening a
    /// collapsed drawer. Never move keyboard focus to another window.
    func focusFeatureSearch() {
        if activeTab != .annotations { switchToTab(.annotations) }
        Task { @MainActor [weak self] in
            for _ in 0..<12 {
                guard let self else { return }
                if let window = self.window, !self.isHiddenOrHasHiddenAncestor {
                    guard window.isKeyWindow else { return }
                    window.makeFirstResponder(self.annotationFilterField)
                    self.annotationFilterField.selectText(nil)
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    func annotationDatabaseColumnFilters(featureID: String? = nil) -> [AnnotationDatabase.ColumnFilterClause] {
        var filters = annotationColumnFilterClauses
            .filter { isAnnotationDatabasePushdownColumnFilter($0.key) }
            .map { AnnotationDatabase.ColumnFilterClause(key: $0.key, op: $0.op, value: $0.value) }
        if let featureID {
            filters.append(.init(key: "attr_ID", op: "=", value: featureID))
        }
        return filters
    }

    func hasPostOnlyAnnotationColumnFilters() -> Bool {
        annotationColumnFilterClauses.contains { !isAnnotationDatabasePushdownColumnFilter($0.key) }
    }

    func isAnnotationDatabasePushdownColumnFilter(_ key: String) -> Bool {
        switch key {
        case "name", "track_id", "track_name", "type", "chromosome", "start", "end", "size", "strand":
            return true
        default:
            return false
        }
    }
}

extension AnnotationSearchIndex {
    /// Several transcripts can have different exon records with the same
    /// name and coordinates. Never substitute a sibling in another transcript.
    func drawerRecord(for result: SearchResult) -> AnnotationDatabaseRecord? {
        guard let id = result.annotationRowId,
              let handle = annotationDatabaseHandles.first(where: { $0.trackId == result.trackId }),
              let row = try? handle.db.annotationsForExport(rowIDs: [id]).first,
              row.chromosome == result.chromosome, row.start == result.start, row.end == result.end,
              row.name == result.name, row.type == result.type, row.strand == result.strand
        else { return nil }
        return row
    }

    func drawerAnnotation(for result: SearchResult) -> SequenceAnnotation? {
        if result.annotationRowId == nil { return lookupSequenceAnnotation(for: result) }
        return drawerRecord(for: result)?.toAnnotation(trackID: result.trackId)
    }
}
