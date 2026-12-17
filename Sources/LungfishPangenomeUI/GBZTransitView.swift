// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

/// One gesture previews an arbitrary interval without decoding the archive
/// on every frame. Only matching data can become the settled display.
struct GBZTransitView: View {
    let model: GBZState
    var slim = false
    @State private var preview: GBZScale?
    @State private var pivot: Int?
    @State private var highlight: Int?
    @State private var hovering: CGPoint?
    @State private var sliding = false
    private var scale: GBZScale {
        let range = model.transitRange
        return GBZScale(model.trackBounds, width: range.count, anchor: range.lowerBound, fraction: 0)
    }
    private var current: GBZScale { preview ?? scale }
    private var profile: GBZProfile? {
        model.transitProfile?.track == model.track ? model.transitProfile?.value : nil
    }
    private var result: GBZTransitResult? {
        model.transitResult?.key == model.transitKey ? model.transitResult : nil
    }
    private var strip: PanGBZ.ReferenceStrip? {
        guard let read = model.referenceRead, read.key.track == model.track,
              read.key.range == current.range else { return nil }
        return read.data
    }

    var body: some View {
        let key = model.transitKey
        let view = current
        let answer = result
        let session = model.cohort
        let request = GBZCohortSession.Request(model)
        let available = session.index != nil && key.range.count <= 100_000
        let map = available && session.ready == request ? session.map : nil
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                if preview != nil {
                    Text("Preview").foregroundStyle(.secondary)
                } else if let map {
                    if session.comparing {
                        GBZComparisonTools(map: map, session: session)
                    } else { GBZCohortHeader(map: map, session: session) }
                } else if available && session.failure == nil {
                    Text("Comparing haplotypes…")
                } else if let walk = answer?.plan?.walk {
                    Text(walk.lines.count == 1 ? "Reference only" : "Sampled paths").fontWeight(.medium)
                        .help("Reference and up to five examples. Up to 24 other starts tested. Paths may change with the interval.")
                    if let reason = session.unavailable {
                        Text("Compare unavailable · " + reason).foregroundStyle(.secondary).truncationMode(.tail)
                            .help("Compare unavailable · " + reason)
                    }
                    if walk.range != view.range { Text(GBZNavigator.label(walk.range.count) + " context").foregroundStyle(.secondary) }
                } else if answer != nil {
                    Text(strip == nil ? "Estimated segments/kb" : "Reference splits/kb")
                        .help("Log scale. Gaps in the reference remain blank. Zoom to 100 kb or less to trace paths.")
                } else {
                    Text("Tracing paths…").foregroundStyle(.secondary)
                }
                if map == nil, session.failure == nil, let message = answer?.message {
                    Image(systemName: "info.circle").help(message).accessibilityLabel(message)
                }
                Spacer(minLength: 2)
                if !slim { controls(view) }
            }.lineLimit(1).controlSize(.small).fixedSize(horizontal: false, vertical: true)
            if slim { controls(view).controlSize(.small).lineLimit(1) }
            if map == nil, let failure = session.failure {
                Label("Compare unavailable · " + failure, systemImage: "exclamationmark.triangle")
                    .lineLimit(2).help(failure)
            }
            if let map {
                if session.comparing, let comparison = session.comparison {
                    if comparison.blocks.isEmpty {
                        VStack(spacing: 8) {
                            Text("No comparable blocks at this scale").fontWeight(.medium)
                            HStack {
                                Button("Zoom out") { model.preset(min(100_000, max(1_000, view.range.count * 4))) }
                                    .disabled(view.range.count >= 100_000 || view.range == view.bounds)
                                Button("Subway map") { session.comparing = false }
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        GBZComparisonView(map: map, comparison: comparison, session: session, scale: view, interact: handle)
                    }
                } else { GBZCohortView(model: model, map: map, scale: view, interact: handle) }
            } else if available && session.failure == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).controlSize(.small)
            } else if let plan = answer?.plan {
                diagram(plan, view: view)
            } else if answer != nil || preview != nil {
                GBZProfileBars(profile: profile, range: view.range, track: view.bounds, strip: strip,
                               bin: 0, ruler: nil, selected: model.position)
                    .overlay { surface(view) }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .font(ContentTypographyModel.shared.font(for: .detail))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .task(id: available ? request : nil) {
            guard available else { return }
            await session.update(request, tracks: model.archive.tracks)
            if !Task.isCancelled, session.failure != nil { await model.trace(key) }
        }
        .task(id: key) {
            if !available { await model.trace(key) }
        }
        .onChange(of: key) { preview = nil; pivot = nil; hovering = nil }
        .onChange(of: key.track) { highlight = nil }
    }

    private func controls(_ view: GBZScale) -> some View {
        let maximum = log(Double(max(2, view.bounds.count)))
        return HStack(spacing: 6) {
            Text(GBZNavigator.label(view.range.count)).monospacedDigit().fixedSize()
            Button("Zoom map out", systemImage: "minus.magnifyingglass") { step(0.5) }
                .disabled(view.range == view.bounds).help("Double the visible width")
            Slider(value: Binding(get: {
                maximum - log(Double(view.range.count))
            }, set: { value in
                let width = Int(exp(maximum - value).rounded())
                let base = anchor
                let next = GBZScale(view.bounds, width: width, anchor: base, fraction: scale.center(of: base))
                if sliding { preview = next; pivot = base }
                else { commit(next, focus: base) }
            }), in: 0...maximum, onEditingChanged: { active in
                sliding = active
                if !active { handle(.finish) }
            }).frame(minWidth: 75, idealWidth: 150, maxWidth: 185)
                .accessibilityLabel("Subway map zoom")
                .accessibilityValue("\(view.range.count) reference bases")
                .help("Zoom from the whole contig to a single base")
            Button("Zoom map in", systemImage: "plus.magnifyingglass") { step(2) }
                .disabled(view.range.count == 1).help("Halve the visible width")
            Button("Fit map") { model.fit() }.disabled(view.range == view.bounds)
        }.labelStyle(.iconOnly)
    }

    private var anchor: Int {
        scale.range.contains(model.position) ? model.position : scale.base(at: 0.5)
    }

    private func step(_ factor: Double) {
        commit(scale.zoom(by: factor, at: scale.center(of: anchor)), focus: anchor)
    }

    private func commit(_ next: GBZScale, focus: Int?) {
        let target = focus ?? next.base(at: 0.5)
        if next.range.count <= 5000, let profile, !profile.spans.contains(where: { $0.range.contains(target) }) {
            model.inputError = "No recorded reference at " + target.formatted() + "."
            return
        }
        model.frame(next.range, focus: target)
    }

    private func handle(_ input: GBZPanSurface.Input) {
        switch input {
        case let .tap(fraction):
            let base = scale.base(at: fraction)
            if let profile, !profile.spans.contains(where: { $0.range.contains(base) }) {
                model.inputError = "No recorded reference at " + base.formatted() + "."
            } else if model.page?.ruler.range.contains(base) == true {
                model.focus(base)
            } else { model.open(model.track, at: base, span: model.span) }
        case let .pan(distance):
            pivot = nil
            preview = scale.shifted(distance)
        case let .zoom(factor, x):
            pivot = scale.base(at: x)
            preview = scale.zoom(by: factor, at: x)
        case .finish:
            if let preview, preview != scale { commit(preview, focus: pivot) }
            preview = nil
            pivot = nil
        case .cancel:
            preview = nil
            pivot = nil
        }
    }

    private func surface(_ view: GBZScale) -> some View {
        GBZPanSurface(inset: 0, receive: handle)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { hovering = point } else { hovering = nil }
            }
            .help("Drag to pan. Pinch or Option-scroll to zoom. Click a reference position to inspect it.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Subway map, \(view.range.lowerBound) to \(view.range.upperBound)")
            .accessibilityHint("Adjust to zoom. Use Go to for a specific reference position.")
            .accessibilityAdjustableAction { step($0 == .increment ? 2 : 0.5) }
    }

    private func diagram(_ plan: GBZTransitPlan, view: GBZScale) -> some View {
        let lines = plan.walk.lines
        let selected = lines.firstIndex { $0.pathIndex == highlight }
        let ruler = model.page?.ruler
        let base = pivot ?? model.position
        return GeometryReader { geo in
            let width = min(145, max(90, geo.size.width * 0.19))
            let row = max(1, geo.size.height - 24) / CGFloat(lines.count)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(plan.walk.range == view.range ? "Path length" : "Context length")
                        .foregroundStyle(.secondary).lineLimit(1).frame(height: 24)
                    ForEach(lines.indices, id: \.self) { i in
                        let line = lines[i]
                        let name = line.sample + (line.phase.map { " · \($0)" } ?? "") + (line.reverse ? " ←" : "")
                        let label = name + " · " + line.baseCount.formatted() + " bp · " + line.contig + " · path \(line.pathIndex)"
                        Button {
                            highlight = selected == i ? nil : line.pathIndex
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(Self.color(line, reference: i == 0)).frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: name).fontWeight(selected == i ? .bold : .medium)
                                    if row >= 32 { Text("\(line.baseCount) bp").monospacedDigit().foregroundStyle(.secondary) }
                                }
                            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).frame(height: row)
                            .help(label).accessibilityLabel(label)
                            .accessibilityHint("Highlight this path")
                            .accessibilityAddTraits(selected == i ? .isSelected : [])
                    }
                }.frame(width: width)
                let plot = GBZTransitDrawing(plan: plan, view: view, selected: selected, ruler: ruler, base: base, hover: hovering)
                Canvas { context, size in plot.draw(&context, size) }
                    .clipped().overlay { surface(view) }
            }
        }
    }

    // A sample does not silently inherit the previous row's color on zoom.
    static func color(_ line: GBZTransitWalk.Line, reference: Bool) -> Color {
        if reference { return .primary }
        let hue = (Double(line.pathIndex) * 0.61803398875).truncatingRemainder(dividingBy: 1)
        return Color(hue: hue, saturation: 0.79, brightness: 0.76)
    }
}
