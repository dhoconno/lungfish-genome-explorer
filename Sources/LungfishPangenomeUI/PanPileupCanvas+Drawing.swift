// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishWorkflow
import SwiftUI

/// Use the BAM viewer's strand and nucleotide palette. Draw only projected
/// pieces, leaving a gap wherever a read leaves the coordinate path.
@MainActor
struct PileupDrawing {
    let range: ClosedRange<Int>
    let width: CGFloat
    let reference: [Character]

    static let stride: CGFloat = 16
    var unit: CGFloat { width / CGFloat(range.count) }
    var headerHeight: CGFloat { reference.isEmpty || unit < 1 ? 56 : 74 }

    private func x(_ base: Int) -> CGFloat { CGFloat(base - range.lowerBound) * unit }

    private func box(_ interval: ClosedRange<Int>) -> CGRect {
        CGRect(x: x(interval.lowerBound), y: 2, width: max(1, CGFloat(interval.count) * unit), height: 12)
    }

    func hit(at point: CGFloat, in lane: [PanPileupWindow.Row]) -> Int? {
        var best: Int?
        var distance: CGFloat = 2.5
        for row in lane {
            for segment in row.segments {
                let rect = box(segment.bases)
                let d = max(0, rect.minX - point, point - rect.maxX)
                if d < distance { best = row.id; distance = d }
            }
        }
        return best
    }

    func axis(_ context: inout GraphicsContext, layout: PanPileupLayout, hover: Int?) {
        let depth = layout.depth
        // Peak within a screen column retains isolated reads at wide zoom.
        var bars = Path()
        var i = 0
        while i < depth.count {
            let start = CGFloat(i) * unit
            var peak = depth[i]
            var end = i + 1
            if unit < 1 {
                while end < depth.count && floor(CGFloat(end) * unit) == floor(start) {
                    peak = max(peak, depth[end])
                    end += 1
                }
            }
            if peak > 0 {
                let height = max(1, 35 * CGFloat(peak) / CGFloat(max(1, layout.peak)))
                bars.addRect(CGRect(x: unit < 1 ? floor(start) : start, y: 55 - height,
                                    width: max(1, unit), height: height))
            }
            i = end
        }
        context.fill(bars, with: .color(.accentColor.opacity(0.42)))
        var label = "Peak \(layout.peak.formatted())×"
        if let hover, range.contains(hover), depth.indices.contains(hover - range.lowerBound) {
            label = "\(hover.formatted()) · \(depth[hover - range.lowerBound])×"
            context.fill(Path(CGRect(x: x(hover), y: 17, width: max(1, unit), height: headerHeight - 17)),
                         with: .color(.primary.opacity(0.14)))
        }
        let caption = Text(verbatim: label).font(.caption.monospacedDigit()).foregroundColor(.primary)
        context.draw(caption, at: CGPoint(x: 4, y: 9), anchor: .leading)
        let target = max(1.0, 105.0 / Double(unit))
        let power = pow(10.0, floor(log10(target)))
        let spacing: Double = target <= power ? 1 : target <= power * 2 ? 2 : target <= power * 5 ? 5 : 10
        let step = max(1, Int(power * spacing))
        var tick = (step - range.lowerBound % step) % step
        while tick < range.count {
            let pos = (CGFloat(tick) + 0.5) * unit
            if pos >= 185, pos < width - 47 {
                let text = Text(verbatim: (range.lowerBound + tick).formatted())
                    .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                context.draw(text, at: CGPoint(x: pos, y: 9))
                context.fill(Path(CGRect(x: pos, y: 16, width: 1, height: 40)), with: .color(.secondary.opacity(0.2)))
            }
            tick += step
        }
        guard headerHeight > 56 else { return }
        for (index, base) in reference.enumerated() {
            let rect = CGRect(x: CGFloat(index) * unit, y: 57, width: unit, height: 16)
            let tint = color(base)
            if unit >= 6 {
                letter(&context, String(base), at: rect, tint: tint)
            } else {
                context.fill(Path(rect.insetBy(dx: 0, dy: 2)), with: .color(tint.opacity(0.55)))
            }
        }
    }

    func read(_ context: inout GraphicsContext, row: PanPileupWindow.Row, selected: Bool, source: PanPileupIndex.Read) {
        for segment in row.segments {
            let rect = box(segment.bases)
            let fill = segment.reverse ? Self.reverse : Self.forward
            let outline = segment.reverse ? Self.reverseLine : Self.forwardLine
            var shape = Path(rect)
            if rect.width > 6, !row.ambiguous {
                let tip = segment.reverse ? rect.minX : rect.maxX
                let tail = segment.reverse ? rect.maxX : rect.minX
                let back = tip + (segment.reverse ? 1 : -1) * min(3, rect.width * 0.15)
                shape = Path()
                shape.move(to: CGPoint(x: tail, y: rect.minY))
                shape.addLine(to: CGPoint(x: back, y: rect.minY))
                shape.addLine(to: CGPoint(x: tip, y: rect.midY))
                shape.addLine(to: CGPoint(x: back, y: rect.maxY))
                shape.addLine(to: CGPoint(x: tail, y: rect.maxY))
                shape.closeSubpath()
            }
            // A repeat projection can have conflicting directions and edits.
            context.fill(shape, with: .color(row.ambiguous ? .secondary.opacity(0.2) : fill))
            if !row.ambiguous, !selected, rect.width > 6 {
                context.stroke(shape, with: .color(outline), lineWidth: 0.5)
            }
            if source.cs != nil, !row.ambiguous, unit >= 8, reference.count == range.count {
                for base in segment.bases where range.contains(base) {
                    let ref = reference[base - range.lowerBound]
                    letter(&context, String(ref), at: box(base...base), tint: .black.opacity(0.76))
                }
            }
            if row.ambiguous || selected {
                let stroke = StrokeStyle(lineWidth: selected ? 2 : 1, dash: row.ambiguous ? [3, 2] : [])
                context.stroke(shape, with: .color(selected ? .primary : .secondary), style: stroke)
            }
        }
        for edit in row.edits where range.contains(edit.base) {
            var rect = box(edit.base...edit.base)
            let insertion = edit.label == "+"
            if insertion {
                // The marker uses the preceding base on the graph walk. On a
                // reversed guide segment that boundary is the left edge.
                let segment = row.segments.first { $0.bases.contains(edit.base) }
                let flipped = segment.map { $0.reverse != source.reverse } ?? false
                rect = CGRect(x: (flipped ? rect.minX : rect.maxX) - 1, y: 0, width: 2, height: 16)
            }
            let tint = color(edit.label.first ?? "N")
            context.fill(Path(rect), with: .color(tint))
            if !insertion && unit >= 7 {
                letter(&context, edit.label, at: rect, tint: .white)
            }
        }
    }

    private func letter(_ context: inout GraphicsContext, _ value: String, at rect: CGRect, tint: Color) {
        let size = min(11, max(8, unit))
        let t = Text(verbatim: value).font(.system(size: size, weight: .semibold, design: .monospaced))
            .foregroundColor(tint)
        context.draw(t, at: CGPoint(x: rect.midX, y: rect.midY))
    }

    private static let reverse = track(.reverseRead)
    private static let forward = track(.forwardRead)
    private static let reverseLine = track(.reverseReadStroke)
    private static let forwardLine = track(.forwardReadStroke)

    private static func track(_ role: ViewerFigureColorRole) -> Color {
        // Read and base colours are identical in the light and dark viewer themes.
        Color(cgColor: ViewerFigureTheme.light.color(role).cgColor)
    }

    private func color(_ base: Character) -> Color {
        switch base {
        case "+": Self.track(.insertion)
        case "-": Self.track(.deletion)
        default: Self.track(ViewerFigureTheme.baseRole(for: base))
        }
    }
}
