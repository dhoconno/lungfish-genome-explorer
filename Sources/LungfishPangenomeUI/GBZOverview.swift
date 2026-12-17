// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

@MainActor
struct GBZOverview: View {
    let model: GBZState
    let page: GBZPage
    @State private var gesture: GBZScale?
    @State private var pivot: Int?
    private var ruler: GBZRuler { page.ruler }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    reference
                    Spacer(minLength: 4)
                    splitButtons
                }
                VStack(alignment: .leading, spacing: 4) {
                    reference
                    splitButtons
                }
            }
            GBZGeneLane(model: model, range: ruler.range, compact: true, preview: gesture != nil)
            strip
            HStack(spacing: 6) {
                Text(verbatim: (gesture?.range ?? ruler.range).lowerBound.formatted())
                Spacer(minLength: 0)
                if let gesture {
                    Text((gesture.range.count < 100 || gesture.range.count > 5000 ? "Overview · " : "Preview · ") + gesture.range.count.formatted() + " bp").fontWeight(.medium).foregroundStyle(Color.accentColor)
                } else if model.onReference {
                    Text("Base \(model.position)").fontWeight(.semibold)
                } else {
                    Button("Return to base \(model.position)") { model.focus(model.position) }
                        .buttonStyle(.link)
                }
                Spacer(minLength: 0)
                Text("\((gesture?.range ?? ruler.range).upperBound) bp")
            }.monospacedDigit()
            if ruler.clipped {
                Label("Clipped to the current fragment", systemImage: "exclamationmark.triangle")
                    .help("Only the fragment containing this base is shown. Other fragments may be recorded nearby.")
                    .accessibilityHint("Other fragments may be recorded nearby.")
            }
        }
        .font(detail).padding(.horizontal, 14).padding(.vertical, 8)
    }

    private var reference: some View {
        HStack(spacing: 8) {
            Text("Reference · 1-based").font(ContentTypographyModel.shared.font(for: .emphasizedBody))
                .help("The reference supplies the coordinates. The first base is 1.")
            if model.onReference, let context = ruler.context(at: model.position) {
                HStack(spacing: 0) {
                    Text(verbatim: context.preceding)
                    Text(verbatim: "[" + context.base + "]").fontWeight(.bold).foregroundStyle(Color.accentColor)
                    Text(verbatim: context.following)
                }.monospaced().fixedSize()
                    .help("Brackets mark the current reference base. Branches leave the end of its segment.")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Reference base \(context.base) at \(model.position)")
                if let boundary = ruler.splitAfter(model.selection) {
                    Text("Split after \(boundary)").monospacedDigit().foregroundStyle(.secondary)
                        .help("The next sequences leave this reference segment after its final base.")
                }
            }
        }
    }

    private var splitButtons: some View {
        let previous = ruler.splits.last { $0 < model.position }
        let next = ruler.splits.first { $0 > model.position }
        return HStack(spacing: 7) {
            Button("Previous split", systemImage: "chevron.left") {
                if let previous { model.focus(previous) }
            }.disabled(previous == nil).help("Previous split along the reference")
            Text(ruler.splits.count == 1 ? "1 split" : "\(ruler.splits.count.formatted()) splits")
                .monospacedDigit().help("Each tick marks a reference step with multiple outgoing destinations.")
            Button {
                if let next { model.focus(next) }
            } label: {
                HStack(spacing: 4) {
                    Text("Next split")
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
            }.disabled(next == nil).help("Next split along the reference")
        }
        .labelStyle(.titleAndIcon).controlSize(.small)
    }

    private var strip: some View {
        let ruler = ruler
        let position = model.position
        let extent = gesture?.extent ?? GBZExtent(first: ruler.range.lowerBound, last: ruler.range.upperBound)
        let current = model.onReference
        let split = current ? ruler.splitAfter(model.selection) : nil
        return GeometryReader { geometry in
            Canvas { context, size in
                let width = max(1, size.width - 10)
                func x(_ base: Int) -> CGFloat { 5 + CGFloat(extent.fraction(at: base)) * width }
                if gesture != nil {
                    let left = x(ruler.range.lowerBound), right = x(ruler.range.upperBound)
                    context.fill(Path(CGRect(x: left, y: 0, width: max(0, right - left), height: size.height)),
                                 with: .color(.accentColor.opacity(0.09)))
                }
                let y = size.height * 0.5
                var line = Path()
                line.move(to: CGPoint(x: 5, y: y))
                line.addLine(to: CGPoint(x: size.width - 5, y: y))
                context.stroke(line, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
                var ticks = Path()
                for base in ruler.splits where extent.first <= base && base <= extent.last {
                    ticks.move(to: CGPoint(x: x(base), y: y - 6))
                    ticks.addLine(to: CGPoint(x: x(base), y: y + 6))
                }
                context.stroke(ticks, with: .color(.primary.opacity(0.62)), lineWidth: 1.5)
                if let split, split != position, extent.first <= split, split <= extent.last {
                    var boundary = Path()
                    boundary.move(to: CGPoint(x: x(split), y: y - 8))
                    boundary.addLine(to: CGPoint(x: x(split), y: y + 8))
                    context.stroke(boundary, with: .color(.primary), lineWidth: 2.5)
                }
                if gesture != nil {
                    context.stroke(Path(CGRect(x: size.width / 2, y: 0, width: 1, height: size.height)), with: .color(.accentColor))
                }
                guard position >= extent.first, position <= extent.last else { return }
                let marker = x(position)
                let color: Color = current ? .accentColor : .secondary
                context.fill(Path(CGRect(x: marker - 1, y: 4, width: 2, height: size.height - 4)), with: .color(color))
                context.fill(Path(ellipseIn: CGRect(x: marker - 4, y: 0, width: 8, height: 8)), with: .color(color))
            }
            .contentShape(Rectangle())
            .overlay {
                GBZPanSurface { input in
                    let bounds = model.track.first...model.track.last
                    let source = GBZScale(bounds, width: ruler.range.count, anchor: ruler.range.lowerBound, fraction: 0)
                    switch input {
                    case let .tap(fraction):
                        let closest = ruler.splits.min {
                            abs(ruler.fraction(at: $0) - fraction) < abs(ruler.fraction(at: $1) - fraction)
                        }
                        if let closest, abs(ruler.fraction(at: closest) - fraction) * max(1, geometry.size.width - 10) <= 3 {
                            model.focus(closest)
                        } else { model.focus(ruler.base(at: fraction)) }
                    case let .pan(fraction):
                        pivot = nil
                        gesture = source.shifted(fraction)
                    case let .zoom(factor, anchor):
                        let x = min(1, max(0, anchor))
                        pivot = source.base(at: x)
                        gesture = source.zoom(by: factor, at: x)
                    case .finish:
                        if let gesture, gesture.range != ruler.range {
                            let center = gesture.range.lowerBound + (gesture.range.count - 1) / 2
                            if let pivot {
                                model.frame(gesture.range, focus: pivot)
                            } else {
                                model.open(model.track, at: center, span: gesture.range.count)
                            }
                        }
                        pivot = nil
                        gesture = nil
                    case .cancel:
                        pivot = nil
                        gesture = nil
                    }
                }
            }
        }
        .frame(height: 26)
        .help("Drag or scroll to pan. Pinch or Option-scroll to zoom. Click a tick to visit a split.")
        .accessibilityElement()
        .accessibilityLabel("Reference position")
        .accessibilityValue("\(model.track.contig), base \(position), \(ruler.splits.count) splits")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment where position < ruler.range.upperBound: model.focus(position + 1)
            case .decrement where position > ruler.range.lowerBound: model.focus(position - 1)
            default: break
            }
        }
    }
}

@MainActor
struct GBZStepSummary: View {
    let page: GBZPage
    let snapshot: PangenomeGraphSnapshot
    @Binding var selection: PanSelection
    private var path: GFAPath? { snapshot.key.pathIndex.map { page.graph.paths[$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let path {
                    Text("Following").foregroundStyle(.secondary)
                    Text(verbatim: path.comparisonLabel).lineLimit(1).truncationMode(.middle).help(path.id)
                    if let start = snapshot.contigBase(on: path) {
                        Text("· Step starts at \(start.formatted())")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                } else {
                    Text("Segment").foregroundStyle(.secondary)
                    Text(verbatim: snapshot.focus.label).monospaced()
                }
                Spacer(minLength: 3)
                Toggle(isOn: Binding(get: { selection.reverse }, set: { reversed in
                    var next = selection
                    next.reverse = reversed
                    next.branch = nil
                    selection = next
                })) {
                    Label("Reverse view", systemImage: "arrow.left.arrow.right")
                }.toggleStyle(.button).labelStyle(.iconOnly)
                    .help("Reverse the local graph. The reference ruler stays in source order.")
            }
            let choices = snapshot.outgoing.filter { !$0.jump }
            if choices.count > 1 {
                HStack(spacing: 7) {
                    Text("Next sequence").foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(Array(choices.prefix(12).enumerated()), id: \.offset) { _, edge in
                                branch(edge.endpoint)
                            }
                            if choices.count > 12 { Text("First 12 shown").foregroundStyle(.secondary) }
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 9)
        .font(ContentTypographyModel.shared.font(for: .detail)).controlSize(.small)
    }

    private func branch(_ step: GFAStep) -> some View {
        // Long reverse complements must never be materialized on the main thread.
        let length = page.graph.segment(step.id)?.length
        let text: String
        if let length, length <= 12, let bases = try? page.graph.sequence(for: step) {
            text = bases
        } else {
            text = length.map { $0.formatted() + " bp" } ?? "Unknown"
        }
        let visits = snapshot.branchVisits[step, default: 0]
        let selected = snapshot.key.branch == step
        let follows: Bool = {
            guard let path, let current = snapshot.key.stepIndex else { return false }
            let index = current + (selection.reverse ? -1 : 1)
            return path.steps.indices.contains(index) && !path.jumpAfter.contains(min(index, current))
                && path.steps[index].displayed(reverse: selection.reverse) == step
        }()
        return Button {
            var next = selection
            next.branch = selected ? nil : step
            selection = next
        } label: {
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark") }
                if follows { Image(systemName: "pin.fill").imageScale(.small) }
                Text(verbatim: text).monospaced().fontWeight(.semibold)
                Text(visits == 1 ? "1 visit" : visits.formatted() + " visits").foregroundStyle(.secondary)
            }.fixedSize()
        }
        .help("Select the link to " + step.label + " · " + text + ". Visits include both orientations, repeated passes and references.")
        .accessibilityLabel("Branch to " + step.label + ", " + text + ", " + visits.formatted() + " visits" + (follows ? ", on the followed path" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
