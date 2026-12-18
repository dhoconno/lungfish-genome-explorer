// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
import LungfishKit
import SwiftUI

struct GBZGeneLane: View {
    let model: GBZState
    let range: ClosedRange<Int>
    let compact: Bool
    var preview = false
    var alignment: PanPileupState? = nil
    private var guide: PanGBZ.Track { alignment?.place?.track ?? model.track }
    @State private var hits = [GBZGeneHit]()
    @State private var loaded: GBZGenes.Request?
    @State private var details: AnyView?
    @State private var choices = [GBZGeneHit]()
    @State private var error: String?
    @State private var hover: Int?

    var body: some View {
        let genes = model.genes
        if let request = genes.laneRequest(for: guide, range: range, isAlignment: alignment != nil) {
            let source = request.source
            let rows = displayRows(request)
            let selected = genes.selected
            VStack(alignment: .leading, spacing: 2) {
                if let error, loaded == request, !preview {
                    Text(verbatim: error).foregroundStyle(.secondary)
                        .lineLimit(compact ? 1 : 2).help(error).accessibilityLabel(Text(verbatim: error))
                } else if alignment != nil && rows.isEmpty {
                    Text(loaded == request ? "No visible features in this interval" : "Loading annotations…")
                        .foregroundStyle(.secondary).lineLimit(1)
                } else if !rows.isEmpty {
                    let count = rowCount(rows.count, request: request, selected: selected)
                    if !compact {
                        HStack {
                            Text(alignment == nil ? source.name : guide.reference)
                                .lineLimit(1).truncationMode(.middle).help(source.name)
                            Text("· " + count)
                            if let base = hover {
                                let names = rows.lazy.filter { $0.blocks.contains { $0.contains(base) } }.prefix(4).map(\.name)
                                Text(names.joined(separator: ", ")).lineLimit(1)
                            } else if alignment != nil {
                                // A gene may be clipped to a few bases or share a row with other features.
                                let names = rows.lazy.filter { $0.type.lowercased() == "gene" }.prefix(4).map(\.name)
                                Text(names.joined(separator: ", ")).lineLimit(1).truncationMode(.tail)
                            }
                            Spacer()
                            if let selected, selected.track == guide, alignment == nil {
                                Button(selected.name + (genes.showsPaths ? " · Show graph" : " · Flanking paths")) {
                                    genes.togglePaths()
                                }.buttonStyle(.link)
                            }
                        }
                    }
                    GeometryReader { geo in
                        let width = max(geo.size.width, 1)
                        let marks = layout(rows, width: width)
                        Canvas { context, _ in
                            let key = selected?.renderKey
                            let ordered = key == nil ? marks : marks.filter { $0.0.renderKey != key } + marks.filter { $0.0.renderKey == key }
                            for (hit, rect) in ordered {
                                let chosen = selected?.renderKey != nil && selected?.renderKey == hit.renderKey
                                let path = Path(roundedRect: rect, cornerRadius: min(2, rect.width / 2))
                                context.fill(path, with: .color(hit.tint.opacity(chosen ? 0.65 : 0.36)))
                                if chosen { context.stroke(path, with: .color(.accentColor), lineWidth: 2) }
                                let label = hit.name + (hit.strand == "-" ? " ←" : hit.strand == "+" ? " →" : "")
                                if rect.width > CGFloat(label.count * 7 + 6), rect.minY < 30, !compact {
                                    context.draw(Text(verbatim: label).font(.system(size: 11, weight: .medium)),
                                                 at: CGPoint(x: rect.midX, y: rect.midY))
                                }
                            }
                        }.contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case let .active(point) = phase {
                                    hover = coordinate(point.x / width)
                                } else { hover = nil }
                            }
                            .onTapGesture { point in
                                var seen = Set<String>()
                                let all = marks.filter { $0.1.contains(point) && seen.insert($0.0.renderKey ?? $0.0.id).inserted }.map(\.0)
                                if all.count <= 1 {
                                    alignment?.selected = nil
                                    genes.select(all.first, in: model)
                                    if NSApp.currentEvent?.clickCount == 2, let hit = all.first,
                                       let track = hit.trackID, let key = hit.renderKey,
                                       let id = Int64(key.dropFirst(track.count + 1)) {
                                        details = genes.details?(track, id)
                                    }
                                } else { choices = all }
                            }
                            .accessibilityElement()
                            .accessibilityLabel("Annotations, " + source.name + ", " + count)
                            .accessibilityHint("Open annotation table")
                            .accessibilityAction { genes.searching = true }
                            .popover(isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } })) {
                                details
                            }
                            .popover(isPresented: Binding(get: { !choices.isEmpty }, set: { if !$0 { choices = [] } })) {
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 9) {
                                        ForEach(choices, id: \.self) { hit in
                                            Button(hit.type + " · " + hit.name + " · " + hit.id + " · " + hit.location) {
                                                choices = []
                                                alignment?.selected = nil
                                                genes.select(hit, in: model)
                                            }.buttonStyle(.link)
                                        }
                                    }.padding()
                                }.frame(width: 368, height: min(340, CGFloat(choices.count * 56 + 30)))
                            }
                    }
                    .frame(height: compact ? 12 : 45)
                    .help("Select a feature to inspect it. Double-click for details. Arrows indicate the annotated strand.")
                }
            }
            .font(ContentTypographyModel.shared.font(for: .detail))
            .task(id: request) {
                guard request != loaded else { return }
                choices = []
                details = nil
                hover = nil
                do {
                    try await Task.sleep(for: .milliseconds(85))
                    let found = try await request.read()
                    try Task.checkCancellation()
                    hits = found
                    error = nil
                    loaded = request
                } catch {
                    if !Task.isCancelled {
                        hits = []
                        self.error = error.localizedDescription
                        loaded = request
                    }
                }
            }
        }
    }

    private func rowCount(_ count: Int, request: GBZGenes.Request, selected: GBZGeneHit?) -> String {
        // A non-gene selection stays visible even at the gene-only scale.
        let extra = selected.map {
            $0.track == guide && $0.range.overlaps(range) && $0.type.lowercased() != "gene"
        } ?? false
        let unit = request.types == nil && !extra ? " gene" : " feature"
        return count.formatted() + unit + (count == 1 ? "" : "s")
    }

    private func displayRows(_ request: GBZGenes.Request) -> [GBZGeneHit] {
        guard !preview, loaded == request else { return [] }
        let genes = model.genes
        var rows = hits.filter { hit in
            !genes.hiddenTracks.contains(hit.trackID ?? "") && (genes.visibleKeys?.contains(hit.renderKey ?? "") ?? true)
        }
        if let hit = genes.selected, hit.track == guide, hit.range.overlaps(range) {
            if !rows.contains(where: { $0.renderKey == hit.renderKey }) { rows.insert(hit, at: 0) }
        }
        return rows
    }

    private func layout(_ rows: [GBZGeneHit], width: CGFloat) -> [(GBZGeneHit, CGRect)] {
        let unit = width / Double(range.count)
        let layers = compact ? 1 : 3
        var ends = Array(repeating: -1.0, count: layers)
        return rows.flatMap { hit -> [(GBZGeneHit, CGRect)] in
            let bounded = hit.range.clamped(to: range)
            let x = Double(bounded.lowerBound - range.lowerBound) * unit
            let w = max(1, Double(bounded.count) * unit)
            let lane = ends.firstIndex(where: { $0 <= x }) ?? (layers - 1)
            ends[lane] = max(ends[lane], x + w + 1)
            return (hit.blocks.isEmpty ? [hit.range] : hit.blocks).compactMap { block in
                guard block.overlaps(range) else { return nil }
                let clipped = block.clamped(to: range)
                return (hit, CGRect(x: Double(clipped.lowerBound - range.lowerBound) * unit,
                                    y: CGFloat(lane) * 15 + 1, width: max(1, Double(clipped.count) * unit),
                                    height: compact ? 10 : 13))
            }
        }
    }

    private func coordinate(_ f: Double) -> Int {
        range.lowerBound + min(range.count - 1, Int(max(0, min(1, f)) * Double(range.count)))
    }
}
