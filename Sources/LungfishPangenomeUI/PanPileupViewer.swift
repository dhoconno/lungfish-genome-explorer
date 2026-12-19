// SPDX-License-Identifier: MIT
import LungfishIO
import LungfishKit
import SwiftUI

@MainActor
struct PanPileupViewer: View {
    let graph: GBZState
    @Bindable var state: PanPileupState
    let entry: PanReadMappingCatalog.Entry<PanReadMappingRecord>
    @State private var choosing = false
    @State private var expanded = true

    var body: some View {
        VStack(spacing: 0) {
            if let place = state.place {
                ViewThatFits(in: .horizontal) {
                    navigation(place, compact: false)
                    navigation(place, compact: true)
                }
                Divider()
                ScrollView(.horizontal, showsIndicators: false) { filters }
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                if let notice = state.notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary).padding(5)
                }
                if !state.locations.isEmpty {
                    Menu("Choose one of \(state.locations.count) matching positions…") {
                        ForEach(state.locations, id: \.self) { item in
                            Button("\(item.track.contig) · \(item.range.lowerBound)–\(item.range.upperBound)") { state.reveal(item) }
                        }
                    }.fixedSize().padding(6)
                }
                ZStack {
                    if let error = state.error {
                        VStack {
                            Label(error, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                            Button("Retry") { state.request = UUID() }
                        }.padding()
                    } else if let layout = state.layout {
                        let visible = state.shows(entry.folder)
                        tracks(layout, place: place)
                            .opacity(visible ? 1 : 0)
                            .accessibilityHidden(!visible)
                            .allowsHitTesting(visible)
                    }
                    if let busy = state.busy, !state.shows(entry.folder) {
                        ProgressView(busy).controlSize(.small)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: graph.track, initial: true) { _, _ in state.enter(graph) }
        .onChange(of: graph.position) { _, _ in state.enter(graph) }
        .onChange(of: state.place) { _, place in
            if let hit = graph.genes.selected, let place,
               hit.track != place.track || !hit.range.overlaps(place.range) {
                graph.genes.clearGene()
            }
        }
        .onChange(of: state.filter) { _, _ in state.request = UUID() }
        .task(id: state.request) { await state.update(archive: graph.archive, entry: entry) }
    }

    private func navigation(_ place: PanPileupState.Place, compact: Bool) -> some View {
        let flow = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 5))
        return flow {
          HStack(spacing: 5) {
            Button("Back", systemImage: "arrow.left", action: state.back)
                .labelStyle(.iconOnly).disabled(state.previous.isEmpty).help("Previous region")
            Button("Forward", systemImage: "arrow.right", action: state.forward)
                .labelStyle(.iconOnly).disabled(state.future.isEmpty).help("Next region")
            let title = place.track.reference + " · " + place.track.contig
            Button { choosing = true } label: {
                HStack(spacing: 3) {
                    Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").imageScale(.small)
                }
            }
            .help("Coordinate guide · " + title)
            .accessibilityLabel("Choose a guide sequence, " + title)
            .popover(isPresented: $choosing) {
                GBZTrackPicker(model: graph, picking: $choosing, reference: place.track.reference) { track in
                    guard track != place.track else { return }
                    state.navigate(.init(track, anchor: track.first, width: place.range.count))
                }
            }
            if compact { Spacer(minLength: 0); find }
          }
          HStack(spacing: 5) {
            TextField("Base or range", text: $state.text)
                .textFieldStyle(.roundedBorder).monospacedDigit()
                .frame(minWidth: 124, idealWidth: 156, maxWidth: 184)
                .onSubmit { state.submit() }
                .help("One-based position or range up to 100 kb. Use Annotations to search features on the guide.")
            if !compact { find }
            Spacer(minLength: 0)
            Button("Zoom out", systemImage: "minus.magnifyingglass") { zoom(0.5, 0.5) }
                .labelStyle(.iconOnly).disabled(place.range.count >= min(100_000, place.scale.bounds.count))
            Menu(GBZNavigator.label(place.range.count)) {
                ForEach([50, 100, 500, 1000, 5000, 25_000, 100_000], id: \.self) { width in
                    Button(GBZNavigator.label(width)) {
                        state.navigate(.init(place.track, anchor: place.center, width: width))
                    }
                }
            }.fixedSize().help("Visible span")
            Button("Zoom in", systemImage: "plus.magnifyingglass") { zoom(2, 0.5) }
                .labelStyle(.iconOnly).disabled(place.range.count == 1)
          }
        }.controlSize(.small).padding(.horizontal, 9).padding(.vertical, 6)
    }

    private var find: some View {
        Button("Find reads", systemImage: "scope") { state.findReads() }
            .fixedSize().disabled(state.busy != nil)
            .help("Jump to coverage on this guide and reset filters. The search is limited near the start of large guides.")
    }

    private func zoom(_ factor: Double, _ anchor: Double) {
        if let place = state.place { state.move(place.scale.zoom(by: factor, at: anchor)) }
    }

    private var filters: some View {
        HStack(spacing: 7) {
            Picker("Path matches", selection: $state.filter.match) {
                ForEach(PanPileupFilter.Match.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }.labelsHidden().fixedSize()
            Picker("Minimum mapping quality", selection: $state.filter.minimum) {
                Text("Any MAPQ").tag(0)
                ForEach([1, 10, 20, 30, 40, 50, 60], id: \.self) { score in Text("MAPQ ≥ \(score)").tag(score) }
            }.labelsHidden().fixedSize()
                .help("A minimum score excludes reads whose mapping quality is unavailable (255).")
            if let copy = state.filter.copy, let index = state.layout?.index {
                Button { state.filter.copy = nil } label: {
                    Label(index.copies[copy].displayName, systemImage: "xmark.circle").lineLimit(1)
                }.help("Clear the copy filter")
            }
            if state.filter != PanPileupFilter() { Button("Reset") { state.filter = .init() } }
            Spacer(minLength: 0)
            if let layout = state.layout, let id = state.selected,
               let copies = layout.index.reads[id].compatible, !copies.isEmpty {
                Menu("Follow read") {
                    ForEach(copies, id: \.self) { copy in
                        Button(layout.index.copies[copy].displayName) { state.locate(copy) }
                    }
                }.fixedSize().help("Open the same read on a different compatible guide. A repeat may have several positions.")
            }
        }.controlSize(.small).padding(.horizontal, 9).padding(.vertical, 5)
    }

    private func tracks(_ layout: PanPileupLayout, place: PanPileupState.Place) -> some View {
        GeometryReader { geo in
            let gutter: CGFloat = geo.size.width > 650 ? 192 : 148
            VStack(spacing: 0) {
                if graph.genes.project != nil {
                    HStack(alignment: .center, spacing: 0) {
                        GBZGeneMenu(reference: place.track.reference, genes: graph.genes)
                            .controlSize(.small).frame(width: gutter, alignment: .center)
                        GBZGeneLane(model: graph, range: place.range, compact: false, alignment: state)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.vertical, 3)
                    Divider()
                }
                PanPileupCanvas(layout: layout, selected: $state.selected, pan: {
                    state.move(place.scale.shifted($0))
                }, zoom: zoom)
                .padding(.leading, gutter)
                .overlay(alignment: .topLeading) { axisLegend(layout, gutter: gutter) }
                Divider()
                PanPileupCopies(layout: layout, state: state, expanded: $expanded, gutter: gutter,
                                height: max(45, min(geo.size.height * 0.59, geo.size.height - 223,
                                                    CGFloat(layout.byCopy.count * 17))))
                Divider()
                HStack(spacing: 8) {
                    let unit = layout.rows.count == 1 ? "read end" : "read ends"
                    Text("\(layout.rows.count) \(unit) on guide · \(layout.shared) shared")
                        .help("Only aligned parts on guide segments appear. Reads entirely on other branches require a different guide.")
                    if layout.ambiguous > 0 { Text("\(layout.ambiguous) repeats excluded from depth") }
                    if layout.omitted > 0 { Text("\(layout.omitted) hidden · zoom in") }
                    Spacer(minLength: 0)
                    if layout.window.repeatScope != place.track.first...place.track.last {
                        Text("Local repeat check").help("Repeats outside the inspected region may be missed.")
                    }
                    if entry.record.pairing == .singleEndFallback { Text("Single-end fallback") }
                }
                .lineLimit(1).font(ContentTypographyModel.shared.font(for: .detail)).foregroundStyle(.secondary)
                .padding(.horizontal, 9).padding(.vertical, 5)
            }
        }
    }

    private func axisLegend(_ layout: PanPileupLayout, gutter: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Guide").fontWeight(.medium)
            Text("Depth").help("One count per aligned end per guide base. Dashed repeat placements are excluded.")
            if layout.window.sequence != nil { Text("Sequence") }
            Text("Reads").fontWeight(.medium)
            if let id = state.selected, let matches = layout.index.reads[id].compatible {
                Text(matches.count == 1 ? "1 matching copy" : "\(matches.count) matching copies")
                    .foregroundStyle(.secondary)
            }
        }
        .font(ContentTypographyModel.shared.font(for: .detail))
        .padding(.top, 6).padding(.leading, 10)
        .frame(width: gutter, alignment: .leading)
    }
}
