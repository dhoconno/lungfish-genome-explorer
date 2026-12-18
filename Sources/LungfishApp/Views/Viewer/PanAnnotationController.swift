// SPDX-License-Identifier: MIT
import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishPangenomeUI
import SwiftUI

struct PangenomeViewport: View {
    let model: PangenomeWorkspace
    let features: PanAnnotationController

    var body: some View {
        let context = model.featureContext
        VStack(spacing: 0) {
            model.viewer
            if model.wantsAnnotations, context != nil {
                if let message = features.problem {
                    Text(message).padding()
                }
                if features.currentIndex != nil {
                    PanAnnotationTable(features: features, queryID: model.annotationRequest)
                        .frame(height: features.height)
                } else if features.problem == nil {
                    ProgressView("Loading annotations…").padding()
                }
            }
        }
        .task(id: context) { await features.bind(context) }
    }
}

private struct PanAnnotationTable: NSViewRepresentable {
    let features: PanAnnotationController
    let queryID: UUID?

    func makeNSView(context: Context) -> AnnotationTableDrawerView { features.table() }
    func updateNSView(_ view: AnnotationTableDrawerView, context: Context) {
        features.applyFilter(queryID, to: view)
    }
}

/// One controller per installed graph. The reference drawer owns the same
/// filtering, column configuration, keyboard interaction and selection as
/// a linear reference. Only its destination and edit permissions differ.
@MainActor @Observable
final class PanAnnotationController: AnnotationTableDrawerDelegate {
    private let model: PangenomeWorkspace
    private var context: PanFeatureContext?
    private var binding: GBZFeatureIndex?
    private var index: AnnotationSearchIndex?
    private(set) var problem: String?
    private(set) var height = AnnotationDrawerSizing.defaultHeight
    @ObservationIgnored private(set) var drawer: AnnotationTableDrawerView?
    @ObservationIgnored private var selectedKey: String?
    @ObservationIgnored private var lastRequest: UUID?
    @ObservationIgnored private var active = true

    init(model: PangenomeWorkspace) { self.model = model }

    var currentIndex: AnnotationSearchIndex? {
        active && context == model.featureContext ? index : nil
    }

    func detach() {
        active = false
        drawer?.delegate = nil
        drawer = nil
        index = nil
        binding = nil
        model.setFeatureSelectionHandler(nil)
        model.setFeaturePopover(nil)
    }

    func bind(_ request: PanFeatureContext?) async {
        guard active, !Task.isCancelled, request == model.featureContext else { return }
        drawer?.delegate = nil
        drawer = nil
        context = nil
        lastRequest = nil
        selectedKey = nil
        problem = nil
        index = nil
        binding = nil
        model.setFeatureSelectionHandler(nil)
        model.setFeaturePopover(nil)
        guard let request else { return }
        do {
            let result = try await request.load()
            guard active, !Task.isCancelled, request == model.featureContext else { return }
            context = request
            binding = result
            index = AnnotationSearchIndex(referenceTracks: result.databases)
            model.setFeaturePopover { [weak self] track, id in
                guard let self, self.currentIndex != nil,
                      let handle = self.binding?.databases.first(where: { $0.trackId == track }),
                      let row = try? handle.db.annotationsForExport(rowIDs: [id]).first else { return nil }
                return AnyView(AnnotationPopoverView(annotation: row.toAnnotation(trackID: track)))
            }
            model.setFeatureSelectionHandler { [weak self] key in self?.select(key) }
        } catch {
            if active, !Task.isCancelled, request == model.featureContext { problem = error.localizedDescription }
        }
    }

    func table() -> AnnotationTableDrawerView {
        if let drawer { return drawer }
        let view = AnnotationTableDrawerView()
        guard let currentIndex, let binding else { return view }
        drawer = view
        view.hidesTabControl = true
        view.allowsAnnotationEditing = false
        view.setAllowedChromosomes(Set(binding.tracks.keys))
        view.setSearchIndex(currentIndex)
        view.delegate = self
        // Consume the pending graph query synchronously. A first keystroke
        // before SwiftUI mounts the drawer must survive its first update.
        applyFilter(model.annotationRequest, to: view)
        view.onAnnotationRowsLoaded = { [weak self, weak view] in
            guard let self, self.drawer === view, let key = self.selectedKey else { return }
            self.select(key)
        }
        if let selectedKey { select(selectedKey) }
        return view
    }

    func applyFilter(_ request: UUID?, to view: AnnotationTableDrawerView) {
        guard lastRequest != request, view === drawer else { return }
        lastRequest = request
        let query = model.annotationFilter
        if query != view.annotationFilterField.stringValue {
            view.annotationFilterField.stringValue = query
            view.filterFieldChanged(view.annotationFilterField)
        }
    }

    private func select(_ key: String?) {
        selectedKey = key
        guard let drawer else { return }
        guard let key, let i = drawer.displayedAnnotations.firstIndex(where: { row in
            row.annotationRowId.map { "\(row.trackId):\($0)" } == key
        }) else { drawer.clearAnnotationSelection(); return }
        drawer.isSuppressingDelegateCallbacks = true
        defer { drawer.isSuppressingDelegateCallbacks = false }
        drawer.tableView.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        drawer.tableView.scrollRowToVisible(i)
    }

    func canShow(_ result: AnnotationSearchIndex.SearchResult) -> Bool {
        guard currentIndex != nil, !result.isVariant else { return false }
        return binding?.guideRange(chromosome: result.chromosome, start: result.start, end: result.end) != nil
    }

    @discardableResult
    func show(_ result: AnnotationSearchIndex.SearchResult) -> Bool {
        guard canShow(result), let track = binding?.tracks[result.chromosome],
              let id = result.annotationRowId, let row = currentIndex?.drawerRecord(for: result),
              row.chromosome == result.chromosome,
              binding?.guideRange(chromosome: row.chromosome, start: row.start, end: row.end) != nil,
              let blocks = try? PangenomeAnnotations.blocks(row, span: (row.start + 1)...row.end)
        else { return false }
        let attributes = row.attributes.map(AnnotationDatabase.parseAttributes) ?? [:]
        let identity = PangenomeAnnotations.identity(row, attributes: attributes)
        problem = nil
        model.navigateFeature(track: track, start: row.start, end: row.end, name: identity.0,
                              id: identity.1, type: row.type, strand: row.strand,
                              key: "\(result.trackId):\(id)", trackID: result.trackId,
                              qualifiers: attributes, blocks: blocks)
        return true
    }

    func annotationDrawer(_ drawer: AnnotationTableDrawerView, didSelectAnnotation result: AnnotationSearchIndex.SearchResult) {
        guard drawer === self.drawer else { return }
        if !show(result) { problem = "The selected feature cannot be located on this graph reference." }
    }
    func annotationDrawer(_ drawer: AnnotationTableDrawerView, didUpdateVisibleAnnotationRenderKeys keys: Set<String>?) {
        if drawer === self.drawer { model.filterFeatures(keys) }
    }
    func annotationDrawer(_ drawer: AnnotationTableDrawerView, didUpdateAnnotationTrackDisplayState state: AnnotationTrackDisplayState) {
        if drawer === self.drawer { model.hideTracks(state.hiddenTrackIDs) }
    }
    func annotationDrawer(_ drawer: AnnotationTableDrawerView, didDeleteVariants count: Int) {}
    func annotationDrawer(_ drawer: AnnotationTableDrawerView, didResolveGeneRegions regions: [GeneRegion]) {}
    func annotationDrawer(_ drawer: AnnotationTableDrawerView, didUpdateVisibleVariantRenderKeys keys: Set<String>?) {}
    func annotationDrawerDidDragDivider(_ drawer: AnnotationTableDrawerView, deltaY: CGFloat) {
        height = min(max(150, height + deltaY), max(180, (drawer.window?.contentView?.bounds.height ?? 800) - 450))
    }
    func annotationDrawerDidFinishDraggingDivider(_ drawer: AnnotationTableDrawerView) {}
}
