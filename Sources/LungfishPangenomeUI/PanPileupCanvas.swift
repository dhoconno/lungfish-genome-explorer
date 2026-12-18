// SPDX-License-Identifier: MIT

import LungfishIO
import SwiftUI

/// A fixed depth and reference track above a vertically scrolling stack of read ends.
/// The x axis is shared with the haplotype tracks immediately below the stack.
@MainActor
struct PanPileupCanvas: View {
    let layout: PanPileupLayout
    @Binding var selected: Int?
    let pan: (Double) -> Void
    let zoom: (Double, Double) -> Void

    @State private var movement: GBZPanSurface.Input?
    @State private var hover: Int?
    @FocusState private var focused: Bool

    private var range: ClosedRange<Int> { layout.window.range }
    private var letters: [Character] { layout.window.sequence.map { Array($0) } ?? [] }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let drawing = PileupDrawing(range: range, width: width, reference: letters)
            VStack(spacing: 0) {
                header(drawing)
                Divider()
                if layout.lanes.isEmpty {
                    Text("No matching reads in this region")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay { surface(nil, drawing) }
                } else {
                    stack(drawing)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onContinuousHover { phase in
                if case let .active(point) = phase {
                    let base = range.lowerBound + Int(floor(point.x / drawing.unit))
                    hover = range.contains(base) ? base : nil
                } else { hover = nil }
            }
            .onChange(of: range) { movement = nil; hover = nil }
            .clipped()
        }
    }

    private func header(_ drawing: PileupDrawing) -> some View {
        Canvas { context, _ in
            drawing.axis(&context, layout: layout, hover: hover)
        }
        .frame(height: drawing.headerHeight)
        .overlay { surface(nil, drawing) }
        .overlay {
            if let movement {
                Text(preview(movement)).font(.caption.monospacedDigit())
                    .padding(4).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reference and depth")
        .accessibilityValue("\(range.lowerBound) through \(range.upperBound), peak depth \(layout.peak)")
        .accessibilityHint("Adjust to zoom. Repeated placements marked with dashed outlines are excluded from depth.")
        .accessibilityAdjustableAction { zoom($0 == .increment ? 2 : 0.5, 0.5) }
        .help("Peak depth counts each read end once per base. Dashed repeat projections are excluded. Drag to pan, pinch or Option-scroll to zoom.")
    }

    private func stack(_ drawing: PileupDrawing) -> some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(layout.lanes.indices, id: \.self) { lane in
                        Canvas { context, _ in
                            for row in layout.lanes[lane] {
                                drawing.read(&context, row: row, selected: selected == row.id,
                                             source: layout.index.reads[row.id])
                            }
                        }
                        .frame(height: PileupDrawing.stride)
                        .overlay { surface(lane, drawing) }
                        .id(lane)
                    }
                }
            }
            .focusable()
            .focused($focused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .escape]) { press in
                guard press.modifiers.isEmpty else { return .ignored }
                switch press.key {
                case .leftArrow: pan(-0.5)
                case .rightArrow: pan(0.5)
                case .escape: selected = nil
                default: step(press.key == .downArrow, reader)
                }
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Read pileup")
            .accessibilityValue(spokenSelection)
            .accessibilityHint("Adjust to inspect reads. Use left and right arrows to pan.")
            .accessibilityAdjustableAction { step($0 == .increment, reader) }
            .help("Select a read to inspect its compatible haplotypes. Blue points forward on the guide, red points backward. Gray dashed reads have repeat placements. Up and down arrows select reads.")
        }
    }

    private var spokenSelection: String {
        guard let selected, let row = layout.rows.first(where: { $0.id == selected }) else {
            return "\(layout.rows.count) reads, none selected"
        }
        let read = layout.index.reads[selected]
        let match = read.compatible.map { "\($0.count) compatible copies" } ?? "Unresolved"
        let ambiguity = row.ambiguous ? ", repeated placement" : ""
        return "\(read.name), \(read.length) bases, \(match)\(ambiguity)"
    }

    private func step(_ forward: Bool, _ reader: ScrollViewProxy) {
        let lanes = layout.lanes
        guard !lanes.isEmpty else { return }
        var lane = forward ? 0 : lanes.count - 1
        var slot = forward ? 0 : lanes[lane].count - 1
        if let selected, let i = lanes.firstIndex(where: { $0.contains { $0.id == selected } }),
           let j = lanes[i].firstIndex(where: { $0.id == selected }) {
            let delta = forward ? 1 : -1
            if lanes[i].indices.contains(j + delta) {
                lane = i
                slot = j + delta
            } else {
                guard lanes.indices.contains(i + delta) else { return }
                lane = i + delta
                slot = forward ? 0 : lanes[lane].count - 1
            }
        }
        guard lanes[lane].indices.contains(slot) else { return }
        selected = lanes[lane][slot].id
        reader.scrollTo(lane)
    }

    private func preview(_ input: GBZPanSurface.Input) -> String {
        switch input {
        case .pan(let fraction):
            let delta = Int((fraction * Double(range.count)).rounded())
            return (delta >= 0 ? "+" : "") + delta.formatted() + " bp"
        case .zoom(let factor, _): return factor.formatted(.number.precision(.fractionLength(2))) + "×"
        default: return ""
        }
    }

    private func surface(_ lane: Int?, _ drawing: PileupDrawing) -> some View {
        GBZPanSurface(inset: 0, passVertical: true) { input in
            switch input {
            case .pan, .zoom: movement = input
            case .finish:
                if case .pan(let fraction) = movement { pan(fraction) }
                if case .zoom(let factor, let x) = movement { zoom(factor, min(1, max(0, x))) }
                movement = nil
            case .tap(let x):
                guard let lane, layout.lanes.indices.contains(lane) else { return }
                let id = drawing.hit(at: x * drawing.width, in: layout.lanes[lane])
                selected = selected == id ? nil : id
                focused = true
            case .cancel: movement = nil
            }
        }
    }
}
